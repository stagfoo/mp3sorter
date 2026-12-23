/// MusicBrainz discography mapping: artist folder → the artist's
/// discography → which release each album folder is, and which file is
/// which track.
///
/// No key is needed. Requests carry the app's User-Agent and go through the
/// same one-per-second [Pacer] as every other MusicBrainz call. Responses
/// are cut down to what matching needs (titles, lengths, positions, ids)
/// before they are cached on disk, so a folder matched once is matched
/// again offline, and the cache stays small.
///
/// Steps for one album folder:
///  1. MusicBrainz album ids already in the tags → fetch that release.
///  2. Otherwise find the artist (search, fuzzy on name and aliases), list
///     their release groups, pick the ones whose title is close to the
///     folder's album name, and fetch their releases with tracklists.
///  3. For each release, solve the file↔track assignment (assign.dart) and
///     keep the release that explains the folder best.
library;

import 'dart:convert';

import 'assign.dart';
import 'evidence.dart';
import 'fuzzy.dart';
import 'net.dart';

/// An artist as MusicBrainz knows them.
class MbArtist {
  const MbArtist(this.id, this.name, {this.aliases = const [], this.score = 0});
  final String id;
  final String name;
  final List<String> aliases;
  final int score;

  Map<String, Object?> toJson() => {'id': id, 'name': name, 'aliases': aliases, 'score': score};
  static MbArtist fromJson(Map j) => MbArtist(j['id'] as String, j['name'] as String,
      aliases: (j['aliases'] as List? ?? const []).cast<String>(), score: (j['score'] as num?)?.toInt() ?? 0);
}

/// One release group (an album, EP or single, across all its pressings).
class MbReleaseGroup {
  const MbReleaseGroup(this.id, this.title, {this.type, this.secondary = const [], this.year});
  final String id;
  final String title;
  final String? type;
  final List<String> secondary;
  final int? year;

  Map<String, Object?> toJson() => {'id': id, 'title': title, 'type': type, 'secondary': secondary, 'year': year};
  static MbReleaseGroup fromJson(Map j) => MbReleaseGroup(j['id'] as String, j['title'] as String,
      type: j['type'] as String?,
      secondary: (j['secondary'] as List? ?? const []).cast<String>(),
      year: (j['year'] as num?)?.toInt());
}

/// One release (a pressing) with its tracklist.
class MbRelease {
  const MbRelease(this.id, this.title,
      {this.artist, this.year, this.country, this.releaseGroupId, this.tracks = const []});
  final String id;
  final String title;
  final String? artist;
  final int? year;
  final String? country;
  final String? releaseGroupId;
  final List<ReleaseTrack> tracks;

  Map<String, Object?> toJson() => {
        'id': id,
        'title': title,
        'artist': artist,
        'year': year,
        'country': country,
        'rg': releaseGroupId,
        'tracks': [
          for (final t in tracks)
            [t.disc, t.position, t.title, t.seconds, t.artist, t.recordingId]
        ],
      };

  static MbRelease fromJson(Map j) => MbRelease(
        j['id'] as String,
        j['title'] as String,
        artist: j['artist'] as String?,
        year: (j['year'] as num?)?.toInt(),
        country: j['country'] as String?,
        releaseGroupId: j['rg'] as String?,
        tracks: [
          for (final t in (j['tracks'] as List? ?? const []))
            ReleaseTrack(
              disc: (t[0] as num).toInt(),
              position: (t[1] as num).toInt(),
              title: t[2] as String,
              seconds: (t[3] as num?)?.toInt(),
              artist: t[4] as String?,
              recordingId: t[5] as String?,
            )
        ],
      );
}

String _credit(Object? credits) {
  if (credits is! List) return '';
  final b = StringBuffer();
  for (final c in credits) {
    if (c is! Map) continue;
    final name = c['name'] ?? (c['artist'] is Map ? (c['artist'] as Map)['name'] : null);
    if (name is String) b.write(name);
    final join = c['joinphrase'];
    if (join is String) b.write(join);
  }
  return b.toString().trim();
}

int? _year(Object? date) =>
    (date is String && date.length >= 4) ? int.tryParse(date.substring(0, 4)) : null;

Object? _json(String body) {
  try {
    final j = jsonDecode(body);
    // MusicBrainz says "busy" with a JSON error body; never treat that as data.
    if (j is Map && j['error'] != null) return null;
    return j;
  } on FormatException {
    return null;
  }
}

