/// Discogs as a second discography, for albums MusicBrainz doesn't have
/// (or has without track lengths). Opt in: it needs the person's own
/// personal access token (discogs.com → Settings → Developers), because
/// Discogs answers nothing without one.
///
/// Same shape as the MusicBrainz match: search the artist's releases by
/// album title, fetch the best few tracklists, and assign the folder's
/// files to tracks with [assignTracks]. Answers are cached like the
/// MusicBrainz ones, so a folder matched once works offline.
library;

import 'dart:convert';

import 'assign.dart';
import 'discography.dart';
import 'evidence.dart';
import 'fuzzy.dart';
import 'net.dart';

/// Discogs allows 60 authenticated requests a minute.
const kDiscogsInterval = Duration(milliseconds: 1100);

Map<String, dynamic>? _obj(String body) {
  try {
    final j = jsonDecode(body);
    return j is Map<String, dynamic> ? j : null;
  } catch (_) {
    return null;
  }
}

/// "Shinedown (2)" → "Shinedown": Discogs numbers artists who share a name.
String discogsName(String s) => s.replaceFirst(RegExp(r'\s\(\d+\)$'), '').trim();

int? _seconds(Object? d) {
  if (d is! String || d.isEmpty) return null;
  final parts = d.split(':').map(int.tryParse).toList();
  if (parts.any((p) => p == null)) return null;
  var s = 0;
  for (final p in parts) {
    s = s * 60 + p!;
  }
  return s == 0 ? null : s;
}

/// One search hit: a release id and its "Artist - Title".
class DiscogsHit {
  const DiscogsHit(this.id, this.artist, this.title, this.year);
  final int id;
  final String? artist;
  final String title;
  final int? year;
}

List<DiscogsHit> parseDiscogsSearch(String body) {
  final j = _obj(body);
  final out = <DiscogsHit>[];
  for (final r in (j?['results'] as List? ?? const [])) {
    if (r is! Map) continue;
    final id = r['id'];
    final full = r['title'];
    if (id is! int || full is! String) continue;
    final i = full.indexOf(' - ');
    out.add(DiscogsHit(
      id,
      i > 0 ? discogsName(full.substring(0, i)) : null,
      i > 0 ? full.substring(i + 3).trim() : full.trim(),
      int.tryParse('${r['year'] ?? ''}'),
    ));
  }
  return out;
}

/// A release with its tracklist, in the MusicBrainz release's shape so the
/// same assignment and evidence code serves both. Vinyl sides (A1, B2) and
/// disc prefixes (2-3, CD2-4) are numbered in order within each disc.
MbRelease? parseDiscogsRelease(String body) {
  final j = _obj(body);
  if (j == null || j['id'] is! int || j['title'] is! String) return null;
  String? names(Object? artists) {
    if (artists is! List || artists.isEmpty) return null;
    final b = StringBuffer();
    for (final a in artists) {
      if (a is! Map) continue;
      b.write(discogsName('${a['anv'] is String && (a['anv'] as String).isNotEmpty ? a['anv'] : a['name']}'));
      final join = a['join'];
      if (join is String && join.trim().isNotEmpty) {
        b.write(join.trim() == ',' ? ', ' : ' ${join.trim()} ');
      }
    }
    final s = b.toString().trim();
    return s.isEmpty ? null : s;
  }

  final albumArtist = names(j['artists']);
  final tracks = <ReleaseTrack>[];
  final perDisc = <int, int>{};
  for (final t in (j['tracklist'] as List? ?? const [])) {
    if (t is! Map || (t['type_'] ?? 'track') != 'track') continue;
    final title = t['title'];
    if (title is! String || title.trim().isEmpty) continue;
    final pos = '${t['position'] ?? ''}'.trim();
    var disc = 1;
    final m = RegExp(r'^(?:CD|DVD|Disc\s*)?(\d+)[-.](\d+)$', caseSensitive: false).firstMatch(pos);
    if (m != null) disc = int.parse(m.group(1)!);
    final n = perDisc.update(disc, (v) => v + 1, ifAbsent: () => 1);
    final own = names(t['artists']);
    tracks.add(ReleaseTrack(
      position: n,
      disc: disc,
      title: title.trim(),
      seconds: _seconds(t['duration']),
      artist: own != null && !sameName(own, albumArtist ?? '') ? own : null,
    ));
  }
  return MbRelease(
    'discogs:${j['id']}',
    (j['title'] as String).trim(),
    artist: albumArtist == 'Various' ? 'Various Artists' : albumArtist,
    year: (j['year'] is int && j['year'] != 0) ? j['year'] as int : null,
    country: j['country'] as String?,
    tracks: tracks,
  );
}

