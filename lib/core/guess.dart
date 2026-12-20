/// Guessing tags from a file's name and the folders it sits in.
///
/// The offline half of the suggestions: always available, no network, and
/// often right for collections ripped or downloaded with sensible names.
/// Pure string work, tested against real names from a real collection.
library;

import 'tags.dart';

/// Folder names that say nothing about the music in them.
const Set<String> _genericFolders = {
  'music',
  'musik',
  'audio',
  'mp3',
  'mp3s',
  'flac',
  'songs',
  'downloads',
  'download',
  'sorted',
  '_sorted',
  'unsorted',
  '0_unsorted',
  'other',
  'misc',
  'new folder',
  'unknown',
  'unknown album',
  'unknown artist',
  'various',
  'various artists',
  'various_artists',
  'albums',
  'singles',
  'eps',
};

final RegExp _discTrackPrefix = RegExp(r'^(\d{1,2})[-.](\d{1,3})[\s._-]+');
final RegExp _trackPrefix = RegExp(r'^(\d{1,3})(?:\s*[-._)]\s*|\s+)');
final RegExp _noise = RegExp(
  r'[\[(][^\])]*(official|video|audio|lyrics?|lyric video|visuali[sz]er|hd|hq|4k|mv|m/v|cbr|kbps)[^\])]*[\])]'
  r'|\b(official (music )?video|official audio|lyric video|cbr \d+k|\d{2,3} ?kbps)\b',
  caseSensitive: false,
);
final RegExp _yearBracket = RegExp(r'^[\[(]((?:19|20)\d\d)[\])]\s*');
final RegExp _yearLead = RegExp(r'^((?:19|20)\d\d)[\s_-]+');
final RegExp _trailingId = RegExp(r'[\s_-]+\d{5,}$');
// yt-dlp's default name ends in the video id: "Woman [atqUZe2bjWE]".
final RegExp _videoId = RegExp(r'\s*\[[A-Za-z0-9_-]{11}\]$');
final RegExp _spaces = RegExp(r'\s+');

/// Removes a trailing YouTube id ("Woman [atqUZe2bjWE]"). Only ids that
/// look like ids — with a digit, or both cases — so "[Instrumental]"-like
/// words of the same length are left alone.
String stripVideoId(String s) {
  final m = _videoId.firstMatch(s);
  if (m == null) return s;
  final id = m.group(0)!.trim();
  final looksLikeId = RegExp(r'\d').hasMatch(id) ||
      (RegExp(r'[a-z]').hasMatch(id) && RegExp(r'[A-Z]').hasMatch(id.substring(2)));
  return looksLikeId ? s.substring(0, m.start) : s;
}

/// Turns `snake_case` and `kebab-case` names into words.
///
/// Underscores always become spaces: nobody's artist is really called
/// `blue_oyster_cult`. Hyphens become spaces only when the name has no spaces
/// at all and is clearly hyphen-joined words (`norman-fucking-rockwell`);
/// otherwise a hyphen may be the artist–title separator and is left for
/// [splitArtistTitle].
String humanise(String raw) {
  var s = raw.replaceAll('_', ' ');
  s = s.replaceAll(_spaces, ' ').trim();
  return s;
}

/// Capitalises words in an all-lowercase name. Mixed case is left exactly as
/// it is — `AC/DC`, `deadmau5` with a capital-free brand, or `iPhone` are
/// the owner's spelling, not ours to fix.
String titleCaseIfLower(String s) {
  if (s != s.toLowerCase()) return s;
  return s
      .split(' ')
      .map((w) => w.isEmpty ? w : w[0].toUpperCase() + w.substring(1))
      .join(' ');
}

String _stripNoise(String s) =>
    s.replaceAll(_noise, ' ').replaceAll(_spaces, ' ').trim();

/// Splits `Artist - Title`. Returns null when there is no separator.
///
/// ` - ` (spaced) is trusted first. A bare `-` is only used when the name had
/// underscores for spaces and no spaced dash — the `shinedown-if_you_only_knew`
/// shape — because in a normal name a bare hyphen is far more often part of a
/// word (`Jay-Z`, `Re-Education`).
(String, String)? splitArtistTitle(String name, {required bool wasSnake}) {
  final spaced = name.indexOf(' - ');
  if (spaced > 0) {
    final a = name.substring(0, spaced).trim();
    final t = name.substring(spaced + 3).trim();
    if (a.isNotEmpty && t.isNotEmpty) return (a, t);
  }
  if (wasSnake) {
    final bare = name.indexOf('-');
    if (bare > 0 && bare < name.length - 1) {
      final a = name.substring(0, bare).trim();
      final t = name.substring(bare + 1).trim();
      if (a.isNotEmpty && t.isNotEmpty) return (a, t);
    }
  }
  return null;
}

