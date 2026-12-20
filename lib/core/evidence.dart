/// Evidence, provenance and confidence: every suggested value carries where
/// it came from, and a probability built from how far each of those places
/// is usually right.
///
/// The model is a small naive-Bayes vote, chosen because it can be explained
/// on a card ("3 sibling tracks agree, and the folder is called that"):
///
///  * each [Evidence] is one source saying "field F is V", with a
///    reliability r — how often that kind of source is right;
///  * the hypotheses for a field are each distinct value seen (spelling
///    variants merged by [sameName]) plus "something else" — an open world of
///    [kOpenWorld] values nobody mentioned;
///  * a source that names V counts r for V and (1−r)/(K−1) for every other
///    value; sources that name nothing for the field don't vote.
///
/// The posterior of the winning value is the confidence shown. Two
/// independent weak sources that agree beat one middling one, and a lone
/// guess from a filename stays visibly unsure.
library;

import 'dart:math' as math;

import 'fuzzy.dart';
import 'tags.dart';

/// The fields evidence can be about.
enum Field { artist, title, album, albumArtist, year, trackNumber, genre }

/// Where a piece of evidence came from, ordered offline-first: everything
/// above [musicBrainz] works with no network at all.
enum EvidenceSource {
  /// What the file's own tag says.
  currentTag('Tagged', 0.92, offline: true),

  /// MusicBrainz ids already in the tags (Picard wrote them).
  embeddedId('Embedded MusicBrainz id', 0.97, offline: true),

  /// A .cue sheet next to the tracks.
  cueSheet('Cue sheet', 0.9, offline: true),

  /// YouTube's "Provided to YouTube by" description, kept by downloaders.
  videoDescription('Video description', 0.88, offline: true),

  /// Most of the other tracks in the folder are tagged with this.
  siblingConsensus('Other tracks in the folder', 0.85, offline: true),

  /// A playlist (.m3u/.m3u8) line for this file.
  playlist('Playlist', 0.8, offline: true),

  /// The same filename layout across the folder says which part is which.
  filenamePattern('Folder\'s filename pattern', 0.8, offline: true),

  /// Folder names: an artist folder, an album folder.
  folderPath('Folder name', 0.75, offline: true),

  /// Tracks sharing a cover image are one album.
  coverCluster('Same cover as other tracks', 0.8, offline: true),

  /// This file's name on its own.
  filename('Filename', 0.6, offline: true),

  /// The album artist left empty is kept the same as the track's artist, so
  /// a music app files the album under one name.
  sameAsArtist('Same as the artist', 0.9, offline: true),

  /// The artist's MusicBrainz discography, matched by tracklist.
  discography('MusicBrainz discography', 0.9),

  /// A MusicBrainz recording search by title and artist.
  musicBrainz('MusicBrainz search', 0.6),

  /// AcoustID (Chromaprint) fingerprint match.
  acoustId('AcoustID fingerprint', 0.95),

  /// Discogs release search.
  discogs('Discogs', 0.7),

  /// Last.fm tags.
  lastFm('Last.fm', 0.5);

  const EvidenceSource(this.label, this.reliability, {this.offline = false});

  final String label;

  /// Prior reliability: the chance this kind of source is right when it
  /// says something. A piece of evidence can scale it down (a 60% tracklist
  /// match is not a 100% one) but never above 0.99.
  final double reliability;
  final bool offline;
}

/// One source's claim about one field.
class Evidence {
  const Evidence(this.field, this.value, this.source,
      {this.strength = 1, this.note});

  final Field field;

  /// A String, or an int for year and track number.
  final Object value;
  final EvidenceSource source;

  /// 0–1, multiplies the source's reliability (a weak match, a split vote).
  final double strength;

  /// What to show under "why": "3 of 4 tracks", "folder 'shinedown'".
  final String? note;

  double get reliability =>
      (source.reliability * strength).clamp(0.05, 0.99).toDouble();

  @override
  String toString() =>
      'Evidence(${field.name}=$value from ${source.name} r=${reliability.toStringAsFixed(2)})';
}

/// How many values a field could plausibly take that nobody has mentioned.
/// Larger makes lone claims more convincing; 20 keeps a single filename
/// guess around 60%, which is how it feels in practice.
const int kOpenWorld = 20;

/// One possible value for a field, and everything said for it.
class Belief {
  Belief(this.field, this.value, this.support, this.probability);

  final Field field;
  final Object value;
  final List<Evidence> support;

  /// Posterior probability, 0–1.
  final double probability;

  /// Whether anything that works without a network backs it.
  bool get offline => support.any((e) => e.source.offline);

  Set<EvidenceSource> get sources => {for (final e in support) e.source};

  /// One line per source, strongest first: the "why" under a field.
  List<String> get reasons {
    final s = [...support]..sort((a, b) => b.reliability.compareTo(a.reliability));
    return [
      for (final e in s)
        e.note == null ? e.source.label : '${e.source.label} · ${e.note}'
    ];
  }
}

bool _sameValue(Field f, Object a, Object b) {
  if (a is int || b is int) return a == b;
  final x = a as String, y = b as String;
  // Titles are short and close titles are different songs ("Fake" /
  // "Fade"), so they need a near-exact match; names can be fuzzier.
  if (f == Field.title) return normaliseName(x) == normaliseName(y);
  return sameName(x, y);
}

/// Picks the spelling to show for a group of equal values: the one from the
/// most reliable source, so a tag's "AC/DC" beats a folder's "acdc".
Object _display(List<Evidence> group) {
  var best = group.first;
  for (final e in group) {
    if (e.reliability > best.reliability) best = e;
  }
  return best.value;
}

