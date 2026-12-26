/// Reading and writing tags on real files — atomically, and checked.
///
/// The last app this replaces lost covers and left half-written files on a
/// phone. So every write here follows the same steps:
///
///  1. copy the file to a hidden temporary file *next to it* (same folder,
///     same filesystem, so the final rename is atomic);
///  2. write the tags into the copy, never the original;
///  3. read the copy back and check the tags and covers landed, and that no
///     cover that was there before has gone;
///  4. only then rename the copy over the original.
///
/// A crash, a full disk or a refusal at any step leaves the original file
/// exactly as it was. The functions are synchronous on purpose: the UI runs
/// them in a background isolate (`Isolate.run`), where blocking is free.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
// ParserTag and the per-format metadata classes are public types the package
// does not re-export; its own writer.dart imports them the same way.
// ignore: implementation_imports
import 'package:audio_metadata_reader/src/metadata/base.dart';

import 'extras.dart';
import 'id3.dart';
import 'ogg.dart';
import 'tags.dart';

/// Extensions this app will try to read.
const Set<String> kAudioExtensions = {
  '.mp3',
  '.flac',
  '.m4a',
  '.mp4',
  '.m4b',
  '.aac',
  '.ogg',
  '.opus',
  '.wav',
};

/// Extensions this app writes: MP3 and Ogg (Opus, Vorbis) with its own
/// frame/comment-preserving editors, the rest through the tag library.
const Set<String> kWritableExtensions = {
  '.mp3',
  '.ogg',
  '.opus',
  '.flac',
  '.m4a',
  '.mp4',
  '.m4b',
  '.wav',
};

bool isOgg(String path) => const {'.ogg', '.opus'}.contains(extensionOf(path));

String extensionOf(String path) {
  final slash = path.lastIndexOf(RegExp(r'[\\/]'));
  final dot = path.lastIndexOf('.');
  if (dot <= slash + 1) return '';
  return path.substring(dot).toLowerCase();
}

bool isAudioFile(String path) => kAudioExtensions.contains(extensionOf(path));
bool canWrite(String path) => kWritableExtensions.contains(extensionOf(path));

/// An image to embed.
class CoverImage {
  const CoverImage(this.bytes, this.mimeType);
  final Uint8List bytes;
  final String mimeType;
}

/// What a file holds right now.
class TrackInfo {
  const TrackInfo({
    required this.path,
    required this.tags,
    required this.coverCount,
    this.cover,
    this.durationSeconds,
    this.readError,
    this.extras = const {},
    this.coverKey,
  });

  final String path;
  final TagSet tags;
  final int coverCount;

  /// Tags read for context but never edited: MusicBrainz ids, ISRC,
  /// comments, a video description (see extras.dart for the keys).
  final Map<String, String> extras;

  /// A hash of the front cover's bytes: tracks with the same key carry the
  /// same picture, which usually means the same album.
  final String? coverKey;

  /// The front cover (or first picture), when asked for.
  final CoverImage? cover;
  final int? durationSeconds;
  final String? readError;

  bool get hasCover => coverCount > 0;
}

