/// An artist's discography as a tree: the artist, a timeline of years, and
/// on each year the releases sorted onto branches (studio albums, EPs, live,
/// compilations…). Folders the discography matcher placed light up their
/// node; a node nothing maps to is a gap in the collection.
///
/// Built from release groups the app already fetches (and caches) for
/// album matching, so drawing it costs no extra requests.
library;

import 'discography.dart';
import 'fuzzy.dart';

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

  /// Folder → the edition (release title) it matched, only when that differs
  /// from the group's title: a "Deluxe" or "20th Anniversary" pressing shows
  /// on the node only if files actually match it.
  final Map<String, String> editions = {};

  /// For a single: one of its songs is on a studio album or EP of the same
  /// artist, so the album already covers it. Non-album singles are the ones
  /// worth showing by default.
  bool albumSingle = false;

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
    if (n == null) return null;
    n.folders[folder] = match.confidence;
    final t = match.release.title;
    if (t.trim().toLowerCase() != n.group.title.trim().toLowerCase()) n.editions[folder] = t;
    return n;
  }

  /// Marks singles whose song is on a studio album or EP: its title matches
  /// the album's title or one of its tracks in [tracksByGroup] (group id →
  /// track titles; groups without a tracklist are just not checked).
  void markAlbumSingles(Map<String, List<String>> tracksByGroup) {
    final keys = <String>{};
    for (final n in nodes) {
      if (n.branch != Branch.studio && n.branch != Branch.ep) continue;
      keys.add(songKey(n.group.title));
      for (final t in tracksByGroup[n.group.id] ?? const <String>[]) {
        keys.add(songKey(t));
      }
    }
    keys.remove('');
    for (final n in nodes) {
      // A double A-side ("Jumpsuit / Nico and the Niners") counts if any of
      // its songs is on an album.
      if (n.branch == Branch.single) {
        n.albumSingle = n.group.title.split(' / ').any((t) => keys.contains(songKey(t)));
      }
    }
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

final RegExp _versionTail = RegExp(
    r'\s*([(\[].*?[)\]]|\s-\s.*(edit|version|mix|remaster|live|acoustic).*)\s*$',
    caseSensitive: false);

/// A song or record title folded for comparison, without trailing "(Radio
/// Edit)", "[Remastered]" or " - Single Version".
String songKey(String title) {
  var t = title;
  for (var i = 0; i < 3; i++) {
    final c = t.replaceAll(_versionTail, '');
    if (c == t) break;
    t = c;
  }
  return normaliseName(t, dropFeaturing: true);
}