/// What a filename says.
class FilenameGuess {
  const FilenameGuess({this.artist, this.title, this.trackNumber, this.disc});
  final String? artist;
  final String? title;
  final int? trackNumber;
  final int? disc;
}

/// Reads artist, title and track number out of a file's base name.
FilenameGuess guessFromFilename(String fileName) {
  var base = fileName;
  // Syncthing's conflict copies and doubled extensions: "a.sync-conflict-
  // 20230313-084918-BMWCZ7F.mp3", "a.mp3.mp3".
  base = base.replaceAll(RegExp(r'\.sync-conflict-\d{8}-\d{6}-[A-Z0-9]+', caseSensitive: false), '');
  while (true) {
    final dot = base.lastIndexOf('.');
    if (dot <= 0) break;
    final ext = base.substring(dot).toLowerCase();
    if (!RegExp(r'^\.(mp3|flac|m4a|ogg|opus|wav|aac|mp4)$').hasMatch(ext)) break;
    base = base.substring(0, dot);
  }

  final wasSnake = base.contains('_') && !base.contains(' ');

  int? track;
  int? disc;
  final dt = _discTrackPrefix.firstMatch(base);
  if (dt != null) {
    disc = int.tryParse(dt.group(1)!);
    track = int.tryParse(dt.group(2)!);
    base = base.substring(dt.end);
  } else {
    final t = _trackPrefix.firstMatch(base);
    // A name that is *only* a number ("24.mp3") is a track number with no
    // title, not a title of "24" — but it is also not worth guessing from.
    if (t != null && t.end < base.length) {
      track = int.tryParse(t.group(1)!);
      base = base.substring(t.end);
    }
  }

  base = stripVideoId(base);
  // Download sites append long ids: "gift_of_apollo_1413759668822".
  base = base.replaceAll(RegExp(r'[\s_-]+\d{7,}$'), '');
  base = humanise(base);
  base = _stripNoise(base);

  String? artist;
  String title = base;
  final split = splitArtistTitle(base, wasSnake: wasSnake);
  if (split != null) {
    artist = split.$1;
    title = split.$2;
  }

  // "60-linkin_park-grr_(1999_demo)": after the track number is taken, a
  // snake name can still carry the artist as its first dash field. Handled by
  // splitArtistTitle above; what is left here is casing.
  // An all-lowercase name ("devil.mp3") was typed in a hurry, not styled.
  if (wasSnake || base == base.toLowerCase()) {
    if (artist != null) artist = titleCaseIfLower(artist);
    title = titleCaseIfLower(title);
  }

  return FilenameGuess(
    artist: (artist == null || artist.isEmpty) ? null : artist,
    title: title.isEmpty ? null : title,
    trackNumber: track,
    disc: disc,
  );
}

/// What the folders say.
class FolderGuess {
  const FolderGuess({this.artist, this.album, this.year});
  final String? artist;
  final String? album;
  final int? year;
}

bool _isGeneric(String name) =>
    _genericFolders.contains(name.toLowerCase().trim());

/// Folder names that say nothing about the music (Music, Downloads, an SD
/// card's volume id…).
bool isGenericFolder(String name) {
  final n = name.toLowerCase().trim();
  return _isGeneric(n) ||
      const {'storage', 'emulated', 'sdcard', 'self', 'primary', 'media', 'home', 'run', 'mnt', 'users', ''}
          .contains(n) ||
      RegExp(r'^\d+$').hasMatch(n) ||
      RegExp(r'^[0-9a-f]{4}-[0-9a-f]{4}$', caseSensitive: false).hasMatch(n);
}

/// Cleans one folder name into an album or artist name, pulling out a year
/// when it leads (`[2005] Wolfmother`, `2019_norman-fucking-rockwell_218434`).
(String?, int?) cleanFolderName(String raw) {
  var s = raw.trim();
  if (_isGeneric(s)) return (null, null);
  int? year;
  final yb = _yearBracket.firstMatch(s);
  if (yb != null) {
    year = int.parse(yb.group(1)!);
    s = s.substring(yb.end);
  } else {
    final yl = _yearLead.firstMatch(s);
    if (yl != null) {
      year = int.parse(yl.group(1)!);
      s = s.substring(yl.end);
    }
  }
  s = s.replaceAll(_trailingId, '');
  final wasSnakeOrKebab = !s.contains(' ') && (s.contains('_') || s.contains('-'));
  s = s.replaceAll('_', ' ');
  if (wasSnakeOrKebab) s = s.replaceAll('-', ' ');
  s = s.replaceAll(_spaces, ' ').trim();
  if (wasSnakeOrKebab) s = titleCaseIfLower(s);
  return (s.isEmpty || _isGeneric(s) ? null : s, year);
}