/// Reads one file. Never throws: an unreadable tag comes back as an empty
/// [TagSet] with [TrackInfo.readError] set, so the card can still be shown
/// and the track tagged from its filename.
///
/// Pictures are always read, even when [withCover] is false, because the
/// cover *count* is what the write path checks to make sure no cover is lost
/// — and the library reports zero pictures whenever images are not fetched.
TrackInfo readTrackInfo(String path, {bool withCover = true}) {
  final file = File(path);
  try {
    final m = readMetadata(file, getImage: true);
    CoverImage? cover;
    String? coverKey;
    if (m.pictures.isNotEmpty) {
      final p = m.pictures.firstWhere(
        (p) => p.pictureType == PictureType.coverFront,
        orElse: () => m.pictures.first,
      );
      if (withCover) cover = CoverImage(p.bytes, p.mimetype);
      coverKey = bytesKey(p.bytes);
    }
    var extras = const <String, String>{};
    final ext = extensionOf(path);

    var artist = m.artist;
    var albumArtist = m.albumArtist;
    var year = m.year?.year;
    var title = m.title;
    var album = m.album;
    var trackNumber = m.trackNumber;
    // The library's generic reader fills "artist" from TPE2 (album artist)
    // before TPE1 (the track's artist), so a compilation reads as "Various
    // Artists" on every track. Read the raw frames for MP3 instead.
    if (ext == '.mp3') {
      final raw = readAllMetadata(file, getImage: false);
      if (raw is Mp3Metadata) {
        artist = raw.leadPerformer ?? raw.originalArtist ?? raw.bandOrOrchestra;
        albumArtist = raw.bandOrOrchestra;
        year = raw.year ?? raw.originalReleaseYear;
      }
      extras = id3Extras(_id3Tag(file));
    } else if (isOgg(path)) {
      try {
        final c = readOggComments(file.readAsBytesSync());
        extras = vorbisExtras(c.asMap());
        // The app writes Ogg comments with its own editor; read them with its
        // own parser too wherever the library came back empty, so a field
        // the library can't see (a spelling of the key, a "03 " it can't
        // parse) neither hides a tag nor fails the check after a save.
        title ??= c.first('TITLE');
        artist ??= c.first('ARTIST');
        album ??= c.first('ALBUM');
        albumArtist ??=
            c.first('ALBUMARTIST') ?? c.first('ALBUM ARTIST') ?? c.first('ALBUM_ARTIST');
        year ??= _leadingInt(c.first('DATE') ?? c.first('YEAR'), digits: 4);
        trackNumber ??= _leadingInt(c.first('TRACKNUMBER'));
      } on OggUnsupported {
        // Read by the library alone; not editable (see writeTagsAtomic).
      }
    } else if (ext == '.wav') {
      // The library writes ICRD as a bare year ("2001") but reads it with
      // DateTime.tryParse, which wants a full date, so a year it just wrote
      // reads back as null and every WAV save was refused. Read it here.
      year ??= wavInfoYear(_prefix(file, 1 << 20));
    } else if (ext == '.flac') {
      final raw = readAllMetadata(file, getImage: false);
      if (raw is VorbisMetadata) {
        extras = vorbisExtras({
          ...raw.unknowns,
          if (raw.isrc.isNotEmpty) kIsrc: raw.isrc.first,
          if (raw.comment.isNotEmpty) kComment: raw.comment.first,
          if (raw.description.isNotEmpty) kDescription: raw.description.first,
        });
      }
    }

    return TrackInfo(
      path: path,
      tags: TagSet(
        artist: artist,
        title: title,
        album: album,
        albumArtist: albumArtist,
        year: year,
        trackNumber: trackNumber,
        genre: m.genres.isEmpty ? null : m.genres.first,
      ).normalised(),
      coverCount: m.pictures.length,
      cover: cover,
      durationSeconds: m.duration?.inSeconds,
      extras: extras,
      coverKey: coverKey,
    );
  } catch (e) {
    if (isOgg(path)) {
      final own = _readOggOwn(file);
      if (own != null) return own;
    }
    return TrackInfo(
      path: path,
      tags: TagSet.empty,
      coverCount: 0,
      readError: '$e',
    );
  }
}

/// An Ogg file the library could not read, read with the app's own comment
/// parser (the one its Ogg writer uses), or null if that fails too. No
/// duration: the length check after a write is skipped when either side
/// lacks one.
TrackInfo? _readOggOwn(File file) {
  try {
    final c = readOggComments(file.readAsBytesSync());
    final pictures =
        c.comments.where((l) => l.toUpperCase().startsWith('METADATA_BLOCK_PICTURE=')).length;
    return TrackInfo(
      path: file.path,
      tags: TagSet(
        title: c.first('TITLE'),
        artist: c.first('ARTIST'),
        album: c.first('ALBUM'),
        albumArtist:
            c.first('ALBUMARTIST') ?? c.first('ALBUM ARTIST') ?? c.first('ALBUM_ARTIST'),
        year: _leadingInt(c.first('DATE') ?? c.first('YEAR'), digits: 4),
        trackNumber: _leadingInt(c.first('TRACKNUMBER')),
        genre: c.first('GENRE'),
      ).normalised(),
      coverCount: pictures,
      extras: vorbisExtras(c.asMap()),
    );
  } catch (_) {
    return null;
  }
}

