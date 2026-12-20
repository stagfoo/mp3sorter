import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mp3sorter/core/assign.dart';
import 'package:mp3sorter/core/discography.dart';
import 'package:mp3sorter/core/evidence.dart';
import 'package:mp3sorter/core/net.dart';

String fx(String n) => File('test/fixtures/$n').readAsStringSync();

/// The real attention_attention folder: lowercase snake filenames, no track
/// numbers, real lengths.
const folder = [
  ('attention_attention', 230), ('black_soul', 203), ('brilliant', 273), ('creatures', 236),
  ('darkside', 232), ('devil', 208), ('evolve', 174), ('get_up', 245),
  ('kill_your_conscience', 230), ('monsters', 247), ('pyro', 230), ('special', 223),
  ('the_entrance', 39), ('the_human_radio', 248),
];

List<FileFacts> files() => [
      for (final (n, s) in folder)
        FileFacts(path: '/m/shinedown/attention_attention/$n.mp3', title: n.replaceAll('_', ' '), seconds: s)
    ];

void main() {
  test('parses an artist search and picks the real artist', () {
    final found = parseArtistSearch(fx('mb_artist_shinedown.json'));
    expect(found, isNotEmpty);
    expect(pickArtist(found, 'shinedown')!.id, 'adc0f033-95c2-4e0b-87bc-c23ed3f26ce6');
    expect(pickArtist(found, 'Sevendust'), isNull);
  });

  test('release groups rank by fuzzy title: the folder name finds ATTENTION ATTENTION', () {
    final (groups, total) = parseReleaseGroups(fx('mb_rg_shinedown.json'));
    expect(groups.length, total);
    final ranked = rankGroups(groups, 'Attention Attention');
    expect(ranked.first.$1.title, 'ATTENTION ATTENTION');
    expect(ranked.first.$1.year, 2018);
  });

  test('releases parse with full tracklists', () {
    final rs = parseReleases(fx('mb_releases_attention.json'), groupId: 'g');
    expect(rs, isNotEmpty);
    final r = rs.first;
    expect(r.tracks, hasLength(14));
    expect(r.tracks.first.seconds, isNotNull);
    expect(r.artist, 'Shinedown');
    // The compact form round-trips.
    final back = MbRelease.fromJson(jsonDecode(jsonEncode(r.toJson())) as Map);
    expect(back.tracks.map((t) => t.title), r.tracks.map((t) => t.title));
  });

  test('the whole folder maps onto the release, one file per track', () async {
    final calls = <String>[];
    Future<FetchResult> fake(Uri u) async {
      calls.add(u.path);
      final body = u.path.endsWith('/artist/')
          ? fx('mb_artist_shinedown.json')
          : u.path.endsWith('/release-group')
              ? fx('mb_rg_shinedown.json')
              : fx('mb_releases_attention.json');
      return FetchResult(200, Uint8List.fromList(utf8.encode(body)));
    }

    final cache = LookupCache(null);
    final d = Discography(fetch: fake, cache: cache, pacer: Pacer(interval: Duration.zero));
    final m = await d.matchFolder(files: files(), artistName: 'Shinedown', albumName: 'Attention Attention');
    expect(m, isNotNull);
    expect(m!.assignment.pairs, hasLength(14));
    expect(m.assignment.unmatchedFiles, isEmpty);
    expect(m.confidence, greaterThan(0.85));
    final devil = m.assignment.pairs['/m/shinedown/attention_attention/devil.mp3']!.$1;
    expect(devil.title, 'DEVIL');
    final ev = m.evidenceFor('/m/shinedown/attention_attention/devil.mp3');
    final b = TrackBeliefs(ev);
    expect(b.best(Field.trackNumber)!.value, devil.position);
    expect(b.best(Field.year)!.value, 2018);

    // Matched again: everything comes from the cache, no network.
    calls.clear();
    final again = await d.matchFolder(files: files(), artistName: 'shinedown', albumName: 'attention attention');
    expect(again!.release.id, m.release.id);
    expect(calls, isEmpty);
  });

  test('offline: no match, no exception, status says so', () async {
    final d = Discography(
        fetch: (_) async => throw const SocketException('no network'),
        cache: LookupCache(null),
        pacer: Pacer(interval: Duration.zero));
    final m = await d.matchFolder(files: files(), artistName: 'Shinedown', albumName: 'Attention Attention');
    expect(m, isNull);
    expect(d.lastStatus, LookupStatus.offline);
  });

  test('a busy answer (200 with an error body) is not cached as data', () async {
    var n = 0;
    final d = Discography(
        fetch: (_) async {
          n++;
          return FetchResult(200, Uint8List.fromList(utf8.encode('{"error": "busy"}')));
        },
        cache: LookupCache(null),
        pacer: Pacer(interval: Duration.zero));
    expect(await d.artist('Shinedown'), isNull);
    expect(d.cache.length, 0);
    expect(n, 2, reason: 'one retry');
  }, timeout: const Timeout(Duration(seconds: 20)));
}