class DiscogsLookup {
  DiscogsLookup({required this.fetch, required this.cache, required this.token, Pacer? pacer})
      : pacer = pacer ?? Pacer(interval: kDiscogsInterval);

  final Fetcher fetch;
  final LookupCache cache;
  final String token;
  final Pacer pacer;
  LookupStatus? lastStatus;

  Future<String?> _get(Uri url) async {
    try {
      await pacer.wait();
      final r = await fetch(url);
      if (r.ok) return r.text;
      lastStatus = r.status == 401 || r.status == 403
          ? LookupStatus.noMatch // a bad token: nothing to retry
          : (r.transient || r.status == 429 ? LookupStatus.rateLimited : LookupStatus.noMatch);
      return null;
    } catch (_) {
      lastStatus = LookupStatus.offline;
      return null;
    }
  }

  Future<List<DiscogsHit>> search(String artist, String album) async {
    final key = 'dg:search:${normaliseName(artist)}|${normaliseName(album)}';
    await cache.load();
    var body = cache.get(key);
    if (body == null) {
      body = await _get(Uri.https('api.discogs.com', '/database/search', {
        'type': 'release',
        'artist': artist,
        'release_title': album,
        'per_page': '10',
        'token': token,
      }));
      if (body == null) return const [];
      cache.put(key, body);
    }
    return parseDiscogsSearch(body);
  }

  Future<MbRelease?> release(int id) async {
    final key = 'dg:release:$id';
    await cache.load();
    final hit = cache.get(key);
    if (hit != null) return MbRelease.fromJson(jsonDecode(hit) as Map);
    final body = await _get(Uri.https('api.discogs.com', '/releases/$id', {'token': token}));
    if (body == null) return null;
    final r = parseDiscogsRelease(body);
    if (r != null) cache.put(key, jsonEncode(r.toJson()));
    return r;
  }

  /// The best of the top few releases for [artistName] – [albumName], by
  /// how well the folder's files fit their tracklists.
  Future<AlbumMatch?> matchFolder({
    required List<FileFacts> files,
    required String artistName,
    required String albumName,
    int? year,
  }) async {
    if (files.isEmpty) return null;
    lastStatus = null;
    final hits = [
      for (final h in await search(artistName, albumName))
        if (nameSimilarity(h.title, albumName) >= 0.7 &&
            (h.artist == null || nameSimilarity(h.artist!, artistName) >= 0.7))
          h
    ];
    // Same year first: reissues often add bonus tracks.
    hits.sort((a, b) => ((a.year == year) ? 0 : 1).compareTo((b.year == year) ? 0 : 1));
    AlbumMatch? best;
    var bestRank = -1.0;
    for (final h in hits.take(3)) {
      final r = await release(h.id);
      if (r == null || r.tracks.isEmpty) continue;
      final a = assignTracks(files, r.tracks);
      final title = 0.6 + 0.4 * nameSimilarity(r.title, albumName);
      final conf = (a.confidence * title).clamp(0, 0.99).toDouble();
      final rank = a.rank * title;
      if (best == null || rank > bestRank) {
        bestRank = rank;
        best = AlbumMatch(
            release: r, assignment: a, confidence: conf, via: 'Discogs', source: EvidenceSource.discogs);
      }
      if (conf > 0.9) break;
    }
    return best;
  }
}