/// What one folder's name says.
class FolderName {
  const FolderName({this.name, this.artist, this.year, this.disc, this.category = false, this.genre});

  /// For a genre shelf ("lofi", "jazz"): the genre it names.
  final String? genre;

  /// The album (or artist) part, cleaned. Null for generic folders.
  final String? name;

  /// An artist named in the folder itself: "Artist - Album",
  /// "bliss_n_eso-2013-circus_in_the_sky".
  final String? artist;
  final int? year;

  /// "CD 1", "Disc 2": the folder is one disc of the album above it.
  final int? disc;

  /// "Albums", "Singles & EPs", "Live": a shelf inside an artist folder,
  /// neither the artist nor an album.
  final bool category;
}

final RegExp _discFolder = RegExp(r'^(?:cd|disc|disk|dvd)\s*0*(\d{1,2})\b', caseSensitive: false);
final RegExp _formatNoise = RegExp(
  r'\b(?:\d{3}\s?kbps|\d{3}k|vbr(?:\s*\d{2,3}(?:\s*-\s*\d{2,3})?)?|cbr|v0|v2|mp3|flac|aac|ogg|web|lossless|\d?cd|320|256|192|128)\b',
  caseSensitive: false,
);
final RegExp _artistYearAlbum =
    RegExp(r'^(.+?)[\s_]*-[\s_]*((?:19|20)\d\d)[\s_]*-[\s_]*(.+)$');
final RegExp _yearTail =
    RegExp(r'[\s_(\[-]+((?:19|20)\d\d)(?:[\s-]+(?:(?:19|20)\d\d|\d\d))?[\s_)\]]*$');
// A year with at most one word after it (a release group's tag: "… 2019 Hunter").
final RegExp _yearNearEnd = RegExp(r'\s((?:19|20)\d\d)(?:\s+\S+)?$');
/// Genre shelves: not an artist, but they do say the genre.
const Map<String, String> kGenreFolders = {
  'lofi': 'Lo-fi', 'lo fi': 'Lo-fi', 'chillhop': 'Chillhop', 'jazz': 'Jazz', 'rock': 'Rock',
  'pop': 'Pop', 'jpop': 'J-Pop', 'j pop': 'J-Pop', 'kpop': 'K-Pop', 'k pop': 'K-Pop',
  'classical': 'Classical', 'metal': 'Metal', 'hip hop': 'Hip Hop', 'hiphop': 'Hip Hop',
  'rap': 'Hip Hop', 'electronic': 'Electronic', 'edm': 'Electronic', 'ambient': 'Ambient',
  'soundtrack': 'Soundtrack', 'soundtracks': 'Soundtrack', 'ost': 'Soundtrack',
  'anime': 'Anime', 'vgm': 'Video Game Music', 'game music': 'Video Game Music',
  'city pop': 'City Pop', 'citypop': 'City Pop', 'folk': 'Folk', 'country': 'Country',
  'blues': 'Blues', 'punk': 'Punk', 'indie': 'Indie', 'reggae': 'Reggae', 'soul': 'Soul',
  'funk': 'Funk', 'disco': 'Disco', 'synthwave': 'Synthwave', 'vaporwave': 'Vaporwave',
};

const Set<String> _categories = {
  'albums', 'album', 'singles', 'single', 'eps', 'ep', 'singles eps', 'singles ep s',
  'singles and eps', 'compilations', 'compilation', 'live', 'bootlegs', 'demos', 'misc',
  'other', 'extras', 'bonus', 'remixes', 'soundtracks', 'collaborations', 'b sides',
};

String _words(String s) {
  final snake = !s.contains(' ') && (s.contains('_') || s.contains('-'));
  var w = s.replaceAll('_', ' ');
  if (snake) w = w.replaceAll('-', ' ');
  w = w.replaceAll(_spaces, ' ').trim();
  return w;
}

/// Strips release-group noise: bitrates, formats, "2CD", a stray trailing
/// letter or underscore ("CD_1_L_", "zomg_").
String _denoise(String s) {
  var w = s.replaceAll(_formatNoise, ' ');
  w = w.replaceAll(RegExp(r'[\[(]\s*[\])]'), ' ');
  w = w.replaceAll(_spaces, ' ').trim();
  // A lone trailing letter left by a scene tag ("Babel L").
  w = w.replaceAll(RegExp(r'\s+[A-Za-z]$'), '');
  return w.replaceAll(RegExp(r'[\s_-]+$'), '').trim();
}

