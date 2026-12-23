// Feasibility check for the discography tree (tk-ab66): builds each sample
// artist's tree from MusicBrainz, maps the collection's folders onto it with
// the app's own matcher, and compares Wikidata's coverage of the same
// artist. Read-only on the collection; network, paced at 1 req/s, cached.
//
//   COLLECTION=/run/media/al/2TB_EXT/music CACHE=/tmp/x/cache.json \
//     flutter test tool/checks/discography_tree_check_test.dart
// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mp3sorter/core/context.dart';
import 'package:mp3sorter/core/discography.dart';
import 'package:mp3sorter/core/discography_tree.dart';
import 'package:mp3sorter/core/evidence.dart';
import 'package:mp3sorter/core/fuzzy.dart';
import 'package:mp3sorter/core/library.dart';
import 'package:mp3sorter/core/net.dart';
import 'package:mp3sorter/core/tag_io.dart';

/// Artist → folders (relative to the collection) that hold its albums.
const samples = {
  'Shinedown': ['shinedown', '2015-threat-to-survival', '2022-planet-zero'],
  'Linkin Park': ['linkin_park'],
  'Twenty One Pilots': ['twenty-one-pilots', '2015-blurryface', '2018-trench'],
  'Red Hot Chili Peppers': ['1999-californication', '2002-by-the-way', '2003-greatest-hits'],
  'Mastodon': <String>[],
  'BABYMETAL': <String>[],
};

Future<(int, int, int)?> wikidata(String mbid) async {
  // Albums (any subclass) performed by the artist with this MusicBrainz id:
  // how many, how many dated, how many with a tracklist (P658).
  final q = '''
SELECT (COUNT(DISTINCT ?al) AS ?n) (COUNT(DISTINCT ?d) AS ?dated) (COUNT(DISTINCT ?t) AS ?tl) WHERE {
  ?a wdt:P434 "$mbid" .
  ?al wdt:P175 ?a ; wdt:P31/wdt:P279* wd:Q482994 .
  OPTIONAL { ?al wdt:P577 ?date . BIND(?al AS ?d) }
  OPTIONAL { ?al wdt:P658 ?x . BIND(?al AS ?t) }
}''';
  final c = HttpClient()..userAgent = kUserAgent;
  try {
    final req = await c.getUrl(Uri.https('query.wikidata.org', '/sparql', {'query': q, 'format': 'json'}));
    final res = await req.close();
    final body = await res.transform(utf8.decoder).join();
    final b = (jsonDecode(body)['results']['bindings'] as List).first as Map;
    int v(String k) => int.parse(b[k]['value'] as String);
    return (v('n'), v('dated'), v('tl'));
  } catch (e) {
    print('  wikidata failed: $e');
    return null;
  } finally {
    c.close();
  }
}

