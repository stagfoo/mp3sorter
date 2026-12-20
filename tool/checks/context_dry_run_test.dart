// Runs the folder context engine over a real collection and prints what it
// would suggest for fields the tags leave empty. Read-only.
//
//   COLLECTION=/run/media/al/2TB_EXT/music [DIRS=shinedown:wolfmothrr] \
//     flutter test tool/checks/context_dry_run_test.dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mp3sorter/core/context.dart';
import 'package:mp3sorter/core/evidence.dart';
import 'package:mp3sorter/core/library.dart';
import 'package:mp3sorter/core/sidecars.dart';
import 'package:mp3sorter/core/tag_io.dart';

void main() {
  final root = Platform.environment['COLLECTION'];
  if (root == null) return;
  final only = (Platform.environment['DIRS'] ?? '').split(':').where((s) => s.isNotEmpty).toList();
  final minimum = double.tryParse(Platform.environment['MIN'] ?? '') ?? 0.6;

  test('dry run over $root', () async {
    final all = await scanFolder(root);
    final byDir = <String, List<String>>{};
    for (final p in all) {
      byDir.putIfAbsent(dirOf(p), () => []).add(p);
    }
    final audioDirs = byDir.keys.toSet();
    final playlists = <PlaylistEntry>[];
    for (final e in Directory(root).listSync()) {
      if (e is File && RegExp(r'\.m3u8?$', caseSensitive: false).hasMatch(e.path)) {
        playlists.addAll(parseM3u(e.readAsStringSync()));
      }
    }
    final roles = <FolderRole, int>{};
    final filled = <Field, int>{};
    final missing = <Field, int>{};
    var tracks = 0;
    for (final dir in byDir.keys) {
      final rel = dir == root ? '.' : dir.substring(root.length + 1);
      if (only.isNotEmpty && !only.any((o) => rel == o || rel.startsWith('$o/'))) continue;
      final infos = [for (final p in byDir[dir]!) readTrackInfo(p, withCover: false)];
      final cues = [
        for (final e in Directory(dir).listSync())
          if (e is File && e.path.toLowerCase().endsWith('.cue')) e.readAsStringSync()
      ];
      final ctx = buildFolderContext(FolderInput(
          root: root, dir: dir, tracks: infos, audioDirs: audioDirs, cueSheets: cues, playlists: playlists));
      roles.update(ctx.role, (v) => v + 1, ifAbsent: () => 1);
      final verbose = only.isNotEmpty || Platform.environment['VERBOSE'] != null;
      if (verbose) {
        // ignore: avoid_print
        print('\n== $rel  [${ctx.role.name}] ${ctx.roleNote}  clusters: ${ctx.clusters.map((c) => c.length).toList()}');
      }
      for (final info in infos) {
        tracks++;
        final b = ctx.beliefsFor(info.path);
        final lines = <String>[];
        for (final f in [Field.artist, Field.title, Field.album, Field.albumArtist, Field.year, Field.trackNumber]) {
          if (fieldOf(info.tags, f) != null) continue;
          missing.update(f, (v) => v + 1, ifAbsent: () => 1);
          final best = b.best(f);
          if (best == null || best.probability < minimum) continue;
          filled.update(f, (v) => v + 1, ifAbsent: () => 1);
          lines.add('   ${fieldLabel(f)}: ${best.value} (${(best.probability * 100).round()}%: ${best.reasons.join('; ')})');
        }
        if (verbose && lines.isNotEmpty) {
          // ignore: avoid_print
          print('  ${splitPath(info.path).$2}\n${lines.join('\n')}');
        }
      }
    }
    // ignore: avoid_print
    print('\n$tracks tracks; folder roles $roles\nmissing $missing\nfilled at ≥$minimum $filled');
  }, timeout: const Timeout(Duration(minutes: 20)));
}