/// The number a tag value starts with: "3", " 03/12" → 3; "2001-05" → 2001
/// with [digits] 4. Null for "A1", "", null.
int? _leadingInt(String? v, {int? digits}) {
  if (v == null) return null;
  final m = RegExp(digits == null ? r'^\s*(\d+)' : '^\\s*(\\d{$digits})').firstMatch(v);
  final n = m == null ? null : int.tryParse(m.group(1)!);
  return n == null || n == 0 && digits == null ? null : n;
}

/// What the file at [path] really holds for [label]'s field, for the error
/// message when a write's check fails: the next report then says whether the
/// value was written under another key, in a form the reader can't parse, or
/// not at all.
String rawFieldDump(String path, String label) {
  const keys = {
    'title': ['TITLE', 'TIT2'],
    'artist': ['ARTIST', 'TPE1'],
    'album': ['ALBUM', 'TALB'],
    'year': ['DATE', 'YEAR', 'TDRC', 'TYER'],
    'track': ['TRACKNUMBER', 'TRACK', 'TRCK'],
  };
  final want = keys[label] ?? const <String>[];
  final f = File(path);
  try {
    if (isOgg(path)) {
      final c = readOggComments(f.readAsBytesSync());
      final hits = [
        for (final line in c.comments)
          if (want.any((k) => line.toUpperCase().startsWith('$k=')) ||
              line.toUpperCase().contains(label.toUpperCase()))
            line.length > 40 ? '${line.substring(0, 40)}…' : line
      ];
      return '${c.codec.name}, ${c.comments.length} comments; '
          '${hits.isEmpty ? 'no $label comment' : hits.join(', ')}';
    }
    final head = _prefix(f, 1 << 16);
    final tag = hasId3v2(head) ? 'ID3v2.${head[3]}' : 'no ID3v2';
    return '${extensionOf(path)}, $tag, ${f.lengthSync()} bytes';
  } catch (e) {
    return 'unreadable: $e';
  }
}

/// The ID3v2 tag at the start of an MP3, and nothing more: its header says
/// how long it is. Reading a fixed 4 MB here pulled in most of every song,
/// which on a phone's shared storage was what made a library scan take hours
/// (tk-328d). A tag over 4 MB is left unread, as before.
Uint8List _id3Tag(File f) {
  final raf = f.openSync();
  try {
    final head = raf.readSync(10);
    if (!hasId3v2(head)) return head;
    final footer = head[5] & 0x10 != 0 ? 10 : 0;
    final want = 10 + readSyncsafe(head, 6) + footer;
    if (want > 4 << 20) return head;
    raf.setPositionSync(0);
    return raf.readSync(want);
  } finally {
    raf.closeSync();
  }
}

Uint8List _prefix(File f, int max) {
  final raf = f.openSync();
  try {
    final n = raf.lengthSync();
    return raf.readSync(n < max ? n : max);
  } finally {
    raf.closeSync();
  }
}

/// A short, stable key for some bytes (64-bit FNV-1a, hex).
String bytesKey(Uint8List b) {
  var h = 0xcbf29ce484222325;
  for (var i = 0; i < b.length; i++) {
    h ^= b[i];
    h = h * 0x100000001b3;
  }
  return h.toUnsigned(64).toRadixString(16);
}

/// What a write did.
class WriteResult {
  const WriteResult.ok({
    required this.before,
    required this.coversBefore,
    this.originalTagBlock,
    this.unchanged = false,
  }) : error = null;
  const WriteResult.failed(this.error, {this.before, this.coversBefore = 0})
      : originalTagBlock = null,
        unchanged = false;

  final String? error;

  /// The tags as they were.
  final TagSet? before;
  final int coversBefore;

  /// For an MP3: the original ID3v2 block, byte for byte (empty if the file
  /// had none). For Ogg: the original header pages. Undo puts exactly this
  /// back, so it restores frames and comments this app never looked at.
  final Uint8List? originalTagBlock;

  /// True when there was nothing to change, so the file was not touched.
  final bool unchanged;

  bool get ok => error == null;
}

