import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:stagfoo_design/stagfoo_design.dart';

import '../core/bubble_pack.dart';
import 'theme.dart';

/// One artist on the bubble pack (tk-1cab).
class BubbleArtist {
  const BubbleArtist({
    required this.name,
    required this.tracks,
    required this.owned,
    this.photo,
    this.completion,
    this.added = false,
  });

  final String name;

  /// Tracks of theirs in the folder, and how many of those are on an album.
  final int tracks, owned;

  /// Their photo, if one was fetched.
  final File? photo;

  /// (Main releases owned, in all), if the discography is cached.
  final (int, int)? completion;

  /// Added by hand rather than found in the folder.
  final bool added;
}

/// Artists packed as bubbles, sized by how much of each you own (tracks on
/// an album), with an "Add artist" bubble at the end.
class BubblePack extends StatelessWidget {
  const BubblePack({super.key, required this.artists, required this.onTap, this.onAdd});

  final List<BubbleArtist> artists;
  final void Function(BubbleArtist) onTap;
  final VoidCallback? onAdd;

  static const _gap = 6.0;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth;
      final most = artists.fold<int>(0, (m, a) => math.max(m, a.owned));
      // Phone width: max bubble ~ a quarter of the width.
      final maxR = math.min(96.0, w * 0.24);
      final minR = math.min(36.0, w * 0.09);
      final order = [...artists]..sort((a, b) {
          final o = b.owned.compareTo(a.owned);
          return o != 0 ? o : b.tracks.compareTo(a.tracks);
        });
      final radii = [
        for (final a in order) bubbleRadius(a.owned, most, min: minR, max: maxR),
        if (onAdd != null) minR,
      ];
      final packed = packCircles(radii, gap: _gap, halfWidth: w / 2 - 2);
      if (packed.isEmpty) return const SizedBox.shrink();
      final top = packed.map((p) => p.y - p.r).reduce(math.min);
      final bottom = packed.map((p) => p.y + p.r).reduce(math.max);
      return SizedBox(
        width: w,
        height: bottom - top,
        child: Stack(
          children: [
            for (var i = 0; i < packed.length; i++)
              Positioned(
                left: w / 2 + packed[i].x - packed[i].r,
                top: packed[i].y - packed[i].r - top,
                width: packed[i].r * 2,
                height: packed[i].r * 2,
                child: i < order.length
                    ? ArtistBubble(artist: order[i], onTap: () => onTap(order[i]))
                    : _AddBubble(onTap: onAdd!),
              ),
          ],
        ),
      );
    });
  }
}

/// A round artist photo (or monogram) with a completion ring, greyed until
/// any of their tracks is on an album, and the name on a scrim pill.
class ArtistBubble extends StatelessWidget {
  const ArtistBubble({super.key, required this.artist, required this.onTap});

  final BubbleArtist artist;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final d = box.maxWidth;
      final grey = artist.owned == 0;
      final ring = math.max(3.0, d * 0.035);
      final c = artist.completion;
      final frac = c == null || c.$2 == 0 ? null : c.$1 / c.$2;
      Widget face = artist.photo != null
          ? Image.file(artist.photo!, fit: BoxFit.cover, width: d, height: d, gaplessPlayback: true,
              errorBuilder: (_, _, _) => _Monogram(name: artist.name))
          : _Monogram(name: artist.name);
      if (grey) {
        face = ColorFiltered(colorFilter: const ColorFilter.matrix(_greyscale), child: Opacity(opacity: 0.6, child: face));
      }
      final small = d < 84;
      return Semantics(
        button: true,
        label: '${artist.name}, ${artist.owned} of ${artist.tracks} tracks on an album'
            '${c == null ? '' : ', ${c.$1} of ${c.$2} albums'}',
        child: GestureDetector(
          onTap: onTap,
          child: Stack(
            alignment: Alignment.center,
            children: [
              CustomPaint(
                size: Size.square(d),
                painter: _RingPainter(fraction: frac, width: ring, lit: !grey),
              ),
              Padding(
                padding: EdgeInsets.all(ring + 2),
                child: ClipOval(child: SizedBox.expand(child: face)),
              ),
              Positioned(
                left: d * 0.08,
                right: d * 0.08,
                bottom: d * 0.12,
                child: Center(
                  child: Container(
                    padding: EdgeInsets.symmetric(horizontal: small ? 6 : 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.62),
                      borderRadius: BorderRadius.circular(SfRadius.pill),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          artist.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: small ? 10 : 12, fontWeight: FontWeight.w700, height: 1.15),
                        ),
                        if (!small)
                          Text(
                            artist.added && artist.tracks == 0 ? 'added' : '${artist.tracks} tracks',
                            style: const TextStyle(fontSize: 10, color: Palette.textDim, height: 1.15),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    });
  }
}

const List<double> _greyscale = [
  0.2126, 0.7152, 0.0722, 0, 0, //
  0.2126, 0.7152, 0.0722, 0, 0, //
  0.2126, 0.7152, 0.0722, 0, 0, //
  0, 0, 0, 1, 0,
];

/// Initials on the name's own colour (the design system's name hash).
class _Monogram extends StatelessWidget {
  const _Monogram({required this.name});
  final String name;

  @override
  Widget build(BuildContext context) {
    final words = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final initials = words.isEmpty
        ? '?'
        : (words.length == 1 ? words.first.characters.take(2).toString() : '${words[0].characters.first}${words[1].characters.first}')
            .toUpperCase();
    final c = HSLColor.fromAHSL(1, hueOf(name).toDouble(), 0.55, 0.42).toColor();
    return Container(
      color: c,
      alignment: const Alignment(0, -0.25),
      child: FractionallySizedBox(
        widthFactor: 0.5,
        child: FittedBox(
          child: Text(initials, style: const TextStyle(fontWeight: FontWeight.w800, color: Colors.white)),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.fraction, required this.width, required this.lit});
  final double? fraction;
  final double width;
  final bool lit;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final r = rect.deflate(width / 2);
    canvas.drawOval(
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..color = Palette.glassBorder);
    final f = fraction;
    if (f == null || f <= 0) return;
    canvas.drawArc(
        r,
        -math.pi / 2,
        2 * math.pi * f.clamp(0, 1),
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..strokeCap = StrokeCap.round
          ..color = lit ? Palette.primary : Palette.textDim);
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.fraction != fraction || old.lit != lit || old.width != width;
}

class _AddBubble extends StatelessWidget {
  const _AddBubble({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Add an artist',
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Palette.glass,
            border: Border.all(color: Palette.textDim, width: 1.5),
          ),
          child: const Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.add, size: 22),
              Text('Add artist', style: TextStyle(fontSize: 10, color: Palette.textDim)),
            ],
          ),
        ),
      ),
    );
  }
}