List<MbArtist> parseArtistSearch(String body) {
  final j = _json(body);
  if (j is! Map || j['artists'] is! List) return const [];
  return [
    for (final a in j['artists'] as List)
      if (a is Map && a['id'] is String && a['name'] is String)
        MbArtist(
          a['id'] as String,
          a['name'] as String,
          aliases: [
            for (final al in (a['aliases'] as List? ?? const []))
              if (al is Map && al['name'] is String) al['name'] as String,
            if (a['sort-name'] is String) a['sort-name'] as String,
          ],
          score: (a['score'] as num?)?.toInt() ?? 0,
        )
  ];
}

/// Release groups from one browse page, and the total count.
(List<MbReleaseGroup>, int) parseReleaseGroups(String body) {
  final j = _json(body);
  if (j is! Map || j['release-groups'] is! List) return (const [], 0);
  return (
    [
      for (final g in j['release-groups'] as List)
        if (g is Map && g['id'] is String && g['title'] is String)
          MbReleaseGroup(
            g['id'] as String,
            g['title'] as String,
            type: g['primary-type'] as String?,
            secondary: (g['secondary-types'] as List? ?? const []).whereType<String>().toList(),
            year: _year(g['first-release-date']),
          )
    ],
    (j['release-group-count'] as num?)?.toInt() ?? 0,
  );
}

MbRelease? _release(Map r, {String? groupId}) {
  if (r['id'] is! String || r['title'] is! String) return null;
  final tracks = <ReleaseTrack>[];
  final media = r['media'];
  if (media is List) {
    for (final m in media) {
      if (m is! Map) continue;
      final disc = (m['position'] as num?)?.toInt() ?? 1;
      for (final t in (m['tracks'] as List? ?? const [])) {
        if (t is! Map) continue;
        final rec = t['recording'];
        final title = t['title'] ?? (rec is Map ? rec['title'] : null);
        if (title is! String) continue;
        final len = (t['length'] ?? (rec is Map ? rec['length'] : null)) as num?;
        final credit = _credit(t['artist-credit'] ?? (rec is Map ? rec['artist-credit'] : null));
        tracks.add(ReleaseTrack(
          disc: disc,
          position: (t['position'] as num?)?.toInt() ?? int.tryParse('${t['number']}') ?? tracks.length + 1,
          title: title,
          seconds: len == null ? null : (len / 1000).round(),
          artist: credit.isEmpty ? null : credit,
          recordingId: rec is Map ? rec['id'] as String? : null,
        ));
      }
    }
  }
  final rg = r['release-group'];
  final credit = _credit(r['artist-credit']);
  return MbRelease(
    r['id'] as String,
    r['title'] as String,
    artist: credit.isEmpty ? null : credit,
    year: _year(r['date']),
    country: r['country'] as String?,
    releaseGroupId: groupId ?? (rg is Map ? rg['id'] as String? : null),
    tracks: tracks,
  );
}

/// Releases (with tracklists) from a release browse.
List<MbRelease> parseReleases(String body, {String? groupId}) {
  final j = _json(body);
  if (j is! Map || j['releases'] is! List) return const [];
  return [
    for (final r in j['releases'] as List)
      if (r is Map) ?_release(r, groupId: groupId)
  ];
}

/// One release from a lookup by id.
MbRelease? parseRelease(String body) {
  final j = _json(body);
  return j is Map ? _release(j) : null;
}

/// The artist among search results that is really [name], if any: score
/// high and a fuzzy match on the name or an alias.
MbArtist? pickArtist(List<MbArtist> found, String name) {
  MbArtist? best;
  var bestSim = 0.0;
  for (final a in found) {
    var sim = nameSimilarity(a.name, name);
    for (final al in a.aliases) {
      final s = nameSimilarity(al, name);
      if (s > sim) sim = s;
    }
    final total = sim * (0.6 + 0.4 * a.score / 100);
    if (sim >= kSameName && total > bestSim) {
      best = a;
      bestSim = total;
    }
  }
  return best;
}

