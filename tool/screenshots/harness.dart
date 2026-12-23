// README screenshot harness. Renders real screens headlessly with real fonts
// and writes PNGs to docs/screenshots/. Run it with:
//
//   flutter test tool/screenshots/
//
// It lives in tool/ so a normal `flutter test` (and CI) never runs it.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Phone portrait: 412×915 logical points (a Pixel-sized phone) at 3x.
void phone(WidgetTester tester, {Size logical = const Size(412, 915)}) {
  tester.view.physicalSize = logical * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  WidgetsApp.debugAllowBannerOverride = false; // no DEBUG ribbon
  // Touch, as on a phone: no keyboard focus rings.
  FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTouch;
  // flutter_test swaps shadows for flat outlines by default; draw real ones.
  // Every test must end with finish(), which puts it back.
  debugDisableShadows = false;
}

bool _fontsLoaded = false;

/// Loads Roboto and Material Icons from the Flutter SDK, every font the app
/// declares in pubspec.yaml.
Future<void> loadFonts() async {
  if (_fontsLoaded) return;
  _fontsLoaded = true;
  final sdk =
      Platform.environment['FLUTTER_ROOT'] ??
      File(Platform.resolvedExecutable)
          .parent
          .parent
          .parent
          .parent
          .parent
          .parent
          .path;
  final material = '$sdk/bin/cache/artifacts/material_fonts';

  Future<void> files(String family, Iterable<String> paths) async {
    final loader = FontLoader(family);
    var any = false;
    for (final p in paths) {
      final f = File(p);
      if (!f.existsSync()) continue;
      any = true;
      final bytes = f.readAsBytesSync();
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    if (any) await loader.load();
  }

  // SHOT_FONTS=dir holds dir/Family/*.ttf to use instead of a family's
  // own files, e.g. copies with Japanese glyphs merged in (flutter_tester has
  // no font fallback, so otherwise Japanese renders as boxes).
  final overrides = <String>{};
  final dir = Platform.environment['SHOT_FONTS'];
  if (dir != null && Directory(dir).existsSync()) {
    for (final fam in Directory(dir).listSync().whereType<Directory>()) {
      final name = fam.uri.pathSegments.where((s) => s.isNotEmpty).last;
      await files(name, [
        for (final f in fam.listSync().whereType<File>()) f.path,
      ]);
      overrides.add(name);
    }
  }

  final roboto = [
    for (final w in ['Thin', 'Light', 'Regular', 'Medium', 'Bold', 'Black'])
      '$material/Roboto-$w.ttf',
  ];
  if (!overrides.contains('Roboto')) await files('Roboto', roboto);

  // Android's `monospace` is Droid Sans Mono; use a local mono if there is one.
  for (final mono in [
    '/usr/share/fonts/google-droid-sans-mono-fonts/DroidSansMono.ttf',
    '/usr/share/fonts/dejavu-sans-mono-fonts/DejaVuSansMono.ttf',
    '/usr/share/fonts/liberation-mono-fonts/LiberationMono-Regular.ttf',
    '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf',
  ]) {
    if (File(mono).existsSync()) {
      await files('monospace', [mono]);
      break;
    }
  }

  // Fonts declared by the app (and its packages, e.g. cupertino_icons).
  final manifest = json.decode(
    await rootBundle.loadString('FontManifest.json'),
  ) as List<dynamic>;
  for (final entry in manifest.cast<Map<String, dynamic>>()) {
    if (overrides.contains(entry['family'])) continue;
    final loader = FontLoader(entry['family'] as String);
    for (final font in (entry['fonts'] as List).cast<Map<String, dynamic>>()) {
      loader.addFont(rootBundle.load(Uri.decodeFull(font['asset'] as String)));
    }
    await loader.load();
  }
}

/// Writes the whole screen to `docs/screenshots/<name>.png`.
Future<void> shoot(WidgetTester tester, String name) async {
  await tester.pump();
  final element = tester.binding.rootElement!;
  final image = await captureImage(element);
  final bytes = await tester.runAsync(
    () => image.toByteData(format: ui.ImageByteFormat.png),
  );
  final out = File('docs/screenshots/$name.png')..createSync(recursive: true);
  out.writeAsBytesSync(bytes!.buffer.asUint8List());
  image.dispose();
}

/// Answers path_provider (and anything else on that channel) with a temp dir,
/// so storage code can run without a device.
Directory fakePaths() {
  final dir = Directory.systemTemp.createTempSync('shots');
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(channel, (_) async => dir.path);
  return dir;
}

/// Lets pending timers and animations run out so the test ends cleanly.
Future<void> finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(minutes: 5));
  debugDisableShadows = true;
}

/// Decodes every on-screen Image (file and asset images need real async time
/// in a widget test), then settles.
Future<void> loadImages(WidgetTester tester) async {
  // Loads started inside the fake-async test zone never finish, so drop them
  // and load again in real async time.
  imageCache
    ..clear()
    ..clearLiveImages();
  await tester.runAsync(() async {
    for (final e in find.byType(Image).evaluate().toList()) {
      await precacheImage(
        (e.widget as Image).image,
        e,
      ).timeout(const Duration(seconds: 10), onTimeout: () {});
      await tester.pump();
    }
  });
  // Images re-resolve on reassemble (as on hot reload) and find them cached.
  tester.binding.buildOwner!.reassemble(tester.binding.rootElement!);
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Answers every call on these channels with null (e.g. an EventChannel's
/// listen/cancel), for native bits a screenshot doesn't need.
void quietChannels(List<String> names) {
  for (final name in names) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(MethodChannel(name), (_) async => null);
  }
}