/// Only the fields that would actually change the file.
///
/// Rewriting a field with what it already says is not harmless: a genre of
/// `Jazz/Blues/Rock` reads back as `Jazz`, and writing `Jazz` would lose the
/// other two. So a field the user left as it was is not written at all.
TagSet changedFields(TagSet before, TagSet wanted) {
  final b = before.normalised();
  final w = wanted.normalised();
  T? diff<T>(T? want, T? was) => (want != null && want != was) ? want : null;
  return TagSet(
    artist: diff(w.artist, b.artist),
    title: diff(w.title, b.title),
    album: diff(w.album, b.album),
    albumArtist: diff(w.albumArtist, b.albumArtist),
    year: diff(w.year, b.year),
    trackNumber: diff(w.trackNumber, b.trackNumber),
    genre: diff(w.genre, b.genre),
  );
}

void _applyTags(ParserTag m, TagSet t, {required bool exact}) {
  // In normal writes a blank field means "leave it alone"; in an exact write
  // (undo for non-MP3 files) it means "this was empty, make it empty again".
  void set<T>(T? value, void Function(T?) setter) {
    if (value != null || exact) setter(value);
  }

  set<String>(t.artist, m.setArtist);
  set<String>(t.title, m.setTitle);
  set<String>(t.album, m.setAlbum);
  set<int>(t.trackNumber, m.setTrackNumber);
  if (t.year != null) {
    m.setYear(DateTime(t.year!));
  } else if (exact) {
    m.setYear(null);
  }
  if (t.genre != null) {
    m.setGenres([t.genre!]);
  } else if (exact) {
    m.setGenres(const []);
  }
  if (t.albumArtist != null || exact) {
    switch (m) {
      case VorbisMetadata():
        m.albumArtist = t.albumArtist == null ? [] : [t.albumArtist!];
      case ApeMetadata():
        m.albumArtist = t.albumArtist;
      default:
        // MP4 and RIFF have no album-artist field in this library; the
        // field is shown but not written for those formats.
        break;
    }
  }
}

String _tmpPathFor(String path) {
  final slash = path.lastIndexOf(RegExp(r'[\\/]'));
  final dir = path.substring(0, slash + 1);
  final name = path.substring(slash + 1);
  // The real extension is kept on the end: the read-back check after a write
  // decides how to parse the copy by its extension.
  return '$dir.$name.mp3sorter-tmp${extensionOf(path)}';
}

/// Checks a freshly written copy against what was asked for, and throws if
/// anything is off. Uses the tag *library* to read it back — a different
/// parser from the one that wrote an MP3 — so a mistake in either shows up.
void _verify(
  TrackInfo before,
  TrackInfo after,
  TagSet written, {
  required int expectedCovers,
  required bool exactCovers,
}) {
  if (after.readError != null) {
    throw StateError('the written copy could not be read back');
  }
  for (final (label, wanted, got) in [
    ('title', written.title, after.tags.title),
    ('artist', written.artist, after.tags.artist),
    ('album', written.album, after.tags.album),
    ('year', written.year, after.tags.year),
    ('track', written.trackNumber, after.tags.trackNumber),
  ]) {
    if (wanted != null && wanted != got) {
      throw StateError('$label did not stick (wanted "$wanted", got "$got")');
    }
  }
  final coversWrong = exactCovers
      ? after.coverCount != expectedCovers
      : after.coverCount < expectedCovers;
  if (coversWrong) {
    throw StateError('covers went from ${before.coverCount} to '
        '${after.coverCount}, expected $expectedCovers — refusing to save');
  }
  if (before.durationSeconds != null &&
      after.durationSeconds != null &&
      (before.durationSeconds! - after.durationSeconds!).abs() > 1) {
    throw StateError('the audio length changed — refusing to save');
  }
}

/// Writes [bytes] next to [path], has [check] inspect the copy, then renames
/// it over the original. On any failure the copy is deleted and the original
/// is untouched.
void _commit(String path, Uint8List? bytes, void Function(File tmp) prepare,
    void Function(File tmp) check) {
  final tmp = File(_tmpPathFor(path));
  try {
    if (bytes != null) {
      tmp.writeAsBytesSync(bytes, flush: true);
    } else {
      File(path).copySync(tmp.path);
    }
    prepare(tmp);
    check(tmp);
    tmp.renameSync(path);
  } catch (_) {
    try {
      if (tmp.existsSync()) tmp.deleteSync();
    } catch (_) {}
    rethrow;
  }
}

