import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mp3sorter/core/ogg.dart';

Uint8List fixture(String name) => File('test/fixtures/$name').readAsBytesSync();

/// Every page parses, CRCs check out, and sequence numbers run 0, 1, 2…
void expectValidOgg(Uint8List b) {
  var o = 0;
  var seq = 0;
  while (o < b.length) {
    final p = readPage(b, o);
    expect(p, isNotNull, reason: 'page at $o');
    expect(p!.sequence, seq++, reason: 'sequence at $o');
    final copy = Uint8List.fromList(b.sublist(o, o + p.length));
    final stored = copy[22] | copy[23] << 8 | copy[24] << 16 | copy[25] << 24;
    copy.fillRange(22, 26, 0);
    expect(oggCrc(copy), stored, reason: 'CRC at $o');
    o += p.length;
  }
}

AudioMetadata libraryRead(Uint8List b, String ext) {
  final f = File('${Directory.systemTemp.createTempSync('ogg').path}/x$ext')
    ..writeAsBytesSync(b);
  return readMetadata(f, getImage: true);
}

void main() {
  test('CRC matches the pages ffmpeg wrote', () {
    expectValidOgg(fixture('tiny.opus'));
    expectValidOgg(fixture('tiny.ogg'));
  });

  test('reads Opus comments, including the YouTube description', () {
    final c = readOggComments(fixture('tiny.opus'));
    expect(c.codec, OggCodec.opus);
    expect(c.first('title'), 'Woman');
    expect(c.first('ARTIST'), 'Wolfmother');
    expect(c.first('SYNOPSIS'), contains('Provided to YouTube'));
  });

  test('editing changes only the asked-for fields and keeps the rest in order', () {
    final before = readOggComments(fixture('tiny.opus'));
    final out = editOggBytes(fixture('tiny.opus'),
        const OggEdit(album: 'Wolfmother', trackNumber: 3, title: 'Woman (2005)'));
    expectValidOgg(out);
    final after = readOggComments(out);
    expect(after.first('ALBUM'), 'Wolfmother');
    expect(after.first('TRACKNUMBER'), '3');
    expect(after.first('TITLE'), 'Woman (2005)');
    expect(after.first('SYNOPSIS'), before.first('SYNOPSIS'));
    expect(after.first('REPLAYGAIN_TRACK_GAIN'), '-3.2 dB');
    expect(after.first('GENRE'), 'Rock');
    expect(after.vendor, before.vendor);
    // TITLE stays where it was rather than moving to the end.
    final keys = after.comments.map(after.keyOf).toList();
    final keysBefore = before.comments.map(before.keyOf).toList();
    expect(keys.take(keysBefore.length), keysBefore);
    // The audio is untouched: same bytes after the headers.
    final h0 = parseOggHeaders(fixture('tiny.opus'));
    final h1 = parseOggHeaders(out);
    expect(out.sublist(h1.headerEnd), fixture('tiny.opus').sublist(h0.headerEnd));
  });

  test('the tag library reads the edited file back', () {
    final out = editOggBytes(fixture('tiny.opus'),
        const OggEdit(album: 'Wolfmother', albumArtist: 'Wolfmother', year: 2005));
    final m = libraryRead(out, '.opus');
    expect(m.album, 'Wolfmother');
    expect(m.albumArtist, 'Wolfmother');
    expect(m.year?.year, 2005);
    expect(m.title, 'Woman');
    final orig = libraryRead(fixture('tiny.opus'), '.opus');
    expect(m.duration, orig.duration);
  });

  test('a big cover spills over many pages; later pages are renumbered', () {
    final rnd = Random(1);
    final jpeg = Uint8List.fromList(
        [0xff, 0xd8, 0xff, 0xe0, ...List.generate(90000, (_) => rnd.nextInt(256))]);
    final out = editOggBytes(fixture('tiny.opus'),
        OggEdit(cover: jpeg, coverMime: 'image/jpeg'));
    expectValidOgg(out);
    expect(parseOggHeaders(out).headerPageCount,
        greaterThan(parseOggHeaders(fixture('tiny.opus')).headerPageCount));
    final m = libraryRead(out, '.opus');
    expect(m.pictures, hasLength(1));
    expect(m.pictures.first.bytes, jpeg);
  });

  test('a cover is never added on top of an existing one', () {
    final jpeg = Uint8List.fromList([0xff, 0xd8, 0xff, ...List.filled(100, 7)]);
    final once = editOggBytes(fixture('tiny.opus'), OggEdit(cover: jpeg, coverMime: 'image/jpeg'));
    final twice = editOggBytes(once, OggEdit(cover: jpeg, coverMime: 'image/jpeg'));
    expect(readOggComments(twice).values('METADATA_BLOCK_PICTURE'), hasLength(1));
  });

  test('undo: putting the original header pages back restores the file exactly', () {
    final orig = fixture('tiny.opus');
    final saved = originalOggHeaderPages(orig);
    final rnd = Random(2);
    final edited = editOggBytes(orig, OggEdit(
        title: 'x' * 70000, // forces extra pages, so undo has to renumber back
        cover: Uint8List.fromList([0xff, 0xd8, 0xff, ...List.generate(500, (_) => rnd.nextInt(256))])));
    final undone = restoreOggHeaderPages(edited, saved);
    expect(undone, orig);
  });

  test('Vorbis: comment and setup share a page; editing keeps the setup header', () {
    final orig = fixture('tiny.ogg');
    final h = parseOggHeaders(orig);
    expect(h.codec, OggCodec.vorbis);
    expect(h.packets, hasLength(3));
    final out = editOggBytes(orig, const OggEdit(artist: 'Someone', album: 'Thing'));
    expectValidOgg(out);
    final h2 = parseOggHeaders(out);
    expect(h2.packets[2], h.packets[2]);
    final c = readOggComments(out);
    expect(c.first('DESCRIPTION'), 'keep me');
    expect(c.first('ARTIST'), 'Someone');
    expect(c.trailing, [1], reason: 'Vorbis framing bit');
    final m = libraryRead(out, '.ogg');
    expect(m.artist, 'Someone');
    expect(m.title, 'Song');
  });

  test('track number keeps its total; genre keeps its other values', () {
    final c = OggComments(OggCodec.opus, Uint8List(0),
        ['TRACKNUMBER=3/12', 'GENRE=Rock', 'GENRE=Blues'], Uint8List(0));
    applyOggEdit(c, const OggEdit(trackNumber: 4, genre: 'Hard Rock'));
    expect(c.comments, ['TRACKNUMBER=4/12', 'GENRE=Hard Rock', 'GENRE=Blues']);
  });

  test('album artist keeps the key spelling that was there', () {
    final c = OggComments(OggCodec.opus, Uint8List(0), ['album_artist=Old'], Uint8List(0));
    applyOggEdit(c, const OggEdit(albumArtist: 'New'));
    expect(c.comments, ['album_artist=New']);
  });

  test('not Ogg, or not Opus/Vorbis: refused, not guessed', () {
    expect(() => parseOggHeaders(Uint8List.fromList(utf8.encode('ID3 nope'))),
        throwsA(isA<OggUnsupported>()));
  });
}
