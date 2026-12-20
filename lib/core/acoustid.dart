/// AcoustID: identifies a recording from its Chromaprint fingerprint. Opt
/// in, with the person's own application key (acoustid.org); only the
/// fingerprint and the duration are sent.
library;

import 'dart:convert';

import 'evidence.dart';
import 'net.dart';

/// AcoustID allows three requests a second.
const kAcoustIdInterval = Duration(milliseconds: 350);

/// One recording AcoustID matched, with the fingerprint score.
class AcoustIdMatch {
  const AcoustIdMatch({
    required this.score,
    required this.recordingId,
    this.title,
    this.artist,
    this.albums = const [],
  });
  final double score;
  final String recordingId;
  final String? title;
  final String? artist;

  /// Album (release-group of type Album) titles the recording appears on.
  final List<String> albums;
}

List<AcoustIdMatch> parseAcoustId(String body) {
  Object? j;
  try {
    j = jsonDecode(body);
  } catch (_) {
    return const [];
  }
  if (j is! Map || j['status'] != 'ok') return const [];
  final out = <AcoustIdMatch>[];
  for (final r in (j['results'] as List? ?? const [])) {
    if (r is! Map) continue;
    final score = (r['score'] as num?)?.toDouble() ?? 0;
    for (final rec in (r['recordings'] as List? ?? const [])) {
      if (rec is! Map || rec['id'] is! String) continue;
      final artists = [
        for (final a in (rec['artists'] as List? ?? const []))
          if (a is Map && a['name'] is String) (a['name'] as String, a['joinphrase'] as String? ?? '')
      ];
      final artist = artists.isEmpty
          ? null
          : artists.map((a) => '${a.$1}${a.$2}').join().trim();
      out.add(AcoustIdMatch(
        score: score,
        recordingId: rec['id'] as String,
        title: rec['title'] as String?,
        artist: artist,
        albums: [
          for (final g in (rec['releasegroups'] as List? ?? const []))
            if (g is Map && g['title'] is String && (g['type'] == 'Album' || g['type'] == null) &&
                (g['secondarytypes'] == null || (g['secondarytypes'] as List).isEmpty))
              g['title'] as String
        ],
      ));
    }
  }
  // Recordings with names first; among equals, the higher score.
  out.sort((a, b) => (b.title != null ? 1 : 0).compareTo(a.title != null ? 1 : 0) != 0
      ? (b.title != null ? 1 : 0).compareTo(a.title != null ? 1 : 0)
      : b.score.compareTo(a.score));
  return out;
}

/// Evidence from the best match: title and artist at the fingerprint score;
/// the album only when the recording is on exactly one studio album (a hit
/// single also sits on compilations and live albums).
List<Evidence> acoustIdEvidence(List<AcoustIdMatch> matches) {
  if (matches.isEmpty) return const [];
  final m = matches.first;
  if (m.score < 0.5) return const [];
  final note = 'fingerprint match ${(m.score * 100).round()}%';
  final albums = {...m.albums};
  return [
    if (m.title != null) Evidence(Field.title, m.title!, EvidenceSource.acoustId, strength: m.score, note: note),
    if (m.artist != null) Evidence(Field.artist, m.artist!, EvidenceSource.acoustId, strength: m.score, note: note),
    if (albums.length == 1)
      Evidence(Field.album, albums.first, EvidenceSource.acoustId, strength: m.score * 0.7, note: note),
  ];
}

class AcoustIdClient {
  AcoustIdClient({required this.fetch, required this.cache, required this.key, Pacer? pacer})
      : pacer = pacer ?? Pacer(interval: kAcoustIdInterval);
  final Fetcher fetch;
  final LookupCache cache;
  final String key;
  final Pacer pacer;
  LookupStatus? lastStatus;

  Future<List<AcoustIdMatch>> lookup(String fingerprint, int seconds) async {
    lastStatus = null;
    final cacheKey = 'acoustid:${fingerprint.hashCode}:${fingerprint.length}:$seconds';
    await cache.load();
    var body = cache.get(cacheKey);
    if (body == null) {
      try {
        await pacer.wait();
        final r = await fetch(Uri.https('api.acoustid.org', '/v2/lookup', {
          'client': key,
          'duration': '$seconds',
          'fingerprint': fingerprint,
          'meta': 'recordings releasegroups',
        }));
        if (!r.ok) {
          lastStatus = r.transient ? LookupStatus.rateLimited : LookupStatus.noMatch;
          return const [];
        }
        body = r.text;
        cache.put(cacheKey, body);
      } catch (_) {
        lastStatus = LookupStatus.offline;
        return const [];
      }
    }
    final m = parseAcoustId(body);
    if (m.isEmpty) lastStatus = LookupStatus.noMatch;
    return m;
  }
}