/// Writes [tags] (and [cover], if given) into the file at [path], atomically.
///
/// * Only fields that differ from what the file already says are written
///   (see [changedFields]); blank fields are left alone.
/// * [cover] is embedded only when the file has none. An existing cover is
///   never replaced or dropped: if the written copy has fewer pictures than
///   the original, the write is refused and the original kept.
/// * MP3s are edited frame by frame (see `id3.dart`), so frames this app does
///   not know about survive. Other formats go through the tag library.
WriteResult writeTagsAtomic(String path, TagSet tags, {CoverImage? cover}) {
  if (!canWrite(path)) {
    return WriteResult.failed(
        "${extensionOf(path)} tags can't be written yet — nothing was changed");
  }
  final src = File(path);
  if (!src.existsSync()) {
    return const WriteResult.failed('the file is gone — moved or deleted?');
  }

  final isMp3 = extensionOf(path) == '.mp3';
  final ogg = isOgg(path);
  final before = readTrackInfo(path, withCover: false);
  if (before.readError != null && !isMp3) {
    // Writing into a file whose tags could not be parsed risks rewriting a
    // structure the library misunderstood. MP3 is the exception: one that
    // fails to parse usually just has no tag, which the editor handles.
    return WriteResult.failed(
        "this file's tags couldn't be read, so they weren't touched");
  }

  final change = changedFields(before.tags, tags);
  final addCover = cover != null && before.coverCount == 0;
  if (change.isEmpty && !addCover) {
    return WriteResult.ok(
        before: before.tags, coversBefore: before.coverCount, unchanged: true);
  }
  final expectedCovers = addCover ? 1 : before.coverCount;

  try {
    Uint8List? undoBlock;
    var viaId3 = false;
    Uint8List? newBytes;
    if (isMp3) {
      final original = src.readAsBytesSync();
      try {
        undoBlock = originalTagBlock(original);
        newBytes = editMp3Bytes(
          original,
          Id3Edit(
            title: change.title,
            artist: change.artist,
            album: change.album,
            albumArtist: change.albumArtist,
            year: change.year,
            trackNumber: change.trackNumber,
            genre: change.genre,
            cover: addCover ? cover.bytes : null,
            coverMime: addCover ? cover.mimeType : null,
          ),
        );
        viaId3 = true;
      } on Id3Unsupported {
        // An unusual tag (v2.2, unsynchronised…). Fall through to the
        // library, which rebuilds the tag; the undo block still holds the
        // original, so undo is still exact.
        undoBlock = original.sublist(0, _tagLengthLoose(original));
      }
    } else if (ogg) {
      final original = src.readAsBytesSync();
      try {
        undoBlock = originalOggHeaderPages(original);
        newBytes = editOggBytes(
          original,
          OggEdit(
            title: change.title,
            artist: change.artist,
            album: change.album,
            albumArtist: change.albumArtist,
            year: change.year,
            trackNumber: change.trackNumber,
            genre: change.genre,
            cover: addCover ? cover.bytes : null,
            coverMime: addCover ? cover.mimeType : null,
          ),
        );
        viaId3 = true; // written by our own editor; the library only checks
      } on OggUnsupported catch (e) {
        // Chained streams, Ogg FLAC, a damaged header: the library has no
        // Ogg writer to fall back on, so refuse rather than half-write.
        return WriteResult.failed("this Ogg file can't be edited safely "
            '(${e.reason}) — nothing was changed',
            before: before.tags, coversBefore: before.coverCount);
      }
    }

    _commit(
      path,
      newBytes,
      (tmp) {
        if (viaId3) return;
        updateMetadata(tmp, (m) {
          _applyTags(m, change, exact: false);
          if (addCover) {
            m.setPictures(
                [Picture(cover.bytes, cover.mimeType, PictureType.coverFront)]);
          }
        });
      },
      (tmp) {
        try {
          _verify(before, readTrackInfo(tmp.path, withCover: false), change,
              expectedCovers: expectedCovers, exactCovers: false);
        } on StateError catch (e) {
          final label = RegExp(r'^(\w+) did not stick').firstMatch(e.message)?.group(1);
          if (label == null) rethrow;
          throw StateError('${e.message} [${rawFieldDump(tmp.path, label)}]');
        }
      },
    );
    return WriteResult.ok(
      before: before.tags,
      coversBefore: before.coverCount,
      originalTagBlock: undoBlock,
    );
  } catch (e) {
    return WriteResult.failed('$e',
        before: before.tags, coversBefore: before.coverCount);
  }
}