/// Release groups whose title is close to [album], best first.
List<(MbReleaseGroup, double)> rankGroups(List<MbReleaseGroup> groups, String album, {int? year}) {
  final out = <(MbReleaseGroup, double)>[];
  for (final g in groups) {
    var s = nameSimilarity(g.title, album);
    if (s < 0.7) continue;
    if (year != null && g.year != null && (g.year! - year).abs() <= 1) s += 0.05;
    if (g.type == 'Album') s += 0.02;
    if (g.secondary.contains('Live') || g.secondary.contains('Compilation')) s -= 0.05;
    out.add((g, s));
  }
  out.sort((a, b) => b.$2.compareTo(a.$2));
  return out;
}

/// A folder matched to a release.
class AlbumMatch {
  const AlbumMatch({
    required this.release,
    required this.assignment,
    required this.confidence,
    this.artist,
    this.group,
    this.via = 'discography',
    this.source = EvidenceSource.discography,
  });

  /// Which discography it came from, for the evidence's reliability.
  final EvidenceSource source;

  final MbArtist? artist;
  final MbReleaseGroup? group;
  final MbRelease release;
  final Assignment assignment;

  /// 0–1, shown on the card.
  final double confidence;

  /// How it was found: "embedded id" or "discography".
  final String via;

  int? get year => group?.year ?? release.year;

  /// Evidence for one file of the folder.
  List<Evidence> evidenceFor(String path) {
    final pair = assignment.pairs[path];
    if (pair == null) return const [];
    final (track, score) = pair;
    final note = '${release.title}${year == null ? '' : ' ($year)'} · '
        '${assignment.pairs.length}/${release.tracks.length} tracks · ${(confidence * 100).round()}%';
    final s = confidence;
    final albumArtist = release.artist ?? artist?.name;
    return [
      Evidence(Field.album, release.title, source, strength: s, note: note),
      if (albumArtist != null)
        Evidence(Field.albumArtist, albumArtist, source, strength: s, note: note),
      if ((track.artist ?? albumArtist) != null)
        Evidence(Field.artist, (track.artist ?? albumArtist)!, source,
            strength: s, note: note),
      Evidence(Field.title, track.title, source,
          strength: s * score.score, note: note),
      Evidence(Field.trackNumber, track.position, source,
          strength: s * score.score, note: note),
      if (year != null) Evidence(Field.year, year!, source, strength: s, note: note),
    ];
  }
}

Uri _artistSearch(String name) => Uri.https('musicbrainz.org', '/ws/2/artist/', {
      'query': 'artist:"${name.replaceAll('"', ' ')}"',
      'fmt': 'json',
      'limit': '5',
    });

Uri _groupBrowse(String artistId, int offset) => Uri.https('musicbrainz.org', '/ws/2/release-group', {
      'artist': artistId,
      'limit': '100',
      'offset': '$offset',
      'fmt': 'json',
    });

Uri _releaseBrowse(String groupId) => Uri.https('musicbrainz.org', '/ws/2/release', {
      'release-group': groupId,
      'inc': 'recordings+artist-credits+media',
      'limit': '10',
      'fmt': 'json',
    });

Uri _releaseLookup(String id) => Uri.https('musicbrainz.org', '/ws/2/release/$id', {
      'inc': 'recordings+artist-credits+release-groups+media',
      'fmt': 'json',
    });

/// Fetches and caches the compact forms. Every request waits on [pacer],
/// which must be the same one the recording search uses.
class Discography {
  Discography({required this.fetch, required this.cache, required this.pacer});

  final Fetcher fetch;
  final LookupCache cache;
  final Pacer pacer;

  /// Set when the last network attempt failed for a reason worth showing.
  LookupStatus? lastStatus;