void main() {
  final root = Platform.environment['COLLECTION'];
  final cachePath = Platform.environment['CACHE'];
  if (root == null || cachePath == null) return;

  test('discography tree feasibility', () async {
    final disco = Discography(
        fetch: httpFetcher(), cache: LookupCache(File(cachePath), maxEntries: 20000), pacer: Pacer());
    final all = await scanFolder(root);
    final byDir = <String, List<String>>{};
    for (final p in all) {
      byDir.putIfAbsent(dirOf(p), () => []).add(p);
    }
    final audioDirs = byDir.keys.toSet();
    var foldersAll = 0, foldersPlaced = 0, tracksAll = 0, tracksMapped = 0;

    for (final MapEntry(key: name, value: roots) in samples.entries) {
      final artist = await disco.artist(name);
      if (artist == null) {
        print('\n## $name: no MusicBrainz artist');
        continue;
      }
      final groups = await disco.groups(artist.id);
      final tree = DiscographyTree(artist, groups);
      print('\n## $name (${artist.id}): ${groups.length} release groups');

      final dirs = [
        for (final d in byDir.keys)
          if (roots.any((r) => d == '$root/$r' || d.startsWith('$root/$r/'))) d
      ]..sort();
      for (final dir in dirs) {
        final infos = [for (final p in byDir[dir]!) readTrackInfo(p, withCover: false)];
        final ctx = buildFolderContext(
            FolderInput(root: root, dir: dir, tracks: infos, audioDirs: audioDirs));
        // The album name the app would ask with: the folder's, else the
        // tracks' consensus.
        final votes = clusterNames([
          for (final i in infos)
            if (ctx.beliefsFor(i.path).best(Field.album)?.value case final String a) a
        ]);
        final album = ctx.folderAlbum ?? (votes.isEmpty ? null : votes.first.best);
        final m = await disco.matchFolder(files: ctx.files, artistName: name, albumName: album);
        final rel = dir.substring(root.length + 1);
        foldersAll++;
        tracksAll += infos.length;
        if (m == null || m.confidence < 0.35) {
          print('  ✗ $rel (asked "$album"): ${m == null ? 'no candidate' : 'best ${m.release.title} (${m.release.tracks.length} tracks) only ${(m.confidence * 100).round()}%, ${m.assignment.pairs.length}/${infos.length} files placed'}');
          continue;
        }
        final left = [for (final f in ctx.files) if (!m.assignment.pairs.containsKey(f.path)) f];
        if (left.isNotEmpty) {
          final placed = await placeLooseFiles(disco, left, name);
          tracksMapped += placed.length;
          print('    loose: ${placed.length}/${left.length} leftover files placed on their own album');
          for (final p in placed.entries) {
            print('      ${p.key.split('/').last} → ${p.value.note} (${(p.value.score.score * 100).round()}%)');
          }
        }
        final node = tree.place(rel, m);
        if (node != null) foldersPlaced++;
        tracksMapped += m.assignment.pairs.length;
        print('  ${node == null ? '?' : '✓'} $rel → ${node?.path ?? m.release.title} · '
            '${(m.confidence * 100).round()}% · ${m.assignment.pairs.length}/${infos.length} files on tracks');
      }
      final albumTracks = <String, List<String>>{};
      for (final n in tree.nodes) {
        if (n.branch != Branch.studio && n.branch != Branch.ep) continue;
        final r = (await disco.releases(n.group.id)).where((r) => r.tracks.isNotEmpty).firstOrNull;
        if (r != null) albumTracks[n.group.id] = [for (final t in r.tracks) t.title];
      }
      tree.markAlbumSingles(albumTracks);
      final singles = [for (final n in tree.nodes) if (n.branch == Branch.single) n];
      final solo = [for (final n in singles) if (!n.albumSingle) n.group.title];
      print('  singles: ${singles.length}, from albums ${singles.length - solo.length}, non-album ${solo.length}: ${solo.take(12).join(' | ')}');
      for (final n in tree.nodes) {
        if (n.editions.isNotEmpty) print('  edition: ${n.group.title} ← ${n.editions}');
      }
      final cov = tree.coverage();
      print('  coverage: ${[for (final b in Branch.values) if (cov[b] case (final o, final a)) '${b.label} $o/$a'].join(', ')}');
      final studio = [for (final n in tree.nodes) if (n.branch == Branch.studio) '${n.group.year ?? '?'} ${n.group.title}${n.owned ? ' ●' : ''}'];
      print('  studio timeline: ${studio.join(' | ')}');
      final wd = await wikidata(artist.id);
      if (wd != null) {
        final mbAlbums = cov[Branch.studio]?.$2 ?? 0;
        print('  wikidata: ${wd.$1} albums (${wd.$2} dated, ${wd.$3} with a tracklist) vs MusicBrainz studio albums $mbAlbums');
      }
    }
    await disco.cache.save();
    print('\nTOTAL: $foldersPlaced/$foldersAll folders placed on a tree node, $tracksMapped/$tracksAll files on a track leaf');
  }, timeout: const Timeout(Duration(minutes: 30)));
}
