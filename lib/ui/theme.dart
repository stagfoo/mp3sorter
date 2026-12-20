import 'package:flutter/material.dart';
import 'package:stagfoo_design/stagfoo_design.dart';

/// The Stagfoo night mood (stagfoo-design tokens, main 0f998a7), under the
/// role names the screens already use.
///
/// Fixed to night rather than following the system: this is a player that
/// sits behind album covers, where a dark page lets the art carry the
/// colour. Neon colours are content here — the three swipe directions — and
/// lime stays the one accent action per screen (FilledButton, via SfTheme).
class Palette {
  static const _m = SfMoodTokens.night;
  static const bgTop = Color(0xFF16161F); // night bgAlt
  static const bgBottom = Color(0xFF0D0D11); // night bg
  static const glass = Color(0xD9121218); // night glass
  static const glassBorder = Color(0x1FFFFFFF); // night rim
  /// Interactive but not the main action: selected chips, sliders, links.
  static const accent = SfNeon.purple;
  static const accentDeep = Color(0xFF5B34C9);
  static const text = Color(0xFFFFFFFF); // night ink
  static const textDim = Color(0xFFA0A0B5); // night inkSoft
  static const save = SfNeon.green;
  static const skip = SfNeon.pink;
  static const batch = SfNeon.yellow;
  static const primary = Color(0xFFC6FF00); // night accent (lime)
  static SfMoodTokens get mood => _m;
}

ThemeData buildTheme() {
  final base = SfTheme.night();
  return base.copyWith(
    scaffoldBackgroundColor: Colors.transparent,
    appBarTheme: base.appBarTheme.copyWith(
      backgroundColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: true,
      foregroundColor: Palette.text,
    ),
    chipTheme: base.chipTheme.copyWith(
      selectedColor: Palette.accent.withValues(alpha: 0.45),
      labelStyle: base.textTheme.bodyMedium?.copyWith(fontSize: 13),
    ),
    inputDecorationTheme: const InputDecorationTheme(
      isDense: true,
      filled: true,
      fillColor: Color(0xFF1E1E2A), // night surface
      labelStyle: TextStyle(color: Palette.textDim),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(16)),
        borderSide: BorderSide(color: Color(0xFF2E2E42), width: 1.5),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(16)),
        borderSide: BorderSide(color: Color(0xFF2E2E42), width: 1.5),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(16)),
        borderSide: BorderSide(color: Palette.accent, width: 1.5),
      ),
    ),
    sliderTheme: base.sliderTheme.copyWith(
      activeTrackColor: Palette.accent,
      inactiveTrackColor: Palette.glassBorder,
      thumbColor: Palette.text,
      trackHeight: 3,
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
    ),
  );
}

/// The page every screen sits on: the night grid with its soft bloom.
class Backdrop extends StatelessWidget {
  const Backdrop({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => SfBackground(child: child);
}

/// A frosted panel.
class Glass extends StatelessWidget {
  const Glass({
    super.key,
    required this.child,
    this.radius = SfRadius.lg,
    this.padding = const EdgeInsets.all(14),
    this.glow,
  });

  final Widget child;
  final double radius;
  final EdgeInsets padding;

  /// A coloured halo, used while a swipe is being decided.
  final Color? glow;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: Palette.glass,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: glow ?? Palette.glassBorder,
          width: SfBorder.rim,
        ),
        boxShadow: [
          if (glow != null)
            BoxShadow(color: glow!.withValues(alpha: 0.45), blurRadius: 24),
          const BoxShadow(
            color: Color(0x55000000),
            blurRadius: 30,
            offset: Offset(0, 12),
          ),
        ],
      ),
      // Its own transparent Material, so list tiles and ink inside paint
      // on the glass instead of under it.
      child: Material(type: MaterialType.transparency, child: child),
    );
  }
}