  Future<String?> _get(Uri url) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        await pacer.wait();
        final r = await fetch(url);
        if (r.ok && _json(r.text) != null) return r.text;
        if (r.transient || r.ok) {
          // 503, or 200 with MusicBrainz's "busy" body: back off once.
          await Future<void>.delayed(const Duration(seconds: 3));
          lastStatus = LookupStatus.rateLimited;
          continue;
        }
        lastStatus = LookupStatus.noMatch;
        return null;
      } catch (_) {
        lastStatus = LookupStatus.offline;
        return null;
      }
    }
    return null;
  }

  /// When set, answers come from the cache only and nothing is fetched
  /// (online lookups are off).
  bool cacheOnly = false;

  /// Cached compact JSON under [key], else [load] it and cache the result.
  Future<Object?> _cached(String key, Future<Object?> Function() load) async {
    await cache.load();
    final hit = cache.get(key);
    if (hit != null) return jsonDecode(hit);
    if (cacheOnly) return null;
    final v = await load();
    if (v != null) cache.put(key, jsonEncode(v));
    return v;
  }

  Future<MbArtist?> artist(String name) async {
    final key = 'artist:${normaliseName(name)}';
    final j = await _cached(key, () async {
      final body = await _get(_artistSearch(name));
      if (body == null) return null;
      final a = pickArtist(parseArtistSearch(body), name);
      // "No such artist" is an answer worth remembering too.
      return a?.toJson() ?? {'none': true};
    });
    if (j is! Map || j['none'] == true) return null;
    return MbArtist.fromJson(j);
  }

  Future<List<MbReleaseGroup>> groups(String artistId) async {
    final j = await _cached('groups:$artistId', () async {
      final all = <MbReleaseGroup>[];
      var offset = 0;
      while (true) {
        final body = await _get(_groupBrowse(artistId, offset));
        if (body == null) return all.isEmpty ? null : [for (final g in all) g.toJson()];
        final (page, total) = parseReleaseGroups(body);
        all.addAll(page);
        offset += page.length;
        if (page.isEmpty || offset >= total || offset >= 400) break;
      }
      return [for (final g in all) g.toJson()];
    });
    if (j is! List) return const [];
    return [for (final g in j) MbReleaseGroup.fromJson(g as Map)];
  }

  Future<List<MbRelease>> releases(String groupId) async {
    final j = await _cached('releases:$groupId', () async {
      final body = await _get(_releaseBrowse(groupId));
      if (body == null) return null;
      return [for (final r in parseReleases(body, groupId: groupId)) r.toJson()];
    });
    if (j is! List) return const [];
    return [for (final r in j) MbRelease.fromJson(r as Map)];
  }

  Future<MbRelease?> release(String id) async {
    final j = await _cached('release:$id', () async {
      final body = await _get(_releaseLookup(id));
      return body == null ? null : parseRelease(body)?.toJson();
    });
    return j is Map ? MbRelease.fromJson(j) : null;
  }

  /// Matches one album folder. [albumIds] are MusicBrainz album ids found in
  /// the folder's tags (most common first).
  Future<AlbumMatch?> matchFolder({
    required List<FileFacts> files,
    String? artistName,
    String? albumName,
    int? year,
    List<String> albumIds = const [],
  }) async {
    if (files.isEmpty) return null;
    lastStatus = null;
    for (final id in albumIds.take(2)) {
      final r = await release(id);
      if (r == null) continue;
      final a = assignTracks(files, r.tracks);
      if (a.pairs.isEmpty) continue;
      return AlbumMatch(release: r, assignment: a, confidence: a.confidence.clamp(0, 0.99).toDouble(),
          via: 'embedded MusicBrainz id');
    }
    if (artistName == null || albumName == null) return null;
    final artist = await this.artist(artistName);
    if (artist == null) return null;
    final ranked = rankGroups(await groups(artist.id), albumName, year: year);
    AlbumMatch? best;
    var bestRank = -1.0;
    for (final (g, titleSim) in ranked.take(3)) {
      final title = 0.6 + 0.4 * titleSim.clamp(0, 1);
      for (final r in await releases(g.id)) {
        if (r.tracks.isEmpty) continue;
        final a = assignTracks(files, r.tracks);
        final rank = a.rank * title;
        if (rank > bestRank) {
          bestRank = rank;
          best = AlbumMatch(
              artist: artist, group: g, release: r, assignment: a,
              confidence: (a.confidence * title).clamp(0, 0.99).toDouble());
        }
      }
      // A near-perfect match on the best-titled group needs no more fetches.
      if (best != null && best.confidence > 0.9) break;
    }
    return best;
  }
}

/// Matches [files] to release group [group] the person chose (a folder
/// assigned to a missing album from the discography): the best-fitting of
/// its releases, or null if none has a track list or nothing pairs up.
extension MatchTo on Discography {
  Future<AlbumMatch?> matchFolderTo({
    required List<FileFacts> files,
    required MbArtist artist,
    required MbReleaseGroup group,
  }) async {
    AlbumMatch? best;
    var bestRank = -1.0;
    for (final r in await releases(group.id)) {
      if (r.tracks.isEmpty) continue;
      final a = assignTracks(files, r.tracks);
      if (a.pairs.isEmpty || a.rank <= bestRank) continue;
      bestRank = a.rank;
      best = AlbumMatch(
          artist: artist, group: group, release: r, assignment: a,
          confidence: a.confidence.clamp(0, 0.99).toDouble(), via: 'folder you assigned');
    }
    return best;
  }
}

