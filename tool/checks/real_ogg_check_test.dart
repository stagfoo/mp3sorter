// Run against copies of real files: REAL_OGG=/path/a.opus flutter test tool/checks/real_ogg_check_test.dart
// Writes tags, checks they read back with the tag library, undoes, and
// compares the bytes with the original. Never point it at the collection
// itself: copy the files first.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mp3sorter/core/tag_io.dart';
import 'package:mp3sorter/core/tags.dart';

void main() {
  final paths = (Platform.environment['REAL_OGG'] ?? '').split(':').where((p) => p.isNotEmpty);
  for (final path in paths) {
    test('round trip $path', () {
      final orig = File(path).readAsBytesSync();
      final before = readTrackInfo(path);
      final r = writeTagsAtomic(path, const TagSet(album: 'Round Trip Album', trackNumber: 7, year: 1999));
      expect(r.ok, isTrue, reason: r.error);
      final after = readTrackInfo(path);
      expect(after.tags.album, 'Round Trip Album');
      expect(after.tags.title, before.tags.title);
      expect(after.coverCount, before.coverCount);
      expect(after.extras.keys.toSet().containsAll(before.extras.keys), isTrue);
      expect(after.durationSeconds, before.durationSeconds);
      final u = undoWrite(path, originalTagBlock: r.originalTagBlock, before: r.before!, coversBefore: r.coversBefore);
      expect(u.ok, isTrue, reason: u.error);
      expect(File(path).readAsBytesSync(), orig);
    });
  }
}