/// The length of an ID3v2 tag from its header alone, without walking frames
/// (for the fallback path, where the frames are what could not be walked).
int _tagLengthLoose(Uint8List b) {
  if (!hasId3v2(b)) return 0;
  final len = 10 + readSyncsafe(b, 6) + ((b[5] & 0x10) != 0 ? 10 : 0);
  return len > b.length ? 0 : len;
}

/// Undoes a write.
///
/// For an MP3 with a saved [originalTagBlock] the original tag goes back byte
/// for byte. Otherwise the [before] tags are written exactly (blanks
/// included), and a cover this app added is removed when [coversBefore] was 0.
WriteResult undoWrite(
  String path, {
  Uint8List? originalTagBlock,
  required TagSet before,
  required int coversBefore,
}) {
  final src = File(path);
  if (!src.existsSync()) {
    return const WriteResult.failed('the file is gone — moved or deleted?');
  }
  final now = readTrackInfo(path, withCover: false);
  try {
    if (originalTagBlock != null) {
      final current = src.readAsBytesSync();
      final restored = isOgg(path)
          ? restoreOggHeaderPages(current, originalTagBlock)
          : replaceTagBlock(current, originalTagBlock);
      _commit(path, restored, (_) {}, (tmp) {
        final after = readTrackInfo(tmp.path, withCover: false);
        _verify(now, after, before.normalised(),
            expectedCovers: coversBefore, exactCovers: true);
      });
    } else {
      _commit(path, null, (tmp) {
        updateMetadata(tmp, (m) {
          _applyTags(m, before.normalised(), exact: true);
          if (coversBefore == 0) m.setPictures(const []);
        });
      }, (tmp) {
        final after = readTrackInfo(tmp.path, withCover: false);
        _verify(now, after, before.normalised(),
            expectedCovers: coversBefore, exactCovers: coversBefore == 0);
      });
    }
    return WriteResult.ok(before: now.tags, coversBefore: now.coverCount);
  } catch (e) {
    return WriteResult.failed('$e');
  }
}

/// Removes temporary files left by a write that was killed mid-way (the
/// phone died, the app was swiped away). Safe: the originals were never
/// touched, so these are only ever stale copies.
int cleanStaleTemps(String dir) {
  var removed = 0;
  try {
    for (final e in Directory(dir).listSync(recursive: true, followLinks: false)) {
      if (e is File && e.path.contains('.mp3sorter-tmp')) {
        try {
          e.deleteSync();
          removed++;
        } catch (_) {}
      }
    }
  } catch (_) {}
  return removed;
}

/// The year from a WAV's LIST/INFO ICRD chunk ("2001", "2001-05-03"…), or
/// null. Walks the top-level RIFF chunks in [head]; a chunk past its end is
/// simply not seen.
int? wavInfoYear(Uint8List head) {
  if (head.length < 12 ||
      String.fromCharCodes(head, 0, 4) != 'RIFF' ||
      String.fromCharCodes(head, 8, 12) != 'WAVE') {
    return null;
  }
  int u32(int o) =>
      head[o] | head[o + 1] << 8 | head[o + 2] << 16 | head[o + 3] << 24;
  var o = 12;
  while (o + 8 <= head.length) {
    final id = String.fromCharCodes(head, o, o + 4);
    final size = u32(o + 4);
    final body = o + 8;
    if (id == 'LIST' &&
        body + 4 <= head.length &&
        String.fromCharCodes(head, body, body + 4) == 'INFO') {
      var i = body + 4;
      final end = (body + size).clamp(0, head.length);
      while (i + 8 <= end) {
        final sub = String.fromCharCodes(head, i, i + 4);
        final n = u32(i + 4);
        if (sub == 'ICRD' && i + 8 + n <= end) {
          final text = String.fromCharCodes(head, i + 8, i + 8 + n);
          final m = RegExp(r'(1[89]|20)\d\d').firstMatch(text);
          return m == null ? null : int.parse(m.group(0)!);
        }
        i += 8 + n + (n.isOdd ? 1 : 0);
      }
    }
    o = body + size + (size.isOdd ? 1 : 0);
  }
  return null;
}
