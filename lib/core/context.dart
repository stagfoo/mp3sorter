/// The folder context engine: everything a folder of tracks says about each
/// of them, offline, as evidence with provenance.
///
/// For one directory it works out:
///
///  * what the folder *is* — an album folder ("attention_attention" inside
///    "shinedown"), an artist folder ("shinedown" holding albums, or a flat
///    "wolfmothrr" whose tracks are all by Wolfmother), or a mixed dump
///    (the root's loose files);
///  * which tracks belong together (clusters: same MusicBrainz album id,
///    same cover bytes, same album tag; an album folder is one cluster);
///  * what the other tracks in a cluster agree on (sibling consensus);
///  * what the folder's filenames have in common (a pattern: the same
///    "Artist - " in front of every title means that part is the artist);
///  * what cue sheets, playlists and YouTube descriptions say.
///
/// The output is evidence per track; [TrackBeliefs] turns it into values
/// with a confidence. Nothing here writes or overwrites anything.
library;

import 'assign.dart' show FileFacts;
import 'evidence.dart';
import 'extras.dart';
import 'fuzzy.dart';
import 'guess.dart';
import 'library.dart' show splitPath, dirOf;
import 'sidecars.dart';
import 'tag_io.dart' show TrackInfo;

enum FolderRole {
  /// One album: the folder name is the album; every track is in one cluster.
  album,

  /// An artist's folder: its name is the artist; albums are told apart by
  /// tags and covers.
  artist,

  /// A dump of unrelated tracks (the root's loose files, "0_unsorted").
  mixed,
}

/// What the engine is given for one directory.
class FolderInput {
  FolderInput({
    required this.root,
    required this.dir,
    required this.tracks,
    this.audioDirs = const {},
    this.cueSheets = const [],
    this.playlists = const [],
  });

  /// The folder the user opened.
  final String root;

  /// The directory being described.
  final String dir;

  /// Every audio file in [dir] (not below it).
  final List<TrackInfo> tracks;

  /// Every directory under [root] known to hold audio, for the shape of
  /// the tree (does this folder have album folders under it?).
  final Set<String> audioDirs;

  /// Cue sheets found in [dir], as text.
  final List<String> cueSheets;

  /// Playlist entries from [dir], its parents up to [root], and the root.
  final List<PlaylistEntry> playlists;
}

/// Everything the engine concluded about one directory.
class FolderContext {
  FolderContext({
    required this.dir,
    required this.role,
    required this.roleNote,
    required this.evidence,
    required this.clusters,
    this.folderArtist,
    this.folderAlbum,
    this.files = const [],
    this.albumIds = const {},
    this.consensusArtist,
  });

  /// What matching against a tracklist needs, per track.
  final List<FileFacts> files;

  /// Path → the MusicBrainz album id in its tags, where there is one.
  final Map<String, String> albumIds;

  /// The artist most of the tracks are tagged with (or named as in their
  /// filenames).
  final String? consensusArtist;

  final String dir;
  final FolderRole role;

  /// One line for the card: "Album folder 'attention_attention' in artist
  /// folder 'shinedown'".
  final String roleNote;
  final String? folderArtist;
  final String? folderAlbum;

  /// Path → everything said about that track.
  final Map<String, List<Evidence>> evidence;

  /// Groups of paths that are one album, biggest first. Every path is in
  /// exactly one (possibly alone).
  final List<List<String>> clusters;

  final Map<String, TrackBeliefs> _beliefs = {};

  TrackBeliefs beliefsFor(String path, {List<Evidence> extra = const []}) {
    if (extra.isNotEmpty) {
      return TrackBeliefs([...?evidence[path], ...extra]);
    }
    return _beliefs.putIfAbsent(path, () => TrackBeliefs(evidence[path] ?? const []));
  }

  /// The other tracks on the same album as [path], in this folder.
  List<String> albumMates(String path) {
    for (final c in clusters) {
      if (c.contains(path)) return [for (final p in c) if (p != path) p];
    }
    return const [];
  }
}

