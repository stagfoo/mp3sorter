/// Packs circles tightly around the origin, biggest first: the library's
/// artist bubbles. Pure geometry, so it is tested without Flutter.
library;

import 'dart:math' as math;

/// A placed circle.
class Packed {
  const Packed(this.x, this.y, this.r);
  final double x, y, r;
}

/// Places circles of [radii] (in the order given; pass them biggest first
/// for the tightest pack) so that none overlap, leaving [gap] between
/// neighbours, each as close to the origin as it fits. Returns them in the
/// same order.
///
/// With [halfWidth], no circle reaches further than that from the vertical
/// axis: the pack fills a phone-wide column and grows downward instead of
/// shrinking every bubble to fit a round blob on screen.
///
/// Each new circle is tried at every spot where it would touch two placed
/// circles (and, failing those, around each one); the free spot nearest the
/// centre wins. Quadratic in candidates, which is fine for the few hundred
/// artists a music folder has.
List<Packed> packCircles(List<double> radii, {double gap = 4, double? halfWidth}) {
  final out = <Packed>[];
  bool free(double x, double y, double r) {
    for (final p in out) {
      final dx = p.x - x, dy = p.y - y;
      final min = p.r + r + gap - 1e-6;
      if (dx * dx + dy * dy < min * min) return false;
    }
    return true;
  }

  for (final r in radii) {
    if (out.isEmpty) {
      out.add(Packed(0, 0, r));
      continue;
    }
    if (out.length == 1 && (halfWidth == null || out[0].r + 2 * r + gap <= halfWidth)) {
      out.add(Packed(out[0].r + r + gap, 0, r));
      continue;
    }
    double? bx, by;
    var best = double.infinity;
    void consider(double x, double y) {
      if (halfWidth != null && x.abs() + r > halfWidth + 1e-6) return;
      // Sideways is cheaper than down, so rows fill before the column grows.
      final d = (halfWidth == null ? 1 : 0.35) * x * x + y * y;
      if (d < best && free(x, y, r)) {
        best = d;
        bx = x;
        by = y;
      }
    }

    for (var i = 0; i < out.length; i++) {
      final a = out[i];
      final ra = a.r + r + gap;
      for (var j = i + 1; j < out.length; j++) {
        final b = out[j];
        final rb = b.r + r + gap;
        final dx = b.x - a.x, dy = b.y - a.y;
        final d = math.sqrt(dx * dx + dy * dy);
        if (d == 0 || d > ra + rb || d < (ra - rb).abs()) continue;
        // The two points at distance ra from a and rb from b.
        final l = (ra * ra - rb * rb + d * d) / (2 * d);
        final h = math.sqrt(math.max(0, ra * ra - l * l));
        final mx = a.x + l * dx / d, my = a.y + l * dy / d;
        consider(mx + h * dy / d, my - h * dx / d);
        consider(mx - h * dy / d, my + h * dx / d);
      }
    }
    if (bx == null) {
      for (final a in out) {
        for (var k = 0; k < 24; k++) {
          final t = k * math.pi / 12;
          consider(a.x + (a.r + r + gap) * math.cos(t), a.y + (a.r + r + gap) * math.sin(t));
        }
      }
    }
    if (bx == null) {
      // Nowhere touching fits (a narrow column): start a row underneath.
      final bottom = out.map((p) => p.y + p.r).reduce(math.max);
      bx = 0;
      by = bottom + gap + r;
    }
    out.add(Packed(bx!, by!, r));
  }
  return out;
}

/// Bubble radius for an artist with [owned] mapped tracks, when the biggest
/// artist has [most]: area grows with tracks (radius with the square root),
/// between [min] and [max].
double bubbleRadius(int owned, int most, {double min = 34, double max = 92}) {
  if (most <= 0) return min;
  final f = math.sqrt(owned.clamp(0, most) / most);
  return min + (max - min) * f;
}