/// The posterior over values for one field, best first.
List<Belief> combine(Field field, Iterable<Evidence> evidence) {
  final ev = evidence.where((e) => e.field == field).toList();
  if (ev.isEmpty) return const [];

  // Group equal values (fuzzy for names).
  final groups = <List<Evidence>>[];
  for (final e in ev) {
    final g = groups.where((g) => _sameValue(field, g.first.value, e.value));
    if (g.isEmpty) {
      groups.add([e]);
    } else {
      g.first.add(e);
    }
  }

  // A source family speaking twice for the same value (two sibling votes)
  // is not two independent sources: count each source once per value, at
  // its strongest.
  List<Evidence> distinct(List<Evidence> g) {
    final by = <EvidenceSource, Evidence>{};
    for (final e in g) {
      final cur = by[e.source];
      if (cur == null || e.reliability > cur.reliability) by[e.source] = e;
    }
    return by.values.toList();
  }

  final speakers = <EvidenceSource, double>{};
  final perGroup = [for (final g in groups) distinct(g)];
  for (final g in perGroup) {
    for (final e in g) {
      final r = e.reliability;
      if ((speakers[e.source] ?? 0) < r) speakers[e.source] = r;
    }
  }

  const k = kOpenWorld;
  // Log-likelihood of the data under "the true value is the one in group i".
  final logL = <double>[];
  for (var i = 0; i < perGroup.length; i++) {
    var l = 0.0;
    for (var j = 0; j < perGroup.length; j++) {
      for (final e in perGroup[j]) {
        final r = e.reliability;
        l += i == j ? math.log(r) : math.log((1 - r) / (k - 1));
      }
    }
    logL.add(l);
  }
  // …and under "it's some value nobody named" (k − n of those).
  var lOther = 0.0;
  for (final g in perGroup) {
    for (final e in g) {
      lOther += math.log((1 - e.reliability) / (k - 1));
    }
  }
  final unseen = math.max(1, k - perGroup.length);
  final all = [...logL, lOther + math.log(unseen)];
  final top = all.reduce(math.max);
  final z = all.fold(0.0, (s, l) => s + math.exp(l - top));

  final out = <Belief>[
    for (var i = 0; i < groups.length; i++)
      Belief(field, _display(groups[i]), groups[i],
          math.exp(logL[i] - top) / z),
  ];
  out.sort((a, b) => b.probability.compareTo(a.probability));
  return out;
}

/// Beliefs for every field of one track.
class TrackBeliefs {
  TrackBeliefs(this.evidence) {
    for (final f in Field.values) {
      final b = combine(f, evidence);
      if (b.isNotEmpty) byField[f] = b;
    }
  }

  final List<Evidence> evidence;
  final Map<Field, List<Belief>> byField = {};

  Belief? best(Field f) {
    final b = byField[f];
    return (b == null || b.isEmpty) ? null : b.first;
  }

  /// The best values as tags, keeping only those at or above [minimum].
  TagSet asTags({double minimum = 0}) {
    T? pick<T>(Field f) {
      final b = best(f);
      if (b == null || b.probability < minimum) return null;
      return b.value as T;
    }

    return TagSet(
      artist: pick<String>(Field.artist),
      title: pick<String>(Field.title),
      album: pick<String>(Field.album),
      albumArtist: pick<String>(Field.albumArtist),
      year: pick<int>(Field.year),
      trackNumber: pick<int>(Field.trackNumber),
      genre: pick<String>(Field.genre),
    );
  }
}

/// The current tags of a file as evidence.
List<Evidence> evidenceFromTags(TagSet t, EvidenceSource source,
    {double strength = 1, String? note}) {
  final n = t.normalised();
  return [
    if (n.artist != null)
      Evidence(Field.artist, n.artist!, source, strength: strength, note: note),
    if (n.title != null)
      Evidence(Field.title, n.title!, source, strength: strength, note: note),
    if (n.album != null)
      Evidence(Field.album, n.album!, source, strength: strength, note: note),
    if (n.albumArtist != null)
      Evidence(Field.albumArtist, n.albumArtist!, source,
          strength: strength, note: note),
    if (n.year != null)
      Evidence(Field.year, n.year!, source, strength: strength, note: note),
    if (n.trackNumber != null)
      Evidence(Field.trackNumber, n.trackNumber!, source,
          strength: strength, note: note),
    if (n.genre != null)
      Evidence(Field.genre, n.genre!, source, strength: strength, note: note),
  ];
}

Object? fieldOf(TagSet t, Field f) => switch (f) {
      Field.artist => t.artist,
      Field.title => t.title,
      Field.album => t.album,
      Field.albumArtist => t.albumArtist,
      Field.year => t.year,
      Field.trackNumber => t.trackNumber,
      Field.genre => t.genre,
    };

/// [t] with field [f] set to [v] (null clears it).
TagSet withField(TagSet t, Field f, Object? v) => TagSet(
      artist: f == Field.artist ? v as String? : t.artist,
      title: f == Field.title ? v as String? : t.title,
      album: f == Field.album ? v as String? : t.album,
      albumArtist: f == Field.albumArtist ? v as String? : t.albumArtist,
      year: f == Field.year ? v as int? : t.year,
      trackNumber: f == Field.trackNumber ? v as int? : t.trackNumber,
      genre: f == Field.genre ? v as String? : t.genre,
    );

String fieldLabel(Field f) => switch (f) {
      Field.artist => 'Artist',
      Field.title => 'Title',
      Field.album => 'Album',
      Field.albumArtist => 'Album artist',
      Field.year => 'Year',
      Field.trackNumber => 'Track #',
      Field.genre => 'Genre',
    };
