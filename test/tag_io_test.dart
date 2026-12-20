import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mp3sorter/core/id3.dart';
import 'package:mp3sorter/core/tag_io.dart';
import 'package:mp3sorter/core/tags.dart';

/// Real MPEG-1 Layer III frames: 128 kbps, 44.1 kHz, no padding — 417 bytes
/// each, about 26 ms of audio. 200 of them is a little over five seconds.
Uint8List mpegFrames([int count = 200]) {
  final b = BytesBuilder();
  for (var i = 0; i < count; i++) {
    b.add([0xFF, 0xFB, 0x90, 0x00]);
    b.add(Uint8List(413));
  }
  return b.takeBytes();
}

List<int> frame3(String id, List<int> body) {
  final n = body.length;
  return [...ascii.encode(id), (n >> 24) & 0xff, (n >> 16) & 0xff, (n >> 8) & 0xff, n & 0xff, 0, 0, ...body];
}

Uint8List v23(List<List<int>> frames) {
  final body = [for (final f in frames) ...f, ...List.filled(64, 0)];
  return Uint8List.fromList([...ascii.encode('ID3'), 3, 0, 0, ...syncsafeBytes(body.length), ...body]);
}

final jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, ...List.filled(60, 7)]);

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('mp3sorter-io'));
  tearDown(() => dir.deleteSync(recursive: true));

  String put(String name, Uint8List bytes) {
    final f = File('${dir.path}/$name')..writeAsBytesSync(bytes);
    return f.path;
  }

  List<String> leftovers() => dir
      .listSync()
      .map((e) => e.path.split('/').last)
      .where((n) => n.contains('mp3sorter-tmp'))
      .toList();

  test('a bare MP3 with no tag gets tags and a cover, and undo restores it exactly', () {
    final original = mpegFrames();
    final path = put('bare.mp3', original);

    final r = writeTagsAtomic(path,
        const TagSet(title: 'Héllo', artist: 'Luna Ray', album: 'Tides', year: 2023, trackNumber: 4),
        cover: CoverImage(jpeg, 'image/jpeg'));
    expect(r.ok, isTrue, reason: r.error);

    final info = readTrackInfo(path);
    expect(info.tags.title, 'Héllo');
    expect(info.tags.artist, 'Luna Ray');
    expect(info.tags.year, 2023);
    expect(info.tags.trackNumber, 4);
    expect(info.coverCount, 1);
    expect(info.cover!.bytes, jpeg);

    final u = undoWrite(path,
        originalTagBlock: r.originalTagBlock, before: r.before!, coversBefore: r.coversBefore);
    expect(u.ok, isTrue, reason: u.error);
    expect(File(path).readAsBytesSync(), original);
    expect(leftovers(), isEmpty);
  });

  test('frames the app does not know about survive a write', () {
    final comment = frame3('COMM', [0, ...ascii.encode('eng'), 0, ...ascii.encode('liner notes')]);
    final priv = frame3('PRIV', [...ascii.encode('WM/Provider'), 0, 9, 9]);
    final path = put('t.mp3', Uint8List.fromList([
      ...v23([
        frame3('TIT2', [0, ...ascii.encode('Song')]),
        frame3('TCON', [0, ...ascii.encode('Jazz/Blues/Rock')]),
        comment,
        priv,
      ]),
      ...mpegFrames(),
    ]));

    final r = writeTagsAtomic(path, const TagSet(title: 'Song', album: 'New Album', genre: 'Jazz'));
    expect(r.ok, isTrue, reason: r.error);

    final frames = parseId3(File(path).readAsBytesSync())!.frames;
    String body(String id) => latin1.decode(frames.firstWhere((f) => f.id == id).data);
    expect(body('COMM'), contains('liner notes'));
    expect(frames.any((f) => f.id == 'PRIV'), isTrue);
    // "Jazz" is what the file already reads as (the first genre), so the
    // field is unchanged and the full genre string is left alone.
    expect(body('TCON'), contains('Jazz/Blues/Rock'));
    expect(decodeTextFrame(frames.firstWhere((f) => f.id == 'TALB').data), 'New Album');
  });

  test('an existing cover is never replaced', () {
    final apic = frame3('APIC', apicFrameData(Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2]), 'image/png'));
    final path = put('c.mp3', Uint8List.fromList([...v23([apic]), ...mpegFrames()]));
    final r = writeTagsAtomic(path, const TagSet(title: 'X'),
        cover: CoverImage(jpeg, 'image/jpeg'));
    expect(r.ok, isTrue, reason: r.error);
    final info = readTrackInfo(path);
    expect(info.coverCount, 1);
    expect(info.cover!.mimeType, 'image/png');
  });

  test('nothing to change leaves the file untouched', () {
    final path = put('same.mp3', Uint8List.fromList([
      ...v23([frame3('TIT2', [0, ...ascii.encode('Same')])]),
      ...mpegFrames(),
    ]));
    final before = File(path).statSync().modified;
    final bytes = File(path).readAsBytesSync();
    final r = writeTagsAtomic(path, const TagSet(title: 'Same'));
    expect(r.ok, isTrue);
    expect(r.unchanged, isTrue);
    expect(File(path).readAsBytesSync(), bytes);
    expect(File(path).statSync().modified, before);
  });

  test('a format it cannot write is refused, not half-done', () {
    final path = put('x.opus', Uint8List.fromList([1, 2, 3]));
    final r = writeTagsAtomic(path, const TagSet(title: 'T'));
    expect(r.ok, isFalse);
    expect(File(path).readAsBytesSync(), [1, 2, 3]);
  });

  test('a missing file is reported', () {
    final r = writeTagsAtomic('${dir.path}/gone.mp3', const TagSet(title: 'T'));
    expect(r.ok, isFalse);
    expect(r.error, contains('gone'));
  });

  test('stale temp files from a killed write are cleaned up, originals kept', () {
    put('a.mp3', mpegFrames(5));
    put('.a.mp3.mp3sorter-tmp.mp3', mpegFrames(5));
    expect(cleanStaleTemps(dir.path), 1);
    expect(File('${dir.path}/a.mp3').existsSync(), isTrue);
  });

  test('reading never throws', () {
    final path = put('junk.mp3', Uint8List.fromList(utf8.encode('this is not audio')));
    final info = readTrackInfo(path);
    expect(info.tags, TagSet.empty);
  });

  group('Opus', () {
    test('writes only the changed fields, adds a missing cover, and undo is exact', () {
      final orig = File('test/fixtures/tiny.opus').readAsBytesSync();
      final path = put('w.opus', orig);
      final r = writeTagsAtomic(
        path,
        const TagSet(title: 'Woman', artist: 'Wolfmother', album: 'Wolfmother', year: 2005, trackNumber: 4),
        cover: CoverImage(jpeg, 'image/jpeg'),
      );
      expect(r.ok, isTrue, reason: r.error);
      final info = readTrackInfo(path);
      expect(info.tags.album, 'Wolfmother');
      expect(info.tags.trackNumber, 4);
      expect(info.coverCount, 1);
      expect(info.extras['DESCRIPTION'], contains('Provided to YouTube'));
      expect(info.extras['REPLAYGAIN_TRACK_GAIN'], '-3.2 dB');

      final u = undoWrite(path,
          originalTagBlock: r.originalTagBlock, before: r.before!, coversBefore: r.coversBefore);
      expect(u.ok, isTrue, reason: u.error);
      expect(File(path).readAsBytesSync(), orig);
    });

    test('a track number the library cannot parse is read, and a save sticks', () {
      // TRACKNUMBER="3 of 12": the library's int.parse throws and fails
      // the whole read; the app's own parser reads it.
      final path = put('odd.opus', File('test/fixtures/odd_track.opus').readAsBytesSync());
      final info = readTrackInfo(path);
      expect(info.readError, isNull);
      expect(info.tags.title, 'Odd');
      expect(info.tags.trackNumber, 3);
      final r = writeTagsAtomic(path, info.tags.overlaidWith(const TagSet(album: 'Al', trackNumber: 5)));
      expect(r.ok, isTrue, reason: r.error);
      expect(readTrackInfo(path).tags.trackNumber, 5);
      expect(readTrackInfo(path).tags.album, 'Al');
    });

    test('a damaged Ogg header is refused and the file kept', () {
      final orig = File('test/fixtures/tiny.opus').readAsBytesSync();
      final broken = Uint8List.fromList(orig.sublist(0, 200)); // cut inside the headers
      final path = put('b.opus', broken);
      final r = writeTagsAtomic(path, const TagSet(title: 'T'));
      expect(r.ok, isFalse);
      expect(File(path).readAsBytesSync(), broken);
    });
  });

  test('MusicBrainz ids and the ISRC are read from ID3 frames', () {
    List<int> txxx(String d, String v) => [0, ...latin1.encode(d), 0, ...latin1.encode(v)];
    final tag = v23([
      frame3('TIT2', [0, ...latin1.encode('T')]),
      frame3('TXXX', txxx('MusicBrainz Album Id', '8e80e7e8-927e-4c5c-988f-abba78520932')),
      frame3('UFID', [...latin1.encode('http://musicbrainz.org'), 0, ...latin1.encode('rec-id')]),
      frame3('TSRC', [0, ...latin1.encode('USAT21001234')]),
    ]);
    final path = put('ids.mp3', Uint8List.fromList([...tag, ...mpegFrames(20)]));
    final info = readTrackInfo(path);
    expect(info.extras['MUSICBRAINZ_ALBUMID'], '8e80e7e8-927e-4c5c-988f-abba78520932');
    expect(info.extras['MUSICBRAINZ_TRACKID'], 'rec-id');
    expect(info.extras['ISRC'], 'USAT21001234');
  });

  test('WAV: a year and track written are read back (the save is not refused)', () {
    final path = put('t.wav', File('test/fixtures/tiny.wav').readAsBytesSync());
    final r = writeTagsAtomic(path, const TagSet(title: 'T', artist: 'A', year: 2001, trackNumber: 3, album: 'X'));
    expect(r.ok, isTrue, reason: r.error);
    final t = readTrackInfo(path).tags;
    expect(t.year, 2001);
    expect(t.trackNumber, 3);
    expect(t.album, 'X');
  });
}
