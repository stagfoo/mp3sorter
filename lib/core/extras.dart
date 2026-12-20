/// The tags this app doesn't edit but reads for context: MusicBrainz ids
/// that Picard left behind, ISRCs, comments, and the YouTube description a
/// downloader kept. Keys are normalised to the Vorbis names
/// (MUSICBRAINZ_ALBUMID…) whatever the format, so the context engine asks
/// one question.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'id3.dart';

const String kMbAlbumId = 'MUSICBRAINZ_ALBUMID';
const String kMbReleaseGroupId = 'MUSICBRAINZ_RELEASEGROUPID';
const String kMbRecordingId = 'MUSICBRAINZ_TRACKID';
const String kMbArtistId = 'MUSICBRAINZ_ARTISTID';
const String kMbAlbumArtistId = 'MUSICBRAINZ_ALBUMARTISTID';
const String kIsrc = 'ISRC';
const String kComment = 'COMMENT';
const String kDescription = 'DESCRIPTION';

const Map<String, String> _txxx = {
  'musicbrainz album id': kMbAlbumId,
  'musicbrainz release group id': kMbReleaseGroupId,
  'musicbrainz artist id': kMbArtistId,
  'musicbrainz album artist id': kMbAlbumArtistId,
  'musicbrainz release track id': 'MUSICBRAINZ_RELEASETRACKID',
  'musicbrainz album type': 'RELEASETYPE',
  'musicbrainz album status': 'RELEASESTATUS',
  'acoustid id': 'ACOUSTID_ID',
  'synopsis': kDescription,
  'description': kDescription,
  'purl': 'PURL',
};

/// Splits [b] at its first terminator for text encoding [enc] (two zero
/// bytes, aligned, for UTF-16), returning (before, after).
(Uint8List, Uint8List) _splitTerminated(Uint8List b, int enc) {
  final wide = enc == 1 || enc == 2;
  for (var i = 0; i < b.length; i += wide ? 2 : 1) {
    if (wide) {
      if (i + 1 < b.length && b[i] == 0 && b[i + 1] == 0) {
        return (b.sublist(0, i), b.sublist(i + 2));
      }
    } else if (b[i] == 0) {
      return (b.sublist(0, i), b.sublist(i + 1));
    }
  }
  return (b, Uint8List(0));
}

String _decode(int enc, Uint8List body) =>
    decodeTextFrame(Uint8List.fromList([enc, ...body]));

/// Extras from an ID3v2 tag at the front of [prefix]. Never throws.
Map<String, String> id3Extras(Uint8List prefix) {
  final out = <String, String>{};
  try {
    final tag = parseId3(prefix);
    if (tag == null) return out;
    for (final f in tag.frames) {
      final d = f.data;
      if (d.isEmpty) continue;
      switch (f.id) {
        case 'TXXX':
          final enc = d[0];
          final (desc, value) = _splitTerminated(d.sublist(1), enc);
          final key = _txxx[_decode(enc, desc).toLowerCase()];
          final v = _decode(enc, value);
          if (key != null && v.isNotEmpty) out.putIfAbsent(key, () => v);
        case 'UFID':
          final (owner, id) = _splitTerminated(d, 0);
          if (latin1.decode(owner).contains('musicbrainz.org') && id.isNotEmpty) {
            out.putIfAbsent(kMbRecordingId, () => latin1.decode(id).trim());
          }
        case 'TSRC':
          final v = decodeTextFrame(d);
          if (v.isNotEmpty) out.putIfAbsent(kIsrc, () => v);
        case 'COMM':
          if (d.length < 4) continue;
          final enc = d[0];
          final (_, text) = _splitTerminated(d.sublist(4), enc);
          final v = _decode(enc, text);
          if (v.isNotEmpty) out.putIfAbsent(kComment, () => v);
      }
    }
  } on Id3Unsupported {
    // Unusual tag shapes: no extras, the main fields still come from the
    // tag library.
  } catch (_) {}
  return out;
}

/// Extras from Vorbis comments (FLAC, Ogg Opus/Vorbis), keys upper-cased.
Map<String, String> vorbisExtras(Map<String, String> comments) {
  final out = <String, String>{};
  comments.forEach((k, v) {
    final key = k.toUpperCase();
    if (key == 'METADATA_BLOCK_PICTURE' || key == 'COVERART') return;
    if (key == 'SYNOPSIS') {
      out.putIfAbsent(kDescription, () => v);
    } else {
      out.putIfAbsent(key, () => v);
    }
  });
  return out;
}
