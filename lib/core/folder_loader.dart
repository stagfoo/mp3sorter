/// Reads one folder's tracks, cue sheets and playlists and builds its
/// context. Synchronous on purpose: the tagger runs it in a background
/// isolate, once per folder, the first time a card from that folder shows.
library;

import 'dart:io';

import 'context.dart';
import 'library.dart' show dirOf;
import 'sidecars.dart';
import 'tag_io.dart';

class FolderJob {
  const FolderJob({required this.root, required this.dir, required this.paths, required this.audioDirs});
  final String root;
  final String dir;

  /// The audio files in [dir].
  final List<String> paths;
  final Set<String> audioDirs;
}

List<String> _textFiles(String dir, bool Function(String lower) want) {
  final out = <String>[];
  try {
    for (final e in Directory(dir).listSync(followLinks: false)) {
      if (e is! File || !want(e.path.toLowerCase())) continue;
      try {
        if (e.lengthSync() > 2 << 20) continue; // not a real cue or playlist
        out.add(e.readAsStringSync());
      } on FileSystemException {
        // Not UTF-8: try Latin-1, the usual alternative for old cue sheets.
        try {
          out.add(String.fromCharCodes(e.readAsBytesSync()));
        } catch (_) {}
      }
    }
  } catch (_) {}
  return out;
}

bool _isPlaylist(String p) => p.endsWith('.m3u') || p.endsWith('.m3u8');

/// The folder's context: reads every track's tags (not covers' bytes), the
/// cue sheets beside them, and playlists in the folder and each folder
/// above it up to the opened one.
FolderContext loadFolderContext(FolderJob job) {
  final tracks = [for (final p in job.paths) readTrackInfo(p, withCover: false)];
  final cues = _textFiles(job.dir, (p) => p.endsWith('.cue'));
  final playlists = <PlaylistEntry>[];
  var d = job.dir;
  for (var hops = 0; hops < 8; hops++) {
    for (final text in _textFiles(d, _isPlaylist)) {
      playlists.addAll(parseM3u(text));
    }
    if (d == job.root || !d.startsWith(job.root)) break;
    d = dirOf(d);
  }
  return buildFolderContext(FolderInput(
    root: job.root,
    dir: job.dir,
    tracks: tracks,
    audioDirs: job.audioDirs,
    cueSheets: cues,
    playlists: playlists,
  ));
}
