// The library screen (tk-521f) on copies of real albums, matched from a cached
// MusicBrainz answer, then a bulk confirm from the tree. Writes only to the copies.
// Run: CACHE=.../mbcache.json COLLECTION=/run/media/al/2TB_EXT/music \
//   flutter test tool/screenshots/library_screenshot_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mp3sorter/core/store.dart';
import 'package:mp3sorter/core/tag_io.dart';
import 'package:mp3sorter/ui/library_screen.dart';
import 'package:mp3sorter/ui/tagger.dart';
import 'package:mp3sorter/ui/theme.dart';
import 'package:mp3sorter/ui/tree_screen.dart';

import 'harness.dart';

const out = '/tmp/claude-1000/s/365241829825/scratchpad/lib_shots';

Future<void> snap(WidgetTester tester, String name) async {
  await tester.pump(const Duration(milliseconds: 300));
  final img = await captureImage(tester.binding.rootElement!);
  final bytes = await tester.runAsync(() => img.toByteData(format: ui.ImageByteFormat.png));
  File('$out/$name.png')
    ..createSync(recursive: true)
    ..writeAsBytesSync(bytes!.buffer.asUint8List());
}

Future<void> settle(WidgetTester tester, bool Function() done, {int max = 120}) async {
  for (var i = 0; i < max && !done(); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  final cache = Platform.environment['CACHE'];
  final collection = Platform.environment['COLLECTION'];
  if (cache == null || collection == null) return;

  testWidgets('library', (tester) async {
    phone(tester, logical: const Size(412, 915));
    await tester.runAsync(loadFonts);
    final dir = fakePaths();
    quietChannels(['com.ryanheise.just_audio.methods', 'com.ryanheise.audio_session']);
    final music = Directory('$out/Music');
    if (music.existsSync()) music.deleteSync(recursive: true);
    await tester.runAsync(() async {
      for (final a in ['us_and_them', 'attention_attention']) {
        final d = Directory('${music.path}/Shinedown/$a')..createSync(recursive: true);
        for (final f in Directory('$collection/shinedown/$a').listSync().whereType<File>()) {
          f.copySync('${d.path}/${f.uri.pathSegments.last}');
        }
      }
      File('$cache').copySync('${dir.path}/discography_cache.json');
    });
    final settings = Settings(File('${dir.path}/settings.json'))
      ..includeSubfolders = true
      ..onlineLookups = true;
    late Tagger t;
    await tester.runAsync(() async {
      t = await Tagger.open(appDir: dir, settings: settings, journal: Journal(dir), root: music.path);
    });
    await tester.pumpWidget(MaterialApp(theme: buildTheme(), debugShowCheckedModeBanner: false, home: LibraryScreen(tagger: t)));
    await settle(tester, () => t.artists != null && t.prepProgress == null && t.leftovers.length < t.queue.length);
    await settle(tester, () => t.prepProgress == null, max: 40);
    await snap(tester, '1_library');
    print('artists: ${[for (final a in t.artists!) '${a.name} ${a.paths.length}']}; '
        'leftovers ${t.leftovers.length} of ${t.queue.length}');

    await tester.tap(find.text('Shinedown'));
    await settle(tester, () => find.textContaining('Confirm').evaluate().isNotEmpty, max: 60);
    await snap(tester, '2_tree');

    final tree = (await tester.runAsync(() => t.treeFor('Shinedown')))!;
    final node = tree.nodes.firstWhere((n) => n.group.title == 'Us and Them');
    final a = t.albumsForGroup(node.group.id).single;
    final plan = (await tester.runAsync(() => t.planAlbum(a)))!;
    print('plan: ${plan.length} tracks, ${plan.where((c) => !c.isNoop).length} changing');
    final (w, f) = (await tester.runAsync(() => t.confirmAlbum(plan)))!;
    print('confirmed: $w written, $f failed; waiting in album now ${a.paths.where(t.session.isPending).length}');
    final one = plan.firstWhere((c) => !c.isNoop, orElse: () => plan.first);
    final back = (await tester.runAsync(() async => readTrackInfo(one.path, withCover: false)))!;
    print('read back ${one.path.split('/').last}: album=${back.tags.album} albumArtist=${back.tags.albumArtist} '
        'year=${back.tags.year} track=${back.tags.trackNumber} (planned ${one.after.album}, ${one.after.year}, ${one.after.trackNumber})');
    expect(f, 0);
    expect(back.tags.album, one.after.album);
    await tester.pump(const Duration(milliseconds: 300));
    await snap(tester, '3_after_confirm');
    await finish(tester);
  });
}