/// Where one loose file sits in its artist's discography: the album a track
/// with its title and length first came out on.
class TrackPlacement {
  const TrackPlacement({
    required this.artist,
    required this.group,
    required this.release,
    required this.track,
    required this.score,
  });
  final MbArtist artist;
  final MbReleaseGroup group;
  final MbRelease release;
  final ReleaseTrack track;
  final PairScore score;

  /// "Leave a Whisper (2003), track 4, by title and length"
  String get note => '${group.title}${group.year == null ? '' : ' (${group.year})'}, '
      'track ${track.position}, by title${score.secondsOff == null ? '' : ' and length'}';

  List<Evidence> evidence() {
    // Placing one file is weaker than matching a whole folder's tracklist:
    // scaled below the discography's own reliability.
    final s = 0.8 * score.score;
    return [
      Evidence(Field.album, group.title, EvidenceSource.discography, strength: s, note: note),
      Evidence(Field.albumArtist, release.artist ?? artist.name, EvidenceSource.discography,
          strength: s, note: note),
      Evidence(Field.trackNumber, track.position, EvidenceSource.discography, strength: s, note: note),
      Evidence(Field.title, track.title, EvidenceSource.discography, strength: s, note: note),
      if (group.year != null)
        Evidence(Field.year, group.year!, EvidenceSource.discography, strength: s, note: note),
    ];
  }
}

/// The order a song's albums are preferred in: its studio album over an EP
/// over a compilation it was collected on later.
int _branchRank(MbReleaseGroup g) {
  if (g.secondary.isNotEmpty) return 3;
  return switch (g.type?.toLowerCase()) { 'album' => 0, 'ep' => 1, _ => 2 };
}

/// Places loose files (no album folder, or left over by a folder's match) on
/// their artist's studio albums and EPs by title and length. A file's track
/// number is ignored: from a compilation or a playlist it says nothing about
/// the original album. A song on several albums goes to the studio album,
/// then the earliest. Returns path → placement for files that fit a track
/// well (title nearly the same, length within a few seconds when known).
Future<Map<String, TrackPlacement>> placeLooseFiles(
  Discography d,
  List<FileFacts> files,
  String artistName,
) async {
  final out = <String, TrackPlacement>{};
  final todo = [for (final f in files) if (f.title != null && f.title!.isNotEmpty) f];
  if (todo.isEmpty) return out;
  final artist = await d.artist(artistName);
  if (artist == null) return out;
  final groups = [
    for (final g in await d.groups(artist.id))
      // Undated "albums" are mostly bootlegs filed without a live tag.
      if (_branchRank(g) <= 1 && g.year != null) g
  ]..sort((a, b) {
      final r = _branchRank(a).compareTo(_branchRank(b));
      return r != 0 ? r : (a.year ?? 9999).compareTo(b.year ?? 9999);
    });
  for (final g in groups) {
    final rs = await d.releases(g.id);
    final r = rs.where((r) => r.tracks.isNotEmpty).firstOrNull;
    if (r == null) continue;
    for (final f in todo) {
      final bare = FileFacts(path: f.path, title: f.title, seconds: f.seconds);
      for (final t in r.tracks) {
        var s = scorePair(bare, t);
        if ((s.titleSim ?? 0) < 0.9) continue;
        if (s.secondsOff != null && s.secondsOff! > 6) continue;
        if (f.seconds != null && t.seconds == null) {
          // A tracklist without lengths can't confirm this file's: a title
          // alone fits a live take or a bootleg just as well.
          s = PairScore(0.75 * s.score, titleSim: s.titleSim);
        }
        final have = out[f.path];
        // Groups come in preference order, so a later one wins only by
        // fitting clearly better (a live take with the same title won't).
        if (have == null || s.score > have.score.score + 0.1) {
          out[f.path] = TrackPlacement(artist: artist, group: g, release: r, track: t, score: s);
        }
      }
    }
    if (out.length == todo.length && out.values.every((p) => p.score.score > 0.95)) break;
  }
  return out;
}
