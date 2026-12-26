// Times the library scan's per-folder work on a real folder of music.
//   SCAN_BENCH_DIR=/path/to/music flutter test tool/bench/
// Lives in tool/ so a normal `flutter test` never runs it.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mp3sorter/core/folder_loader.dart';
import 'package:mp3sorter/core/library.dart';
import 'package:mp3sorter/core/tag_io.dart';

void main() {
  final root = Platform.environment['SCAN_BENCH_DIR'];
  test('scan bench', () async {
    if (root == null) return;
    var sw = Stopwatch()..start();
    final paths = await scanFolder(root);
    print('list: ${paths.length} files in ${sw.elapsedMilliseconds} ms');
    final dirs = <String, List<String>>{};
    for (final p in paths) {
      dirs.putIfAbsent(dirOf(p), () => []).add(p);
    }
    final audioDirs = dirs.keys.toSet();
    sw = Stopwatch()..start();
    for (final p in paths.take(20)) {
      readTrackInfo(p, withCover: false);
    }
    print('readTrackInfo: ${(sw.elapsedMicroseconds / 20 / 1000).toStringAsFixed(1)} ms/track');
    sw = Stopwatch()..start();
    for (final MapEntry(key: d, value: ps) in dirs.entries) {
      loadFolderContext(FolderJob(root: root, dir: d, paths: ps, audioDirs: audioDirs));
    }
    final ms = sw.elapsedMilliseconds;
    print('loadFolderContext, one by one: $ms ms for ${dirs.length} folders (${(ms / dirs.length).toStringAsFixed(0)} ms/folder)');
  }, timeout: const Timeout(Duration(minutes: 20)));
}
