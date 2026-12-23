/// An artist's discography as a tree: the artist, a timeline of years, and
/// on each year the releases sorted onto branches (studio albums, EPs, live,
/// compilations…). Folders the discography matcher placed light up their
/// node; a node nothing maps to is a gap in the collection.
///
/// Built from release groups the app already fetches (and caches) for
/// album matching, so drawing it costs no extra requests.
library;

import 'discography.dart';

/// Which branch of the tree a release group grows on.
enum Branch {
  studio('Studio albums'),
  ep('EPs'),
  single('Singles'),
  live('Live'),
  compilation('Compilations'),
  soundtrack('Soundtracks'),
  other('Other');

  const Branch(this.label);
  final String label;
}

/// The branch for a MusicBrainz release group: secondary types (live,
/// compilation, soundtrack…) win over the primary one, because a live
/// album is filed as "Album" with "Live" on top.
Branch branchOf(MbReleaseGroup g) {
  final s = g.secondary.map((t) => t.toLowerCase()).toSet();
  if (s.contains('live')) return Branch.live;
  if (s.contains('compilation')) return Branch.compilation;
  if (s.contains('soundtrack')) return Branch.soundtrack;
  if (s.isNotEmpty) return Branch.other; // remix, demo, interview, DJ-mix…
  return switch (g.type?.toLowerCase()) {
    'album' => Branch.studio,
    'ep' => Branch.ep,
    'single' => Branch.single,
    _ => Branch.other,
  };
}

/// One release group on the tree, with the folders mapped to it.
class TreeNode {
  TreeNode(this.group) : branch = branchOf(group);
  final MbReleaseGroup group;
  final Branch branch;

  /// Folders matched to this release group: folder → match confidence.
  final Map<String, double> folders = {};

  bool get owned => folders.isNotEmpty;

  /// "2018 › Studio albums › Attention Attention".
  String get path => '${group.year ?? '?'} › ${branch.label} › ${group.title}';
}

class DiscographyTree {
  DiscographyTree(this.artist, List<MbReleaseGroup> groups)
      : nodes = [for (final g in groups) TreeNode(g)]
          ..sort((a, b) {
            final y = (a.group.year ?? 9999).compareTo(b.group.year ?? 9999);
            return y != 0 ? y : a.branch.index.compareTo(b.branch.index);
          });

  final MbArtist artist;

  /// Oldest first; within a year, by branch.
  final List<TreeNode> nodes;

  /// The timeline: year → branch → nodes (years without a date last, as null).
  Map<int?, Map<Branch, List<TreeNode>>> get timeline {
    final out = <int?, Map<Branch, List<TreeNode>>>{};
    for (final n in nodes) {
      out.putIfAbsent(n.group.year, () => {}).putIfAbsent(n.branch, () => []).add(n);
    }
    return out;
  }

  TreeNode? nodeFor(String groupId) {
    for (final n in nodes) {
      if (n.group.id == groupId) return n;
    }
    return null;
  }

  /// Hangs [folder] on the node its [match] found. Returns the node, or null
  /// if the match came from outside this artist's groups (an embedded id
  /// pointing at another artist, a Discogs release).
  TreeNode? place(String folder, AlbumMatch match) {
    final id = match.group?.id ?? match.release.releaseGroupId;
    final n = id == null ? null : nodeFor(id);
    n?.folders[folder] = match.confidence;
    return n;
  }

  /// Per branch: (nodes owned, nodes in all).
  Map<Branch, (int, int)> coverage() {
    final out = <Branch, (int, int)>{};
    for (final n in nodes) {
      final (o, a) = out[n.branch] ?? (0, 0);
      out[n.branch] = (o + (n.owned ? 1 : 0), a + 1);
    }
    return out;
  }
}
