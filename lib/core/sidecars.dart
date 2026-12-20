/// Reading the files that sit beside music and say what it is: cue sheets,
/// playlists, and the description YouTube puts on auto-generated uploads.
/// Pure text parsing; the context engine turns the results into evidence.
library;

/// One track of a cue sheet.
class CueTrack {
  const CueTrack(this.number, {this.title, this.performer, this.file});
  final int number;
  final String? title;
  final String? performer;

  /// The FILE the track is in (a whole-album image, or one file per track).
  final String? file;
}

class CueSheet {
  const CueSheet({this.title, this.performer, this.year, this.genre, this.tracks = const []});
  final String? title;
  final String? performer;
  final int? year;
  final String? genre;
  final List<CueTrack> tracks;
}

String? _unquote(String s) {
  var v = s.trim();
  if (v.length >= 2 && v.startsWith('"') && v.endsWith('"')) {
    v = v.substring(1, v.length - 1);
  }
  return v.isEmpty ? null : v;
}

/// Parses a cue sheet. Unknown commands are ignored; a garbled sheet gives
/// whatever was readable, never an exception.
CueSheet parseCue(String text) {
  String? title, performer, genre;
  int? year;
  final tracks = <CueTrack>[];
  String? file;
  int? num;
  String? tTitle, tPerf;
  void flush() {
    if (num != null) {
      tracks.add(CueTrack(num!, title: tTitle, performer: tPerf, file: file));
    }
    num = null;
    tTitle = tPerf = null;
  }

  for (final raw in text.split(RegExp(r'\r?\n'))) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    final sp = line.indexOf(' ');
    final cmd = (sp < 0 ? line : line.substring(0, sp)).toUpperCase();
    final rest = sp < 0 ? '' : line.substring(sp + 1);
    switch (cmd) {
      case 'FILE':
        flush();
        final m = RegExp(r'^"(.*)"|^(\S+)').firstMatch(rest);
        file = m?.group(1) ?? m?.group(2);
      case 'TRACK':
        flush();
        num = int.tryParse(rest.split(' ').first);
      case 'TITLE':
        if (num != null) {
          tTitle = _unquote(rest);
        } else {
          title = _unquote(rest);
        }
      case 'PERFORMER':
        if (num != null) {
          tPerf = _unquote(rest);
        } else {
          performer = _unquote(rest);
        }
      case 'REM':
        final m = RegExp(r'^(\w+)\s+(.*)$').firstMatch(rest);
        if (m == null) break;
        final k = m.group(1)!.toUpperCase();
        if (k == 'DATE') year = int.tryParse(RegExp(r'\d{4}').firstMatch(m.group(2)!)?.group(0) ?? '');
        if (k == 'GENRE') genre = _unquote(m.group(2)!);
    }
  }
  flush();
  return CueSheet(title: title, performer: performer, year: year, genre: genre, tracks: tracks);
}

/// One playlist entry: the path as written, and what #EXTINF said.
class PlaylistEntry {
  const PlaylistEntry(this.path, {this.artist, this.title, this.seconds});
  final String path;
  final String? artist;
  final String? title;
  final int? seconds;

  /// The file name part, for matching against tracks wherever they moved.
  String get fileName => path.split(RegExp(r'[\\/]')).last;
}

/// Parses an .m3u/.m3u8 playlist. Entries without #EXTINF still come back
/// (with just a path), since the path alone can't name anything, they are
/// simply not useful as evidence.
List<PlaylistEntry> parseM3u(String text) {
  final out = <PlaylistEntry>[];
  String? artist, title;
  int? secs;
  for (final raw in text.split(RegExp(r'\r?\n'))) {
    final line = raw.trim().replaceFirst('\uFEFF', '');
    if (line.isEmpty) continue;
    if (line.startsWith('#EXTINF:')) {
      final body = line.substring(8);
      final comma = body.indexOf(',');
      if (comma < 0) continue;
      secs = int.tryParse(body.substring(0, comma).split(' ').first);
      if (secs != null && secs <= 0) secs = null;
      final name = body.substring(comma + 1).trim();
      final dash = name.indexOf(' - ');
      if (dash > 0) {
        artist = name.substring(0, dash).trim();
        title = name.substring(dash + 3).trim();
      } else {
        artist = null;
        title = name.isEmpty ? null : name;
      }
      continue;
    }
    if (line.startsWith('#')) continue;
    out.add(PlaylistEntry(line, artist: artist, title: title, seconds: secs));
    artist = title = null;
    secs = null;
  }
  return out;
}

/// What YouTube's auto-generated description says:
///
/// ```
/// Provided to YouTube by Universal Music Group
///
/// Woman · Wolfmother
///
/// Wolfmother
///
/// ℗ 2005 Modular Recordings
///
/// Released on: 2006-01-01
/// ```
class VideoDescription {
  const VideoDescription({this.title, this.artists = const [], this.album, this.year});
  final String? title;
  final List<String> artists;
  final String? album;
  final int? year;
}

VideoDescription? parseVideoDescription(String text) {
  if (!text.contains('Provided to YouTube by')) return null;
  final blocks = text
      .split(RegExp(r'\r?\n\s*\r?\n'))
      .map((b) => b.trim())
      .where((b) => b.isNotEmpty)
      .toList();
  final start = blocks.indexWhere((b) => b.startsWith('Provided to YouTube by'));
  if (start < 0 || start + 1 >= blocks.length) return null;
  final head = blocks[start + 1].split(' · ').map((s) => s.trim()).toList();
  if (head.isEmpty || head.first.isEmpty) return null;
  String? album;
  if (start + 2 < blocks.length) {
    final b = blocks[start + 2];
    if (!b.startsWith('℗') && !b.startsWith('©') && !b.contains(':') && !b.contains('\n')) {
      album = b;
    }
  }
  int? year;
  final released = RegExp(r'Released on:\s*(\d{4})').firstMatch(text);
  final phono = RegExp(r'℗\s*(\d{4})').firstMatch(text);
  // ℗ is the recording's year, usually the original release; "Released
  // on" is often just when the label put it on YouTube.
  year = int.tryParse((phono ?? released)?.group(1) ?? '');
  return VideoDescription(
    title: head.first,
    artists: head.skip(1).where((s) => s.isNotEmpty).toList(),
    album: album,
    year: year,
  );
}
