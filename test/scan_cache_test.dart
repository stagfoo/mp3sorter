// The library scan's cache between runs (tk-328d): a folder is only read
// again when what's in it changes.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mp3sorter/core/scan_cache.dart';

void main() {
  late Directory tmp, music, app;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('mp3sorter-scan');
    music = Directory('${tmp.path}/music/Artist - Album')..createSync(recursive: true);
    app = Directory('${tmp.path}/app')..createSync();
    File('${music.path}/01 One.mp3').writeAsBytesSync(List.filled(100, 1));
    File('${music.path}/02 Two.mp3').writeAsBytesSync(List.filled(200, 2));
    File('${music.path}/cover.jpg').writeAsBytesSync(List.filled(50, 3));
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('the signature covers audio files and sidecars, not pictures', () {
    final a = folderSignature(music.path)!;
    expect(a.split('\n'), hasLength(2));
    File('${music.path}/folder.jpg').writeAsBytesSync([1, 2, 3]);
    expect(folderSignature(music.path), a, reason: 'a new picture changes no artist');
    File('${music.path}/album.cue').writeAsStringSync('FILE "01 One.mp3" MP3');
    expect(folderSignature(music.path), isNot(a), reason: 'a cue sheet can');
    expect(folderSignature('${tmp.path}/missing'), isNull);
  });

  test('a retag (new size or date) or a new track changes the signature', () {
    final a = folderSignature(music.path)!;
    File('${music.path}/02 Two.mp3').writeAsBytesSync(List.filled(260, 2));
    final b = folderSignature(music.path)!;
    expect(b, isNot(a));
    File('${music.path}/03 Three.flac').writeAsBytesSync([9]);
    expect(folderSignature(music.path), isNot(b));
  });

  test('round trip: an unchanged folder comes back, a changed one is read again', () async {
    final root = '${tmp.path}/music';
    final sig = folderSignature(music.path);
    final c = await ScanCache.load(app, root);
    expect(c.lookup(music.path, sig), isNull);
    c.put(music.path, sig, {'${music.path}/01 One.mp3': 'Artist'});
    await c.save(root);

    final again = await ScanCache.load(app, root);
    expect(again.lookup(music.path, sig), {'${music.path}/01 One.mp3': 'Artist'});
    File('${music.path}/01 One.mp3').writeAsBytesSync(List.filled(101, 1));
    expect(again.lookup(music.path, folderSignature(music.path)), isNull);

    // another opened folder has its own cache
    expect((await ScanCache.load(app, '${tmp.path}/other')).lookup(music.path, sig), isNull);
  });

  test('folders gone from the library are dropped; a broken cache file starts over', () async {
    final root = '${tmp.path}/music';
    final c = await ScanCache.load(app, root);
    c.put('/gone', 'x', {'/gone/a.mp3': 'A'});
    c.put(music.path, 'y', {});
    c.keepOnly({music.path});
    await c.save(root);
    final again = await ScanCache.load(app, root);
    expect(again.lookup('/gone', 'x'), isNull);
    expect(again.lookup(music.path, 'y'), isEmpty);
    again.file.writeAsStringSync('{not json');
    expect((await ScanCache.load(app, root)).lookup(music.path, 'y'), isNull);
  });
}
