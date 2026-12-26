import 'package:flutter/material.dart';
import 'package:stagfoo_design/stagfoo_design.dart';

import 'critter_clips.dart';

/// The mascot's name: MP3 Sorter's pinned critter (tokens.json "mascots":
/// seed 981744, face ^ ᴗ ^).
const critterName = 'mp3sorter';

/// The critter states MP3 Sorter uses, as stagfoo_design moods. Each plays the
/// design page's MP3 Sorter stateMoves clip (empty: Sitting On Ground, loading:
/// Jumping Jacks, success: Clapping, happy: Dance, error: Death, offline: Look
/// Around, idle: Idle), rendered from the web canvas (critter_clips.dart).
abstract final class CritterMood {
  static const idle = 'idle';
  static const happy = 'happy';
  static const success = 'success';
  static const error = 'error';
  static const empty = 'empty';
  static const loading = 'loading';
  static const offline = 'offline';
}

/// MP3 Sorter's critter in 3D, playing its state's move (as Filefoto tk-44bb; tk-ab66).
///
/// The pictures are the design page's own: stagfoo-design's <sf-critter3d
/// name="mp3sorter" mood="..."> rendered frame by frame into a looping
/// transparent WebP (tool/state_critters.mjs). Like the web element, it takes
/// [size] as the standing critter's height and lays out to that box; the room
/// the move needs hangs over the box's edges. With animations off it shows the
/// state's still. A mood with no render of its own plays the idle one: the
/// critter is always the 3D one (stagfoo-design's mascot rule; never 2D).
class Critter3D extends StatelessWidget {
  const Critter3D({super.key, required this.mood, this.size = 110});

  final String mood;
  final double size;

  @override
  Widget build(BuildContext context) {
    final clip = critterClips[mood] ?? critterClips[CritterMood.idle]!;
    final still = MediaQuery.maybeDisableAnimationsOf(context) == true;
    final k = size / clip.rest.height;
    return Semantics(
      label: 'critter, $mood',
      image: true,
      child: SizedBox(
        width: clip.rest.width * k,
        height: size,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: -clip.rest.left * k,
              top: -clip.rest.top * k,
              width: clip.width * k,
              height: clip.height * k,
              child: Image.asset(
                still ? clip.still : clip.asset,
                key: ValueKey(mood),
                fit: BoxFit.fill,
                gaplessPlayback: true,
                filterQuality: FilterQuality.medium,
                excludeFromSemantics: true,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A state screen with MP3 Sorter's critter: SfStateView's layout (critter,
/// optional speech bubble, heading, one line, actions) with the 3D critter in
/// place of the flat one, shrinking the critter and dropping the bubble when
/// the space is short, like the filmstrip on a phone.
class CritterStateView extends StatelessWidget {
  const CritterStateView({
    super.key,
    required this.mood,
    required this.title,
    this.message,
    this.say,
    this.actions = const [],
    this.size = 110,
  });

  final String mood;
  final String title;
  final String? message;

  /// Speech bubble over the critter, as on the design page's cards.
  final String? say;
  final List<Widget> actions;
  final double size;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final h = constraints.maxHeight;
        final short = h.isFinite && h < 360;
        final critter = h.isFinite ? (h * 0.4).clamp(48.0, size) : size;
        final bubble = short ? null : say;
        final msg = message == null || message!.isEmpty ? null : message;
        final m = SfMood.of(context);
        return SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: constraints.maxWidth,
              minHeight: h.isFinite ? h : 0,
            ),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: SfSpace.md,
                  vertical: SfSpace.xl,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (bubble != null) ...[
                      _Bubble(bubble),
                      const SizedBox(height: 4),
                    ],
                    Critter3D(mood: mood, size: critter),
                    const SizedBox(height: SfSpace.md),
                    Text(
                      title,
                      textAlign: TextAlign.center,
                      style: SfTheme.style(
                        SfTypeScale.heading,
                        color: m.ink,
                        family: m.font,
                      ),
                    ),
                    if (msg != null) ...[
                      const SizedBox(height: SfSpace.xs),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 320),
                        child: Text(
                          msg,
                          textAlign: TextAlign.center,
                          style: SfTheme.style(
                            SfTypeScale.small,
                            color: m.inkSoft,
                          ),
                        ),
                      ),
                    ],
                    if (actions.isNotEmpty) ...[
                      const SizedBox(height: SfSpace.md),
                      Wrap(
                        spacing: SfSpace.sm,
                        runSpacing: SfSpace.sm,
                        alignment: WrapAlignment.center,
                        children: actions,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The speech bubble, as SfCritter draws it (white pill, near-black bold
/// small text).
class _Bubble extends StatelessWidget {
  const _Bubble(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final m = SfMood.of(context);
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: Colors.white,
        shape: const StadiumBorder(),
        shadows: [
          BoxShadow(
            color: m.shadow,
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Text(
          text,
          style: SfTheme.style(
            SfTypeScale.small,
            color: const Color(0xFF0D0D11),
          ).copyWith(fontWeight: FontWeight.w700),
        ),
      ),
    );
  }
}
