// The bubble-pack library and the radial discography (tk-1cab) on a sample of
// real albums, matched from a cached MusicBrainz answer, with photos and covers
// pre-fetched into ART. Then a folder assigned to a missing album. Read-only:
// nothing here confirms or writes a tag (the sample may be hard links).
// Run: CACHE=.../mbcache.json ART=.../artcache LIB=build/shotlib EXTRA=build/shotextra \
//   flutter test tool/screenshots/radial_screenshot_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mp3sorter/core/artist_art.dart';
import 'package:mp3sorter/core/store.dart';
import 'package:mp3sorter/ui/library_screen.dart';
import 'package:mp3sorter/ui/tagger.dart';
import 'package:mp3sorter/ui/theme.dart';

import 'harness.dart';

const out = '/tmp/claude-1000/s/365241829825/scratchpad/radial_shots';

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

/// Lets Image.file decode: file images load outside the fake clock.
Future<void> images(WidgetTester tester) async {
  for (final e in find.byType(Image).evaluate()) {
    final w = e.widget as Image;
    await tester.runAsync(() => precacheImage(w.image, e).timeout(const Duration(seconds: 2), onTimeout: () {}));
  }
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  final env = Platform.environment;
  final cache = env['CACHE'], art = env['ART'], lib = env['LIB'], extra = env['EXTRA'];
  if (cache == null || art == null || lib == null || extra == null) return;

  testWidgets('bubbles and radial', (tester) async {
    phone(tester, logical: const Size(412, 915));
    await tester.runAsync(loadFonts);
    final dir = fakePaths();
    quietChannels(['com.ryanheise.just_audio.methods', 'com.ryanheise.audio_session']);
    await tester.runAsync(() async {
      File(cache).copySync('${dir.path}/discography_cache.json');
      Directory('${dir.path}/artists').createSync(recursive: true);
      for (final f in Directory('$art/artists').listSync().whereType<File>()) {
        final name = f.uri.pathSegments.last.replaceAll('.img', '');
        f.copySync('${dir.path}/artists/${artistArtKey(name)}.img');
      }
      Directory('${dir.path}/covers').createSync(recursive: true);
      for (final f in Directory('$art/covers').listSync().whereType<File>()) {
        f.copySync('${dir.path}/covers/${f.uri.pathSegments.last}');
      }
    });
    final settings = Settings(File('${dir.path}/settings.json'))
      ..includeSubfolders = true
      ..onlineLookups = true;
    late Tagger t;
    final root = Directory(lib).absolute.path;
    await tester.runAsync(() async {
      t = await Tagger.open(appDir: dir, settings: settings, journal: Journal(dir), root: root);
    });
    await tester.pumpWidget(MaterialApp(theme: buildTheme(), debugShowCheckedModeBanner: false, home: LibraryScreen(tagger: t)));
    print('step 1 ${DateTime.now()}');
    await settle(tester, () => t.artists != null && t.prepProgress == null && t.leftovers.length < t.queue.length);
    print('step 2 ${DateTime.now()}');
    await settle(tester, () => t.prepProgress == null && t.artProgress == null, max: 80);
    await tester.runAsync(t.refreshCompletion);
    await tester.pump();
    print('step 3 ${DateTime.now()}');
    await images(tester);
    print('step 4 ${DateTime.now()}');
    await snap(tester, '1_bubbles');
    for (final a in t.artists!) {
      print('${a.name}: ${a.paths.length} tracks, ${t.ownedTracks(a)} owned, ring ${t.completionOf(a)}');
    }
    print('step 5 ${DateTime.now()}');
    await tester.drag(find.byType(ListView).first, const Offset(0, -500));
    await tester.pump(const Duration(milliseconds: 300));
    print('step 6 ${DateTime.now()}');
    await images(tester);
    print('step 7 ${DateTime.now()}');
    await snap(tester, '1b_bubbles_scrolled');
    print('step 8 ${DateTime.now()}');
    await tester.drag(find.byType(ListView).first, const Offset(0, 500));
    await tester.pump(const Duration(milliseconds: 300));

    // From here on, cache only: the test clock can't wait on the network.
    settings.onlineLookups = false;
    // Shinedown's radial discography.
    print('step 9 ${DateTime.now()}');
    await tester.tap(find.bySemanticsLabel(RegExp('^Shinedown,')).last);
    print('step 10 ${DateTime.now()}');
    await settle(tester, () => find.text('Radial').evaluate().isNotEmpty, max: 60);
    print('step 11 ${DateTime.now()}');
    await settle(tester, () => false, max: 4);
    print('step 12 ${DateTime.now()}');
    await images(tester);
    print('step 13 ${DateTime.now()}');
    await snap(tester, '2_radial');

    // Tap an owned album: the detail panel.
    print('step 14 ${DateTime.now()}');
    await tester.tap(find.bySemanticsLabel(RegExp('^Us and Them,')));
    await tester.pump(const Duration(milliseconds: 300));
    print('step 15 ${DateTime.now()}');
    await images(tester);
    print('step 16 ${DateTime.now()}');
    await snap(tester, '3_detail_owned');

    // The missing one, then its folder assigned (as the picker would).
    print('step 17 ${DateTime.now()}');
    await tester.tap(find.bySemanticsLabel(RegExp('^The Sound of Madness,')));
    await tester.pump(const Duration(milliseconds: 300));
    print('step 18 ${DateTime.now()}');
    await images(tester);
    print('step 19 ${DateTime.now()}');
    await snap(tester, '4_detail_missing');
    final tree = (await tester.runAsync(() => t.treeFor('Shinedown')))!;
    final node = tree.nodes.firstWhere((n) => n.group.title == 'The Sound of Madness');
    final problem = await tester.runAsync(
        () => t.assignFolder(Directory('$extra/the_sound_of_madness').absolute.path, node, tree.artist));
    print('assign: ${problem ?? 'ok'}; tracks ${t.tracksOf(node)}');
    expect(problem, isNull);

    // Back and in again so the tree reloads with the folder on it.
    print('step 20 ${DateTime.now()}');
    await tester.pageBack();
    await tester.pump(const Duration(milliseconds: 400));
    print('step 21 ${DateTime.now()}');
    await tester.tap(find.bySemanticsLabel(RegExp('^Shinedown,')).last);
    print('step 22 ${DateTime.now()}');
    await settle(tester, () => find.text('Radial').evaluate().isNotEmpty, max: 60);
    print('step 23 ${DateTime.now()}');
    await settle(tester, () => false, max: 4);
    print('step 24 ${DateTime.now()}');
    await tester.tap(find.bySemanticsLabel(RegExp('^The Sound of Madness,')).last);
    await tester.pump(const Duration(milliseconds: 300));
    print('step 25 ${DateTime.now()}');
    await images(tester);
    print('step 26 ${DateTime.now()}');
    await snap(tester, '5_assigned');

    print('step 27 ${DateTime.now()}');
    await tester.tap(find.text('Timeline').last);
    await tester.pump(const Duration(milliseconds: 300));
    print('step 28 ${DateTime.now()}');
    await images(tester);
    print('step 29 ${DateTime.now()}');
    await snap(tester, '6_timeline');
    print('step 30 ${DateTime.now()}');
    await tester.tap(find.text('Folders').last);
    await tester.pump(const Duration(milliseconds: 300));
    print('step 31 ${DateTime.now()}');
    await snap(tester, '7_folders');

    // Linkin Park, a big discography on two rings.
    print('step 32 ${DateTime.now()}');
    await tester.pageBack();
    await settle(tester, () => find.text('Radial').evaluate().isEmpty, max: 20);
    await tester.pump(const Duration(milliseconds: 600));
    print('step 33 ${DateTime.now()}');
    await tester.tap(find.bySemanticsLabel(RegExp('^Linkin Park,')).last);
    print('step 34 ${DateTime.now()}');
    await settle(tester, () => find.text('Radial').evaluate().isNotEmpty, max: 60);
    print('step 35 ${DateTime.now()}');
    await settle(tester, () => false, max: 4);
    print('step 36 ${DateTime.now()}');
    await images(tester);
    print('step 37 ${DateTime.now()}');
    await snap(tester, '8_radial_lp');
    await finish(tester);
  });
}
