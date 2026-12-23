// The discography tree screen, rendered from a real cached MusicBrainz answer
// (the feasibility check's cache). Run: CACHE=... flutter test tool/screenshots/tree_screenshot_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mp3sorter/core/assign.dart';
import 'package:mp3sorter/core/discography.dart';
import 'package:mp3sorter/core/discography_tree.dart';
import 'package:mp3sorter/core/net.dart';
import 'package:mp3sorter/ui/theme.dart';
import 'package:mp3sorter/ui/tree_screen.dart';

import 'harness.dart';

void main() {
  final cache = Platform.environment['CACHE'];
  if (cache == null) return;
  testWidgets('tree', (tester) async {
    phone(tester, logical: const Size(412, 915));
    await tester.runAsync(loadFonts);
    final tree = await tester.runAsync(() async {
      final d = Discography(fetch: (_) async => throw 'offline', cache: LookupCache(File(cache)), pacer: Pacer())
        ..cacheOnly = true;
      final a = (await d.artist('Shinedown'))!;
      final t = DiscographyTree(a, await d.groups(a.id));
      for (final (title, folder, conf) in [
        ('Leave a Whisper', 'shinedown/leave_a_whisper', 0.65),
        ('Us and Them', 'shinedown/us_and_them', 0.99),
        ('The Sound of Madness', 'shinedown/the_sound_of_madness', 0.62),
        ('ATTENTION ATTENTION', 'shinedown/attention_attention', 0.99),
        ('Planet Zero', 'shinedown/2022_planet-zero_293263', 0.99),
      ]) {
        final g = t.nodes.firstWhere((n) => n.group.title == title).group;
        t.place(folder, AlbumMatch(
            group: g, release: MbRelease('x', title), assignment: const Assignment({}, [], 0), confidence: conf));
      }
      return t;
    });
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      debugShowCheckedModeBanner: false,
      home: TreeScreen(artist: 'Shinedown', load: () async => tree, online: () => true, goOnline: () async {}),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 300));
    final img = await captureImage(tester.binding.rootElement!);
    final bytes = await tester.runAsync(() => img.toByteData(format: ui.ImageByteFormat.png));
    File('/tmp/claude-1000/s/365241829825/scratchpad/tree.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    await finish(tester);
  });
}
