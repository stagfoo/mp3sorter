import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:mp3sorter/core/bubble_pack.dart';

void main() {
  bool overlaps(List<Packed> ps, double gap) {
    for (var i = 0; i < ps.length; i++) {
      for (var j = i + 1; j < ps.length; j++) {
        final d = math.sqrt(math.pow(ps[i].x - ps[j].x, 2) + math.pow(ps[i].y - ps[j].y, 2));
        if (d < ps[i].r + ps[j].r + gap - 0.01) return true;
      }
    }
    return false;
  }

  test('no two circles overlap, biggest at the centre', () {
    final radii = [for (var i = 0; i < 60; i++) 90.0 - i];
    final ps = packCircles(radii, gap: 4);
    expect(ps.length, 60);
    expect(overlaps(ps, 4), isFalse);
    expect(ps.first.x, 0);
    expect(ps.first.y, 0);
  });

  test('a column width is kept and the pack is tight', () {
    final radii = [for (var i = 0; i < 120; i++) 34.0 + (i * 37 % 58)]..sort((a, b) => b.compareTo(a));
    final ps = packCircles(radii, gap: 4, halfWidth: 190);
    expect(overlaps(ps, 4), isFalse);
    for (final p in ps) {
      expect(p.x.abs() + p.r, lessThanOrEqualTo(190.01));
    }
    final area = radii.fold<double>(0, (a, r) => a + math.pi * r * r);
    final top = ps.map((p) => p.y - p.r).reduce(math.min);
    final bottom = ps.map((p) => p.y + p.r).reduce(math.max);
    // Circles cover at least half the column they use.
    expect(area / (380 * (bottom - top)), greaterThan(0.5));
  });

  test('bubble radius grows with the square root of tracks', () {
    expect(bubbleRadius(0, 100), 34);
    expect(bubbleRadius(100, 100), 92);
    expect(bubbleRadius(25, 100), closeTo(34 + 58 * 0.5, 1e-9));
  });
}