String _base(String path) => splitPath(path).$2;

String _stem(String name) {
  final dot = name.lastIndexOf('.');
  return (dot > 0 ? name.substring(0, dot) : name).toLowerCase();
}

/// Disjoint sets, for clustering.
class _Union {
  _Union(int n) : _p = List.generate(n, (i) => i);
  final List<int> _p;
  int find(int i) => _p[i] == i ? i : (_p[i] = find(_p[i]));
  void join(int a, int b) => _p[find(a)] = find(b);
}

/// Most common value among [values] (ints compared exactly), with its count.
(int, int)? _topInt(Iterable<int?> values) {
  final c = <int, int>{};
  for (final v in values) {
    if (v != null) c.update(v, (n) => n + 1, ifAbsent: () => 1);
  }
  if (c.isEmpty) return null;
  final e = c.entries.reduce((a, b) => a.value >= b.value ? a : b);
  return (e.key, e.value);
}

FolderContext buildFolderContext(FolderInput input) {
  final tracks = input.tracks;
  final n = tracks.length;
  final dir = input.dir;
  final isRoot = dir == input.root;
  final paths = [for (final t in tracks) t.path];
  final ev = <String, List<Evidence>>{for (final p in paths) p: []};

  // ---- what each track says on its own -------------------------------
  final names = {for (final t in tracks) t.path: guessFromFilename(_base(t.path))};
  for (final t in tracks) {
    ev[t.path]!.addAll(evidenceFromTags(t.tags, EvidenceSource.currentTag));
  }

  // ---- the shape of the tree --------------------------------------------
  bool inside(String d) => d == input.root || d.startsWith('${input.root}/');
  FolderName parse(String d) => parseFolderName(splitPath(d).$2);
  bool hasAudioBelow(String d) => input.audioDirs.any((a) => a.startsWith('$d/'));
  int audioChildren(String d) => {
        for (final a in input.audioDirs)
          if (a.startsWith('$d/')) a.substring(d.length + 1).split('/').first
      }.length;

  final dirName = splitPath(dir).$2;
  // A "CD 1" folder is one disc of the album folder above it.
  var albumDir = dir;
  var here = parse(dir);
  final disc = here.disc;
  if (disc != null && !isRoot) {
    albumDir = dirOf(dir);
    here = parse(albumDir);
  }
  final albumDirName = splitPath(albumDir).$2;
  // The artist is the nearest named folder above the album, skipping
  // shelves like "Albums" or "Singles & EPs". Above the opened folder only
  // one step, and only a name that isn't storage plumbing.
  String? artistPath;
  FolderName? artistFolder;
  String? shelfGenre = here.genre;
  {
    var up = dirOf(albumDir);
    for (var hop = 0; hop < 3 && up.isNotEmpty; hop++) {
      if (!inside(up) && (hop > 0 || !inside(albumDir))) break;
      final f = parse(up);
      if (f.category) {
        shelfGenre ??= f.genre;
        up = dirOf(up);
        continue;
      }
      if (f.name != null && f.disc == null) {
        artistPath = up;
        artistFolder = f;
      }
      break;
    }
  }

  final tagArtists = clusterNames([for (final t in tracks) t.tags.albumArtist ?? t.tags.artist]);
  final fileArtists = clusterNames([for (final g in names.values) g.artist]);
  final splitCount = names.values.where((g) => g.artist != null).length;
  String? consensusArtist;
  if (tagArtists.isNotEmpty && tagArtists.first.count >= (n * 0.5).ceil()) {
    consensusArtist = tagArtists.first.best;
  } else if (fileArtists.isNotEmpty &&
      fileArtists.first.count >= 2 &&
      fileArtists.first.count >= splitCount * 0.6) {
    consensusArtist = fileArtists.first.best;
  }

  final numbers = [
    for (final t in tracks) t.tags.trackNumber ?? names[t.path]!.trackNumber
  ];
  final numbered = numbers.whereType<int>().toList();
  final albumTags = clusterNames([for (final t in tracks) t.tags.album]);
  final coverCounts = <String, int>{};
  for (final t in tracks) {
    if (t.coverKey != null) coverCounts.update(t.coverKey!, (v) => v + 1, ifAbsent: () => 1);
  }
  final topCover = coverCounts.values.fold(0, (a, b) => a > b ? a : b);
  final albumLike = n >= 2 &&
      ((numbered.length >= n * 0.6 && numbered.toSet().length >= numbered.length * 0.8) ||
          (albumTags.isNotEmpty && albumTags.first.count >= n * 0.6) ||
          topCover >= n * 0.6);

  // ---- what the folder is -----------------------------------------------
  var role = FolderRole.mixed;
  String? fArtist, fAlbum;
  var artistStrength = 0.0, albumStrength = 0.0;
  var note = 'Mixed folder: no album or artist from its name';
  var artistNote = "folder '$dirName'";
  final name = here.name;
  final year = here.year;
  final nameMatchesArtist = name != null && disc == null && sameName(name, consensusArtist);
  final discNote = disc == null ? '' : 'Disc $disc of ';

  if (name != null && here.artist != null && !nameMatchesArtist) {
    role = FolderRole.album;
    fArtist = sameName(here.artist, consensusArtist) ? consensusArtist : here.artist;
    fAlbum = name;
    artistStrength = 0.9;
    albumStrength = 0.9;
    artistNote = "folder '$albumDirName'";
    note = "${discNote}Folder '$albumDirName' names the artist and the album";
  } else if (nameMatchesArtist) {
    role = FolderRole.artist;
    // The tracks' own spelling: "wolfmothrr" is how the folder was typed,
    // Wolfmother is the band.
    fArtist = consensusArtist;
    artistStrength = 1;
    note = "Artist folder '$dirName' (its tracks are by $consensusArtist)";
  } else if (name != null && disc == null && hasAudioBelow(dir) && !(isRoot && isGenericFolder(dirName))) {
    role = FolderRole.artist;
    fArtist = name;
    artistStrength = 0.8;
    note = "Artist folder '$dirName' (it holds album folders)";
  } else if (name != null &&
      artistFolder != null &&
      (audioChildren(artistPath!) >= 2 ||
          albumLike ||
          year != null ||
          disc != null ||
          sameName(artistFolder.name, consensusArtist))) {
    role = FolderRole.album;
    fAlbum = name;
    fArtist = sameName(artistFolder.name, consensusArtist) ? consensusArtist : artistFolder.name;
    albumStrength = 1;
    final sure = audioChildren(artistPath) >= 2 || sameName(artistFolder.name, consensusArtist);
    // "Shinedown/2018 - Attention Attention": a year-led or numbered album
    // folder is clearly an album, so the folder holding it is clearly its
    // artist, even when it is the only album there.
    final shaped = year != null || albumLike || disc != null;
    artistStrength = inside(artistPath)
        ? (sure ? 0.95 : (shaped ? 0.9 : 0.75))
        : (sure ? 0.85 : (shaped ? 0.8 : 0.6));
    artistNote = "folder '${splitPath(artistPath).$2}'";
    note = "${discNote}Album folder '$albumDirName' in artist folder '${splitPath(artistPath).$2}'";
  } else if (name != null && (albumLike || year != null || disc != null)) {
    role = FolderRole.album;
    fAlbum = name;
    albumStrength = year != null ? 0.85 : 0.8;
    note = "${discNote}Album folder '$albumDirName'";
  } else if (name != null && !isGenericFolder(dirName) && n > 0) {
    // A non-generic folder of loose, unnumbered tracks: most often an
    // artist's singles. Said weakly; the discography lookup can confirm.
    role = FolderRole.artist;
    fArtist = name;
    artistStrength = 0.6;
    note = "Folder '$dirName' looks like an artist's (weak)";
  }
  final albumNote = "folder '$albumDirName'";
  if (shelfGenre != null) {
    for (final p in paths) {
      ev[p]!.add(Evidence(Field.genre, shelfGenre, EvidenceSource.folderPath,
          strength: 0.8, note: 'a genre folder'));
    }
  }
  for (final p in paths) {
    if (fArtist != null) {
      ev[p]!.add(Evidence(Field.artist, fArtist, EvidenceSource.folderPath,
          strength: artistStrength, note: artistNote));
      if (role == FolderRole.album) {
        ev[p]!.add(Evidence(Field.albumArtist, fArtist, EvidenceSource.folderPath,
            strength: artistStrength, note: artistNote));
      }
    }
    if (fAlbum != null) {
      ev[p]!.add(Evidence(Field.album, fAlbum, EvidenceSource.folderPath,
          strength: albumStrength, note: albumNote));
    }
    if (year != null && role == FolderRole.album) {
      ev[p]!.add(Evidence(Field.year, year, EvidenceSource.folderPath, note: albumNote));
    }
  }

  // ---- clusters ---------------------------------------------------------
  final u = _Union(n);
  if (role == FolderRole.album) {
    for (var i = 1; i < n; i++) {
      u.join(0, i);
    }
  } else {
    for (var i = 0; i < n; i++) {
      for (var j = i + 1; j < n; j++) {
        final a = tracks[i], b = tracks[j];
        final ida = a.extras[kMbAlbumId], idb = b.extras[kMbAlbumId];
        if ((ida != null && ida == idb) ||
            (a.coverKey != null && a.coverKey == b.coverKey) ||
            (a.tags.album != null && sameName(a.tags.album, b.tags.album))) {
          u.join(i, j);
        }
      }
    }
  }
  final groups = <int, List<String>>{};
  for (var i = 0; i < n; i++) {
    groups.putIfAbsent(u.find(i), () => []).add(paths[i]);
  }
  final clusters = groups.values.toList()..sort((a, b) => b.length.compareTo(a.length));

  // ---- sibling consensus within each cluster ----------------------------
  final info = {for (final t in tracks) t.path: t};
  for (final c in clusters) {
    if (c.length < 2) continue;
    for (final p in c) {
      final others = [for (final q in c) if (q != p) info[q]!];
      for (final f in [Field.album, Field.albumArtist, Field.artist, Field.genre]) {
        final vals = [for (final o in others) fieldOf(o.tags, f) as String?];
        final have = vals.whereType<String>().length;
        if (have == 0) continue;
        final cl = clusterNames(vals);
        final top = cl.first;
        final share = top.count / have;
        // Artists vary on compilations; only a clear majority speaks.
        if (f == Field.artist && share < 0.6) continue;
        ev[p]!.add(Evidence(f, top.best, EvidenceSource.siblingConsensus,
            strength: _consensus(share, top.count, others.length),
            note: '${top.count} of ${others.length} other tracks'));
      }
      // Every track on the album by one artist: that's the album artist.
      final artists = clusterNames([for (final q in c) info[q]!.tags.artist]);
      final withArtist = c.where((q) => info[q]!.tags.artist != null).length;
      if (artists.isNotEmpty && withArtist >= 2 && artists.first.count == withArtist &&
          withArtist >= c.length * 0.8) {
        ev[p]!.add(Evidence(Field.albumArtist, artists.first.best, EvidenceSource.siblingConsensus,
            note: 'every track on the album is by ${artists.first.best}'));
      }
      final y = _topInt([for (final o in others) o.tags.year]);
      if (y != null) {
        final have = others.where((o) => o.tags.year != null).length;
        ev[p]!.add(Evidence(Field.year, y.$1, EvidenceSource.siblingConsensus,
            strength: _consensus(y.$2 / have, y.$2, others.length),
            note: '${y.$2} of ${others.length} other tracks'));
      }
    }
  }

  // ---- in an artist folder, the artist is shared across albums -----------
  if (role == FolderRole.artist && n >= 2) {
    for (final t in tracks) {
      final vals = [
        for (final o in tracks)
          if (o.path != t.path) o.tags.artist
      ];
      final have = vals.whereType<String>().length;
      if (have == 0) continue;
      final top = clusterNames(vals).first;
      final share = top.count / have;
      if (share < 0.6) continue;
      ev[t.path]!.add(Evidence(Field.artist, top.best, EvidenceSource.siblingConsensus,
          strength: share * (top.count >= 2 ? 1 : 0.7),
          note: '${top.count} of ${n - 1} other tracks in the artist folder'));
    }
  }

  // ---- filename pattern across the folder -------------------------------
  final titles = clusterNames([for (final g in names.values) if (g.artist != null) g.title]);
  var pattern = 'none';
  if (splitCount >= 2 && splitCount >= n * 0.6) {
    if (fileArtists.first.count >= 2 && fileArtists.first.count >= splitCount * 0.6) {
      final a = fileArtists.first.best;
      // A constant first part that is the album, not the artist.
      final isAlbum = sameName(a, fAlbum) || (albumTags.isNotEmpty && sameName(a, albumTags.first.best));
      pattern = isAlbum ? 'album - title' : 'artist - title';
    } else if (titles.isNotEmpty && titles.first.count >= 2 && titles.first.count >= splitCount * 0.6) {
      pattern = 'title - artist';
    } else {
      pattern = 'varied';
    }
  }
  final numberedNames = names.values.where((g) => g.trackNumber != null).length;
  final numbersArePattern = n >= 2 && numberedNames >= n * 0.6;
  for (final t in tracks) {
    final g = names[t.path]!;
    final p = t.path;
    final fname = "'${_base(p)}'";
    switch (pattern) {
      case 'artist - title' when g.artist != null:
        ev[p]!.add(Evidence(Field.artist, fileArtists.first.best, EvidenceSource.filenamePattern,
            note: 'every name starts "${fileArtists.first.best} - "'));
        ev[p]!.add(Evidence(Field.title, g.title!, EvidenceSource.filenamePattern, note: fname));
      case 'album - title' when g.artist != null:
        ev[p]!.add(Evidence(Field.album, g.artist!, EvidenceSource.filenamePattern,
            note: 'every name starts with the album'));
        ev[p]!.add(Evidence(Field.title, g.title!, EvidenceSource.filenamePattern, note: fname));
      case 'title - artist' when g.artist != null:
        ev[p]!.add(Evidence(Field.artist, titles.first.best, EvidenceSource.filenamePattern,
            note: 'every name ends " - ${titles.first.best}"'));
        ev[p]!.add(Evidence(Field.title, g.artist!, EvidenceSource.filenamePattern, note: fname));
      default:
        if (g.artist != null) {
          ev[p]!.add(Evidence(Field.artist, g.artist!, EvidenceSource.filename, note: fname));
        }
        if (g.title != null) {
          ev[p]!.add(Evidence(Field.title, g.title!, EvidenceSource.filename, note: fname));
        }
    }
    if (g.trackNumber != null) {
      ev[p]!.add(Evidence(Field.trackNumber, g.trackNumber!,
          numbersArePattern ? EvidenceSource.filenamePattern : EvidenceSource.filename,
          note: numbersArePattern ? 'the folder\'s names are numbered' : fname));
    }
  }

  // ---- cue sheets -------------------------------------------------------
  for (final text in input.cueSheets) {
    final cue = parseCue(text);
    final byFile = <String, CueTrack>{
      for (final ct in cue.tracks)
        if (ct.file != null) _stem(splitPath(ct.file!.replaceAll('\\', '/')).$2): ct
    };
    final perFile = cue.tracks.map((t) => t.file).toSet().length > 1;
    for (final t in tracks) {
      final p = t.path;
      CueTrack? ct = byFile[_stem(_base(p))];
      if (ct == null && !perFile && cue.tracks.length == n) {
        // One image split into files: match by the file's track number.
        final num = t.tags.trackNumber ?? names[p]!.trackNumber;
        ct = cue.tracks.where((x) => x.number == num).firstOrNull;
      }
      // A sheet speaks only for the files it lists; a stray download in
      // the same folder isn't on that album.
      if (ct == null) continue;
      if (cue.title != null) ev[p]!.add(Evidence(Field.album, cue.title!, EvidenceSource.cueSheet));
      if (cue.performer != null) {
        ev[p]!.add(Evidence(Field.albumArtist, cue.performer!, EvidenceSource.cueSheet));
      }
      if (cue.year != null) ev[p]!.add(Evidence(Field.year, cue.year!, EvidenceSource.cueSheet));
      if (cue.genre != null) ev[p]!.add(Evidence(Field.genre, cue.genre!, EvidenceSource.cueSheet));
      {
        if (ct.title != null) ev[p]!.add(Evidence(Field.title, ct.title!, EvidenceSource.cueSheet));
        final perf = ct.performer ?? cue.performer;
        if (perf != null) ev[p]!.add(Evidence(Field.artist, perf, EvidenceSource.cueSheet));
        ev[p]!.add(Evidence(Field.trackNumber, ct.number, EvidenceSource.cueSheet));
      }
    }
  }

  // ---- playlists --------------------------------------------------------
  if (input.playlists.isNotEmpty) {
    final byName = <String, PlaylistEntry>{};
    for (final e in input.playlists) {
      if (e.title == null) continue;
      byName.putIfAbsent(e.fileName.toLowerCase(), () => e);
    }
    for (final t in tracks) {
      final e = byName[_base(t.path).toLowerCase()];
      if (e == null) continue;
      final d = t.durationSeconds;
      final s = e.seconds;
      final strength = (d == null || s == null) ? 0.8 : ((d - s).abs() <= 3 ? 1.0 : 0.4);
      if (e.artist != null) {
        ev[t.path]!.add(Evidence(Field.artist, e.artist!, EvidenceSource.playlist, strength: strength));
      }
      ev[t.path]!.add(Evidence(Field.title, e.title!, EvidenceSource.playlist, strength: strength));
    }
  }

  // ---- YouTube's description --------------------------------------------
  for (final t in tracks) {
    final text = t.extras[kDescription] ?? t.extras[kComment];
    if (text == null) continue;
    final d = parseVideoDescription(text);
    if (d == null) continue;
    final p = t.path;
    if (d.title != null) ev[p]!.add(Evidence(Field.title, d.title!, EvidenceSource.videoDescription));
    if (d.artists.isNotEmpty) {
      ev[p]!.add(Evidence(Field.artist, d.artists.first, EvidenceSource.videoDescription));
    }
    if (d.album != null) ev[p]!.add(Evidence(Field.album, d.album!, EvidenceSource.videoDescription));
    if (d.year != null) ev[p]!.add(Evidence(Field.year, d.year!, EvidenceSource.videoDescription));
  }

  return FolderContext(
    dir: dir,
    role: role,
    roleNote: note,
    evidence: ev,
    clusters: clusters,
    folderArtist: fArtist,
    folderAlbum: fAlbum,
    consensusArtist: consensusArtist,
    files: [
      for (final t in tracks)
        FileFacts(
          path: t.path,
          title: t.tags.title ?? names[t.path]!.title,
          seconds: t.durationSeconds,
          trackNumber: t.tags.trackNumber ?? names[t.path]!.trackNumber,
        )
    ],
    albumIds: {
      for (final t in tracks)
        if (t.extras[kMbAlbumId] != null) t.path: t.extras[kMbAlbumId]!
    },
  );
}

/// How much the other tracks' agreement counts: the share of the tagged
/// ones that agree, weighed by how many of all the others carry the tag
/// at all, so one stray tag among six untagged tracks can't outvote the
/// folder name.
double _consensus(double share, int agree, int others) {
  final coverage = others == 0 ? 0.0 : agree / others;
  // Two or more agreeing tracks are a real signal even in a half-tagged
  // folder; a lone tag is weak unless it's most of the folder.
  return agree >= 2 ? share * (0.75 + 0.25 * coverage) : share * 0.5 * (0.4 + 0.6 * coverage);
}