/// Reads a folder name for the context engine: generic, category or disc
/// folders, "Artist - Album", "artist-2013-album", leading or trailing
/// years, download ids and format noise.
FolderName parseFolderName(String raw) {
  var s = raw.trim();
  final plain = _words(s).toLowerCase().replaceAll(RegExp(r'[^a-z0-9 ]'), ' ').replaceAll(_spaces, ' ').trim();
  if (_categories.contains(plain)) return const FolderName(category: true);
  final genre = kGenreFolders[plain];
  if (genre != null) return FolderName(category: true, genre: genre);
  if (isGenericFolder(s)) return const FolderName();
  final disc = _discFolder.firstMatch(_words(s));
  if (disc != null) return FolderName(disc: int.parse(disc.group(1)!));

  String? artist;
  int? year;
  final ay = _artistYearAlbum.firstMatch(s);
  if (ay != null) {
    artist = ay.group(1);
    year = int.parse(ay.group(2)!);
    s = ay.group(3)!;
  } else if (s.contains(' - ')) {
    final i = s.indexOf(' - ');
    final left = s.substring(0, i).trim();
    final y = RegExp(r'^[(\[]?((?:19|20)\d\d)[)\]]?$').firstMatch(left);
    if (y != null) {
      // "2018 - Attention Attention": a year, not an artist called 2018.
      year = int.parse(y.group(1)!);
    } else {
      artist = left;
    }
    s = s.substring(i + 3);
  } else if (!s.contains(' ') && s.contains('_')) {
    final lead = _yearLead.firstMatch(s);
    if (lead != null) {
      year = int.parse(lead.group(1)!);
      s = s.substring(lead.end);
    }
    // snake_case "artist-album": split on a bare hyphen only when both
    // sides are snake words, so "planet-zero" stays one album.
    final i = s.indexOf('-');
    final letters = RegExp(r'[A-Za-z]');
    if (i > 0 &&
        i < s.length - 1 &&
        letters.hasMatch(s[i - 1]) &&
        letters.hasMatch(s[i + 1]) &&
        s.substring(0, i).contains('_') &&
        s.substring(i + 1).contains('_')) {
      artist = s.substring(0, i);
      s = s.substring(i + 1);
    }
  }
  final (name, lead) = cleanFolderName(s);
  year ??= lead;
  var n = name == null ? null : _denoise(name);
  if (n != null) {
    final y = _yearTail.firstMatch(n) ?? _yearNearEnd.firstMatch(n);
    if (y != null && y.start > 0) {
      year ??= int.parse(y.group(1)!);
      n = n.substring(0, y.start).trim();
    }
    n = _denoise(n);
    n = titleCaseIfLower(n);
    if (n.isEmpty || isGenericFolder(n)) n = null;
  }
  String? a;
  if (artist != null) {
    final (an, _) = cleanFolderName(artist);
    a = an == null ? null : titleCaseIfLower(_denoise(an));
    if (a != null && a.isEmpty) a = null;
  }
  return FolderName(name: n, artist: a, year: year);
}

/// Reads album and artist from the two folders above a file, stopping at
/// [root] — the folder the user picked, which is a container, not an album.
FolderGuess guessFromFolders(String filePath, String root) {
  final sep = filePath.contains('\\') ? '\\' : '/';
  var rel = filePath;
  final normRoot = root.endsWith(sep) ? root : '$root$sep';
  if (filePath.startsWith(normRoot)) rel = filePath.substring(normRoot.length);
  final parts = rel.split(sep)..removeLast(); // drop the file name
  if (parts.isEmpty) return const FolderGuess();

  final parent = parts.last;
  if (_isGeneric(parent)) return const FolderGuess();
  final (album, year) = cleanFolderName(parent);

  String? artist;
  if (parts.length >= 2) {
    final (a, _) = cleanFolderName(parts[parts.length - 2]);
    artist = a;
  }
  return FolderGuess(artist: artist, album: album, year: year);
}

/// The offline candidates for one file: what its name says, and what its
/// folders add to that.
List<Candidate> offlineCandidates({
  required String filePath,
  required String root,
}) {
  final name = filePath.split(RegExp(r'[\\/]')).last;
  final f = guessFromFilename(name);
  final d = guessFromFolders(filePath, root);

  final out = <Candidate>[];
  final fromName = TagSet(
    artist: f.artist,
    title: f.title,
    trackNumber: f.trackNumber,
  );
  if (!fromName.normalised().isEmpty) {
    out.add(Candidate(
      label: 'From filename',
      source: CandidateSource.filename,
      tags: fromName,
      score: 20,
    ));
  }
  if (d.album != null || d.artist != null) {
    out.add(Candidate(
      label: 'From folders',
      source: CandidateSource.folder,
      tags: TagSet(
        artist: f.artist ?? d.artist,
        title: f.title,
        album: d.album,
        albumArtist: d.artist,
        year: d.year,
        trackNumber: f.trackNumber,
      ),
      score: 30,
    ));
  }
  return out;
}
