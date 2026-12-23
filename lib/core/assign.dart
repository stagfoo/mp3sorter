/// Constraint tracklist assignment: which file is which track of a release.
///
/// Each file can be at most one track and each track at most one file, so
/// matching them one at a time ("best title for each file") can give two
/// files the same track. This solves it as a minimum-cost assignment
/// (Hungarian algorithm, O(n³), fine for albums) over a cost built from the
/// length difference, title similarity and track number; a file whose best
/// track is still poor stays unassigned rather than being forced.
library;

import 'dart:math' as math;

import 'fuzzy.dart';

/// One track of a release, as MusicBrainz or Discogs lists it.
class ReleaseTrack {
  const ReleaseTrack({
    required this.position,
    required this.title,
    this.seconds,
    this.disc = 1,
    this.artist,
    this.recordingId,
  });

  /// 1-based position on its disc.
  final int position;
  final int disc;
  final String title;
  final int? seconds;
  final String? artist;
  final String? recordingId;
}

/// What is known about one file for matching.
class FileFacts {
  const FileFacts({required this.path, this.title, this.seconds, this.trackNumber});
  final String path;

  /// Best guess at its title (tag, else filename).
  final String? title;
  final int? seconds;
  final int? trackNumber;
}

/// How well one file fits one track, 0–1, and the parts of that.
class PairScore {
  const PairScore(this.score, {this.titleSim, this.secondsOff, this.numberMatch});
  final double score;
  final double? titleSim;
  final int? secondsOff;
  final bool? numberMatch;
}

/// Scores a file against a track. Each signal that both sides have votes;
/// missing signals neither help nor hurt, but a pair with no signal at all
/// scores 0.
PairScore scorePair(FileFacts f, ReleaseTrack t) {
  var total = 0.0;
  var weight = 0.0;
  double? sim;
  int? off;
  bool? num;
  if (f.title != null && f.title!.isNotEmpty) {
    sim = nameSimilarity(f.title!, t.title, dropFeaturing: true);
    total += 3 * sim;
    weight += 3;
  }
  if (f.seconds != null && t.seconds != null) {
    off = (f.seconds! - t.seconds!).abs();
    // Within 2 s is the same master; 10 s off is probably a different edit.
    final s = off <= 2 ? 1.0 : (off >= 15 ? 0.0 : 1 - (off - 2) / 13);
    total += 2 * s;
    weight += 2;
  }
  if (f.trackNumber != null) {
    num = f.trackNumber == t.position;
    total += num ? 1 : 0;
    weight += 1;
  }
  return PairScore(weight == 0 ? 0 : total / weight,
      titleSim: sim, secondsOff: off, numberMatch: num);
}

/// The result of matching a folder against one release.
class Assignment {
  const Assignment(this.pairs, this.unmatchedFiles, this.trackCount);

  /// File path → (track, its score).
  final Map<String, (ReleaseTrack, PairScore)> pairs;
  final List<String> unmatchedFiles;
  final int trackCount;

  /// For choosing between releases: [confidence] with a firm penalty when
  /// the release has many more tracks than the folder, so a standard
  /// edition beats the deluxe one for a standard rip.
  double get rank => _score(1 / (1 + 0.04 * _extra));

  /// 0–1: how sure the folder is this release. Mean pair score, scaled by
  /// how much of the folder it covers, with only a mild penalty for tracks
  /// the folder doesn't have, floored at 0.6: six favourites ripped from an
  /// 84-track box set that all fit their tracks are that box set, and the
  /// firm penalty scored them 16%.
  double get confidence => _score(math.max(0.6, 1 / (1 + 0.01 * _extra)));

  int get _extra => math.max(0, trackCount - pairs.length - unmatchedFiles.length);

  double _score(double sizeFactor) {
    final files = pairs.length + unmatchedFiles.length;
    if (files == 0 || pairs.isEmpty) return 0;
    final mean =
        pairs.values.fold(0.0, (s, p) => s + p.$2.score) / pairs.length;
    final coverage = pairs.length / files;
    return mean * coverage * sizeFactor;
  }
}

/// Solves the rectangular assignment problem for [cost] (rows × cols),
/// minimising total cost. Returns, for each row, its column or -1.
List<int> hungarian(List<List<double>> cost) {
  final n = cost.length;
  if (n == 0) return const [];
  final m = cost.first.length;
  final size = math.max(n, m);
  // Pad to square with a cost no real pair beats.
  const pad = 1e6;
  double at(int i, int j) => (i < n && j < m) ? cost[i][j] : pad;

  final u = List<double>.filled(size + 1, 0);
  final v = List<double>.filled(size + 1, 0);
  final p = List<int>.filled(size + 1, 0);
  final way = List<int>.filled(size + 1, 0);
  for (var i = 1; i <= size; i++) {
    p[0] = i;
    var j0 = 0;
    final minv = List<double>.filled(size + 1, double.infinity);
    final used = List<bool>.filled(size + 1, false);
    do {
      used[j0] = true;
      final i0 = p[j0];
      var delta = double.infinity;
      var j1 = 0;
      for (var j = 1; j <= size; j++) {
        if (used[j]) continue;
        final cur = at(i0 - 1, j - 1) - u[i0] - v[j];
        if (cur < minv[j]) {
          minv[j] = cur;
          way[j] = j0;
        }
        if (minv[j] < delta) {
          delta = minv[j];
          j1 = j;
        }
      }
      for (var j = 0; j <= size; j++) {
        if (used[j]) {
          u[p[j]] += delta;
          v[j] -= delta;
        } else {
          minv[j] -= delta;
        }
      }
      j0 = j1;
    } while (p[j0] != 0);
    do {
      final j1 = way[j0];
      p[j0] = p[j1];
      j0 = j1;
    } while (j0 != 0);
  }
  final out = List<int>.filled(n, -1);
  for (var j = 1; j <= size; j++) {
    final i = p[j] - 1;
    if (i >= 0 && i < n && j - 1 < m) out[i] = j - 1;
  }
  return out;
}

/// Pairs below this are left unassigned instead of forced.
const double kMinPairScore = 0.45;

/// Assigns [files] to [tracks].
Assignment assignTracks(List<FileFacts> files, List<ReleaseTrack> tracks,
    {double minimum = kMinPairScore}) {
  if (files.isEmpty || tracks.isEmpty) {
    return Assignment(const {}, [for (final f in files) f.path], tracks.length);
  }
  final scores = [
    for (final f in files) [for (final t in tracks) scorePair(f, t)]
  ];
  final cost = [
    for (final row in scores) [for (final s in row) 1 - s.score]
  ];
  final pick = hungarian(cost);
  final pairs = <String, (ReleaseTrack, PairScore)>{};
  final unmatched = <String>[];
  for (var i = 0; i < files.length; i++) {
    final j = pick[i];
    if (j >= 0 && scores[i][j].score >= minimum) {
      pairs[files[i].path] = (tracks[j], scores[i][j]);
    } else {
      unmatched.add(files[i].path);
    }
  }
  return Assignment(pairs, unmatched, tracks.length);
}
