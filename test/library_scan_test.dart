// The library scan end to end on real (tiny) MP3 files (tk-328d): artists
// come out grouped, a second open is served from the cache without reading
// the folders again, and a retagged folder is read again.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mp3sorter/core/store.dart';
import 'package:mp3sorter/core/tag_io.dart';
import 'package:mp3sorter/core/tags.dart';
import 'package:mp3sorter/ui/tagger.dart';

/// An MP3 frame header and silence: enough for the tag writer and reader.
List<int> _silentMp3() => [for (var i = 0; i < 40; i++) ...[0xFF, 0xFB, 0x90, 0x64, ...List.filled(413, 0)]];

void main() {
  // Tagger owns an audio player, which wants the platform channels.
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp, root, app;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('mp3sorter-libscan');
    root = Directory('${tmp.path}/Music')..createSync();
    app = Directory('${tmp.path}/app')..createSync();
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<void> track(String dir, String file, String artist, String album) async {
    final d = Directory('${root.path}/$dir')..createSync(recursive: true);
    final f = File('${d.path}/$file')..writeAsBytesSync(_silentMp3());
    writeTagsAtomic(f.path, TagSet(artist: artist, title: file, album: album));
  }

  Future<Tagger> open() async => Tagger.open(
        appDir: app,
        settings: await Settings.load(app),
        journal: await Journal.load(app),
        root: root.path,
      );

  test('groups by artist, then serves an unchanged library from the cache', () async {
    for (var a = 0; a < 6; a++) {
      for (var t = 1; t <= 3; t++) {
        await track('Band $a - Album $a', '0$t Song.mp3', 'Band ${a % 3}', 'Album $a');
      }
    }
    final t1 = await open();
    final seen = <int>[];
    t1.addListener(() { if (t1.artists != null) seen.add(t1.artists!.length); });
    await t1.scanLibrary();
    expect(t1.scanProgress, isNull);
    final names = {for (final a in t1.artists!) a.name: a.paths.length};
    expect(names, {'Band 0': 6, 'Band 1': 6, 'Band 2': 6});
    expect(seen, isNotEmpty);
    t1.dispose();

    // Second open: the folders are unchanged, so the artists come from the
    // cache.
    final cacheDir = Directory('${app.path}/scan_cache');
    expect(cacheDir.listSync(), hasLength(1));
    final t2 = await open();
    await t2.scanLibrary();
    expect({for (final a in t2.artists!) a.name: a.paths.length}, names);
    // no folder was read: none has a context loaded
    expect(t2.queue.where((p) => t2.contextOf(p) != null), isEmpty);
    t2.dispose();

    // Retag one folder: only that one is read again, and its new artist shows.
    final dir = '${root.path}/Band 4 - Album 4';
    for (final f in Directory(dir).listSync().whereType<File>()) {
      writeTagsAtomic(f.path, TagSet(artist: 'New Band', title: 'x', album: 'Album 4'));
    }
    final t3 = await open();
    await t3.scanLibrary();
    final after = {for (final a in t3.artists!) a.name: a.paths.length};
    expect(after['New Band'], 3);
    expect(after['Band 1'], 3);
    // only the retagged folder was read
    expect({for (final p in t3.queue) if (t3.contextOf(p) != null) p.substring(0, p.lastIndexOf('/'))}, {dir});
    t3.dispose();
  });
}
