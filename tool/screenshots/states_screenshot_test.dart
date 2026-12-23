// The state screens with the rendered 3D critter (tk-ab66). Run: flutter test tool/screenshots/states_screenshot_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mp3sorter/ui/shelf.dart';
import 'package:mp3sorter/ui/theme.dart';

import 'harness.dart';

void main() {
  for (final mood in ['loading', 'empty', 'offline']) {
    testWidgets(mood, (tester) async {
      phone(tester, logical: const Size(412, 915));
      await tester.runAsync(loadFonts);
      await tester.pumpWidget(MaterialApp(
        theme: buildTheme(),
        debugShowCheckedModeBanner: false,
        home: Backdrop(
          child: Scaffold(
            body: CritterState(mood: mood, title: 'Reading the discography…', message: 'State: $mood'),
          ),
        ),
      ));
      await tester.runAsync(() => precacheImage(AssetImage('assets/critter/$mood.png'),
          tester.binding.rootElement!));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 500)));
      await tester.pump(const Duration(milliseconds: 100));
      final img = await captureImage(tester.binding.rootElement!);
      final bytes = await tester.runAsync(() => img.toByteData(format: ui.ImageByteFormat.png));
      File('/tmp/claude-1000/s/365241829825/scratchpad/state_$mood.png').writeAsBytesSync(bytes!.buffer.asUint8List());
      await finish(tester);
    });
  }
}
