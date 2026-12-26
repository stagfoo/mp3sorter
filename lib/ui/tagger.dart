/// The state behind the swipe screen: the queue, the card being worked on,
/// its suggestions, the player, and the write/undo plumbing.
///
/// Kept thin on purpose — every decision that can be made without a device
/// (what changed, what a batch touches, how a filename reads) lives in
/// `lib/core` and is tested there. This class sequences those calls.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';

import '../core/acoustid.dart';
import '../core/artist_art.dart';
import '../core/assign.dart';
import '../core/batch.dart';
import '../core/chromaprint.dart';
import '../core/context.dart';
import '../core/discogs.dart';
import '../core/discography.dart';
import '../core/discography_tree.dart';
import '../core/evidence.dart';
import '../core/folder_loader.dart';
import '../core/fuzzy.dart';
import '../core/guess.dart';
import '../core/lastfm.dart';
import '../core/library.dart';
import '../core/musicbrainz.dart';
import '../core/scan_cache.dart';
import '../core/net.dart';
import '../core/store.dart';
import '../core/tag_io.dart';
import '../core/tags.dart';

// Background work goes through these top-level functions rather than
// closures inside [Tagger]'s methods. A closure handed to Isolate.run carries
// its whole enclosing context, and a context that holds `this` drags the
// AudioPlayer along — which cannot cross an isolate boundary, and fails at
// runtime, not at compile time.
Future<int> _cleanTemps(String root) =>
    Isolate.run(() => cleanStaleTemps(root));
Future<TrackInfo> _readTrack(String path) =>
    Isolate.run(() => readTrackInfo(path));
Future<WriteResult> _writeTrack(String path, TagSet tags, CoverImage? cover) =>
    Isolate.run(() => writeTagsAtomic(path, tags, cover: cover));
const _decode = MethodChannel('mp3sorter/decode');

/// Resample, fingerprint and compress, off the UI thread.
Future<String> _fingerprintPcm(Uint8List pcm, int rate) => Isolate.run(() {
  final samples = pcm.buffer.asInt16List(
    pcm.offsetInBytes,
    pcm.lengthInBytes ~/ 2,
  );
  return compressFingerprint(fingerprint(resampleTo11025(samples, rate)));
});

Future<FolderContext> _loadContext(FolderJob job) =>
    Isolate.run(() => loadFolderContext(job));
Future<Map<String, String?>> _signatures(List<String> dirs) =>
    Isolate.run(() => folderSignatures(dirs));
Future<List<TrackInfo>> _readTracks(List<String> paths) => Isolate.run(
  () => [for (final p in paths) readTrackInfo(p, withCover: false)],
);
Future<WriteResult> _undoTrack(
  String path,
  Uint8List? block,
  TagSet before,
  int covers,
) => Isolate.run(
  () => undoWrite(
    path,
    originalTagBlock: block,
    before: before,
    coversBefore: covers,
  ),
);

/// Where the cover on a card came from.
enum CoverSource { embedded, folder, coverArtArchive }

/// Everything known about one card.
class CardData {
  CardData(this.path);

  final String path;
  TrackInfo? info;
  List<Candidate> offline = const [];
  List<Candidate> online = const [];
  List<Candidate> genres = const [];
  LookupStatus? lookup;
  bool lookingUp = false;

  /// What will be written if the card is accepted.
  TagSet draft = TagSet.empty;

  /// The chip last tapped, for highlighting.
  Candidate? chosen;

  CoverImage? cover;
  CoverSource? coverSource;
  bool fetchingCover = false;

  /// What everything known says about each field, with provenance.
  TrackBeliefs? beliefs;

  /// Fields filled from [beliefs] because the file had nothing there.
  Map<Field, Belief> suggested = {};

  /// Fields the file has where the evidence points elsewhere, strongly.
  /// Offered on the card; never applied by themselves.
  Map<Field, Belief> conflicts = {};

  /// Fields the person typed or picked a chip for: suggestions leave these
  /// alone from then on.
  final Set<Field> touched = {};

  /// What the fingerprint said, once asked (AcoustID, opt-in).
  List<Evidence> acoustic = const [];

  /// null: not tried; otherwise how the fingerprint lookup went.
  LookupStatus? fingerprintStatus;
  bool fingerprinting = false;

  bool get loaded => info != null;

  List<Candidate> get candidates {
    final b = beliefs;
    final guess = b?.asTags(minimum: 0.5);
    final sure = b == null ? 0.0 : _overall(b);
    return dedupeCandidates([
      if (info != null && !info!.tags.isEmpty)
        Candidate(
          label: 'As tagged',
          source: CandidateSource.current,
          tags: info!.tags,
        ),
      if (guess != null && !guess.isEmpty)
        Candidate(
          label: 'Best guess · ${(sure * 100).round()}%',
          source: CandidateSource.folder,
          tags: guess,
          score: 100,
        ),
      ...online,
      ...offline,
    ]);
  }

  /// The file will gain a cover it does not have.
  bool get addsCover => cover != null && coverSource != CoverSource.embedded;
}

/// The mean confidence over the fields a guess fills, for its chip.
double _overall(TrackBeliefs b) {
  final ps = [
    for (final f in Field.values)
      if (b.best(f) != null && b.best(f)!.probability >= 0.5)
        b.best(f)!.probability,
  ];
  return ps.isEmpty ? 0 : ps.reduce((a, c) => a + c) / ps.length;
}

/// A track's album as matched against a discography.
class AlbumMatchState {
  AlbumMatchState(this.paths);
  final List<String> paths;
  AlbumMatch? match;
  bool running = false;
  LookupStatus? status;
}

/// One artist on the library screen.
class LibraryArtist {
  LibraryArtist(this.name);

  /// The commonest spelling among its tracks.
  String name;
  final List<String> paths = [];

  /// Added by hand on the library, not found in the folder's tags.
  bool added = false;
}

class Tagger extends ChangeNotifier {
  Tagger({
    required this.appDir,
    required this.settings,
    required this.journal,
    required this.root,
    required this.session,
    required this.queue,
    Fetcher? fetcher,
  }) : _fetch = fetcher ?? httpFetcher() {
    final cache = LookupCache(File('${appDir.path}/lookup_cache.json'));
    // One pacer for everything that talks to musicbrainz.org: the limit is
    // per client, not per kind of request.
    final mbPacer = Pacer();
    _mb = MusicBrainzLookup(
      JsonClient(fetch: _fetch, cache: cache, pacer: mbPacer),
    );
    _disco = Discography(
      fetch: _fetch,
      cache: LookupCache(
        File('${appDir.path}/discography_cache.json'),
        maxEntries: 3000,
      ),
      pacer: mbPacer,
    );
    // The same cache, never fetching: for drawing trees from what's kept
    // without flipping [_disco] to cache-only under a running prep.
    _discoCached = Discography(fetch: _fetch, cache: _disco.cache, pacer: mbPacer)..cacheOnly = true;
    audioDirs = {for (final p in queue) dirOf(p)};
    _lastFm = JsonClient(
      fetch: _fetch,
      cache: cache,
      pacer: Pacer(interval: const Duration(milliseconds: 250)),
    );
    _cache = cache;
  }

  final Directory appDir;
  final Settings settings;
  final Journal journal;
  final String root;
  final Session session;

  /// Every audio file under [root], in order. Never shrinks during a session;
  /// done tracks are skipped over by [index] instead.
  final List<String> queue;

  final Fetcher _fetch;
  late final MusicBrainzLookup _mb;
  late final Discography _disco;
  late final Discography _discoCached;
  DiscogsLookup? _discogs;
  late final Set<String> audioDirs;
  final Map<String, FolderContext> _contexts = {};
  final Map<String, Future<FolderContext>> _contextJobs = {};

  /// Keyed by the first path of the album's cluster.
  final Map<String, AlbumMatchState> _albums = {};
  late final JsonClient _lastFm;
  late final LookupCache _cache;
  final Pacer _coverPacer = Pacer(interval: const Duration(milliseconds: 500));

  final AudioPlayer player = AudioPlayer();
  final Map<String, CardData> _cards = {};

  int index = 0;
  bool busy = false;

  /// While a swipe-up batch writes: (tracks done, tracks in all).
  (int, int)? batchProgress;
  String? message;
  bool offline = false;

  /// Increments whenever the visible card changes, so the screen can reset
  /// its drag state and the editor fields.
  int cardEpoch = 0;

  static Future<Tagger> open({
    required Directory appDir,
    required Settings settings,
    required Journal journal,
    required String root,
  }) async {
    // A write killed mid-way leaves only a stale hidden copy (the original
    // is never touched until the final rename); tidy those away.
    await _cleanTemps(root);
    final session = await Session.load(appDir, root);
    final queue = await scanFolder(root, recursive: settings.includeSubfolders);
    // Folders outside this one that were assigned to an album before.
    final have = queue.toSet();
    for (final d in settings.extraFolders[root] ?? const <String>[]) {
      if (!Directory(d).existsSync()) continue;
      for (final p in await scanFolder(d, recursive: false)) {
        if (have.add(p)) queue.add(p);
      }
    }
    final t = Tagger(
      appDir: appDir,
      settings: settings,
      journal: journal,
      root: root,
      session: session,
      queue: queue,
    );
    t.index = t._nextPending(0) ?? queue.length;
    return t;
  }

  // ---- queue -------------------------------------------------------------

  bool get finished => index >= queue.length;
  String? get currentPath => finished ? null : queue[index];
  CardData? get current => currentPath == null ? null : card(currentPath!);

  int get doneCount =>
      queue.where((p) => session.of(p) == TrackStatus.accepted).length;
  int get skippedCount =>
      queue.where((p) => session.of(p) == TrackStatus.skipped).length;
  int get pendingCount => queue.where(_inQueue).length;

  /// When set, the swipe queue holds only the tracks it accepts (the
  /// leftovers the tree couldn't place); null = every pending track.
  bool Function(String path)? only;

  /// Tracks in the swipe queue, done or not: all of them, or the focus's.
  int get queueTotal => only == null ? queue.length : queue.where(only!).length;

  bool _inQueue(String p) => session.isPending(p) && (only?.call(p) ?? true);

  /// Narrows (or with null, widens) the swipe queue and goes to its first
  /// track. The swipe screen's start() shows it.
  void focus(bool Function(String path)? keep) {
    only = keep;
    index = _nextPending(0) ?? queue.length;
  }

  CardData card(String path) => _cards.putIfAbsent(path, () => CardData(path));

  int? _nextPending(int from) {
    for (var i = from; i < queue.length; i++) {
      if (_inQueue(queue[i])) return i;
    }
    return null;
  }

  int? _prevPending(int before) {
    for (var i = before - 1; i >= 0; i--) {
      if (_inQueue(queue[i])) return i;
    }
    return null;
  }

  /// The pending tracks either side of the current one, for the peeking
  /// cards in the carousel.
  String? get previousPath {
    final i = _prevPending(index);
    return i == null ? null : queue[i];
  }

  String? get nextPath {
    final i = _nextPending(index + 1);
    return i == null ? null : queue[i];
  }

  /// Tracks a swipe-up would apply the album to: the rest of the current
  /// card's album, in its folder. Empty until the folder has been read, so a
  /// batch can never reach past the album.
  List<int> get batchIndexes {
    final path = currentPath;
    if (path == null) return const [];
    final ctx = _contexts[dirOf(path)];
    if (ctx == null) return const [];
    final mates = ctx.albumMates(path).toSet();
    return batchTargets(
      queue,
      index,
      session.isPending,
      sameAlbum: mates.contains,
    );
  }

  /// The folder context for [path]'s folder, if it has been read.
  FolderContext? contextOf(String path) => _contexts[dirOf(path)];

  /// The discography match for [path]'s album, if any.
  AlbumMatchState? albumOf(String path) {
    for (final a in _albums.values) {
      if (a.paths.contains(path)) return a;
    }
    return null;
  }

  // ---- loading a card ----------------------------------------------------

  // ---- matching the whole folder up front ---------------------------------

  /// While [prepareAlbums] runs: (folders done, folders in all).
  (int, int)? prepProgress;

  /// Albums matched so far by [prepareAlbums].
  int prepMatched = 0;
  int _prepRun = 0;
  bool _prepping = false;
  bool _disposed = false;

  /// Matches every album in the opened folder against its artist's
  /// discography, nearest first, so a card's match is ready when it comes up
  /// rather than fetched then. Runs only while online lookups are on (the
  /// person switched them on: that is the trigger) and stops as soon as
  /// they go off. Every answer lands in the lookup cache, so a second visit
  /// costs nothing.
  Future<void> prepareAlbums() async {
    if (!settings.onlineLookups || _prepping || _disposed) return;
    _prepping = true;
    final run = ++_prepRun;
    final order = <String>[];
    final seen = <String>{};
    for (var k = 0; k < queue.length; k++) {
      final d = dirOf(queue[(index + k) % queue.length]);
      if (seen.add(d)) order.add(d);
    }
    prepMatched = 0;
    bool stopped() => !settings.onlineLookups || run != _prepRun || _disposed;
    try {
      for (var i = 0; i < order.length && !stopped(); i++) {
        prepProgress = (i, order.length);
        notifyListeners();
        final ctx = await _contextFor(order[i]);
        for (final cl in ctx.clusters) {
          if (stopped()) break;
          if (ctx.role != FolderRole.album && cl.length < 2) continue;
          if (!cl.any(session.isPending)) continue;
          await _matchAlbum(ctx, cl.first);
          if (albumOf(cl.first)?.match != null) prepMatched++;
        }
      }
    } finally {
      _prepping = false;
      prepProgress = null;
      if (!_disposed) {
        notifyListeners();
        unawaited(refreshCompletion());
      }
    }
  }

  Future<void> start() async {
    await _show();
    unawaited(prepareAlbums());
  }

  Future<void> _show() async {
    cardEpoch++;
    message = null;
    notifyListeners();
    final path = currentPath;
    if (path == null) {
      await player.stop();
      return;
    }
    unawaited(_play(path));
    await _load(path, primary: true);
    // Warm up the next two cards — reading tags and a cached lookup are
    // cheap, and the swipe after this one then shows a full card at once.
    var i = index;
    for (var n = 0; n < 2; n++) {
      final next = _nextPending(i + 1);
      if (next == null) break;
      i = next;
      unawaited(_load(queue[next], primary: false));
    }
  }

  Future<void> _play(String path) async {
    try {
      await player.setFilePath(path);
      await player.setVolume(settings.volume);
      await player.play();
    } catch (_) {
      // An undecodable file still deserves a card — the tags may be what
      // needs fixing — so a playback failure is not fatal.
    }
  }

  Future<void> _load(String path, {required bool primary}) async {
    final c = card(path);
    if (!c.loaded) {
      c.info = await _readTrack(path);
      c.offline = offlineCandidates(
        filePath: path,
        root: root,
      ).where((x) => x.source == CandidateSource.filename).toList();
      c.draft = c.info!.tags;
      final ctx = await _contextFor(dirOf(path));
      _applyBeliefs(c, ctx);
      unawaited(_matchAlbum(ctx, path));
      if (c.info!.cover != null) {
        c.cover = c.info!.cover;
        c.coverSource = CoverSource.embedded;
      } else {
        final fc = await folderCover(dirOf(path));
        if (fc != null) {
          c.cover = fc;
          c.coverSource = CoverSource.folder;
        }
      }
      if (_isCurrent(path)) notifyListeners();
    }
    if (c.lookup == null && !c.lookingUp) {
      await _lookup(c);
    }
    if (primary) unawaited(_maybeFingerprint(c));
  }

  bool _isCurrent(String path) => currentPath == path;

  Future<FolderContext> _contextFor(String dir, {List<String>? paths}) async {
    final have = _contexts[dir];
    if (have != null) return have;
    final job = _contextJobs.putIfAbsent(dir, () {
      paths ??= [
        for (final p in queue)
          if (dirOf(p) == dir) p,
      ];
      return _loadContext(
        FolderJob(root: _inRoot(dir) ? root : dirOf(dir), dir: dir, paths: paths!, audioDirs: audioDirs),
      );
    });
    final ctx = await job;
    _contexts[dir] = ctx;
    return ctx;
  }

  /// Fills the card's empty fields from the evidence (at or above the
  /// confidence threshold), and notes fields where the file disagrees with
  /// strong evidence. Never touches a field the file already has, or one the
  /// person edited.
  void _applyBeliefs(CardData c, FolderContext ctx) {
    final info = c.info;
    if (info == null) return;
    final album = albumOf(c.path)?.match;
    final b = ctx.beliefsFor(
      c.path,
      extra: [...?album?.evidenceFor(c.path), ...?_placed[c.path]?.evidence(), ...c.acoustic],
    );
    c.beliefs = b;
    final tags = info.tags.normalised();
    var draft = c.draft;
    final suggested = <Field, Belief>{};
    final conflicts = <Field, Belief>{};
    for (final f in Field.values) {
      if (c.touched.contains(f)) continue;
      final best = b.best(f);
      final have = fieldOf(tags, f);
      if (have == null) {
        // Previously suggested values are re-decided from fresh evidence.
        if (c.suggested.containsKey(f)) draft = withField(draft, f, null);
        if (best != null && best.probability >= settings.autofillThreshold) {
          draft = withField(draft, f, best.value);
          suggested[f] = best;
        }
      } else if (best != null &&
          best.probability >= 0.75 &&
          !best.sources.contains(EvidenceSource.currentTag) &&
          !_same(f, have, best.value)) {
        conflicts[f] = best;
      }
    }
    // Album artist left empty follows the artist, so the album is filed
    // under one name in a music app; not on a compilation, where the
    // tracks' artists differ.
    final artist = draft.artist;
    if (artist != null &&
        draft.albumArtist == null &&
        !c.touched.contains(Field.albumArtist) &&
        !_variousArtists(ctx, c.path, artist)) {
      draft = withField(draft, Field.albumArtist, artist);
      final from = suggested[Field.artist];
      suggested[Field.albumArtist] = Belief(
        Field.albumArtist,
        artist,
        [
          Evidence(Field.albumArtist, artist, EvidenceSource.sameAsArtist,
              note: 'kept the same as the artist, so the album sorts together'),
          ...?from?.support,
        ],
        from?.probability ?? EvidenceSource.sameAsArtist.reliability,
      );
    }
    c.draft = draft;
    c.suggested = suggested;
    c.conflicts = conflicts;
  }

  /// Whether [path]'s album mates are tagged with artists other than
  /// [artist] (a compilation), going by what their files say.
  bool _variousArtists(FolderContext ctx, String path, String artist) {
    var other = 0, same = 0;
    for (final m in ctx.albumMates(path)) {
      for (final e in ctx.evidence[m] ?? const <Evidence>[]) {
        if (e.field != Field.artist || e.source != EvidenceSource.currentTag) continue;
        sameName(e.value as String, artist) ? same++ : other++;
      }
    }
    return other >= 2 && other > same;
  }

  bool _same(Field f, Object a, Object b) {
    if (a is int || b is int) return a == b;
    return f == Field.title
        ? normaliseName(a as String) == normaliseName(b as String)
        : sameName(a as String, b as String);
  }

  /// Matches the card's album against the artist's MusicBrainz
  /// discography, once per album, in the background.
  Future<void> _matchAlbum(FolderContext ctx, String path) async {
    if (!settings.onlineLookups) return;
    final mates = [path, ...ctx.albumMates(path)];
    final isAlbum = ctx.role == FolderRole.album;
    if (!isAlbum && mates.length < 2) {
      // A loose file: no album to match, but its song is on some album.
      await _placeLoose(ctx, [path]);
      return;
    }
    final key = ([...mates]..sort()).first;
    final state = _albums.putIfAbsent(key, () => AlbumMatchState(mates));
    if (state.running || state.match != null || state.status != null) return;
    state.running = true;
    final files = [
      for (final f in ctx.files)
        if (mates.contains(f.path)) f,
    ];
    // The album's artist and title, as the evidence has them now.
    final beliefs = [for (final p in mates) ctx.beliefsFor(p)];
    String? vote(Field f) {
      final names = [
        for (final b in beliefs)
          if (b.best(f) != null) b.best(f)!.value as String,
      ];
      final cl = clusterNames(names);
      return cl.isEmpty ? null : cl.first.best;
    }

    final ids = <String, int>{};
    for (final p in mates) {
      final id = ctx.albumIds[p];
      if (id != null) ids.update(id, (v) => v + 1, ifAbsent: () => 1);
    }
    final yearB = beliefs.first.best(Field.year);
    final m = await _disco.matchFolder(
      files: files,
      artistName:
          vote(Field.albumArtist) ??
          ctx.folderArtist ??
          ctx.consensusArtist ??
          vote(Field.artist),
      albumName: isAlbum
          ? (ctx.folderAlbum ?? vote(Field.album))
          : vote(Field.album),
      year: yearB?.value as int?,
      albumIds:
          (ids.entries.toList()..sort((a, b) => b.value.compareTo(a.value)))
              .map((e) => e.key)
              .toList(),
    );
    var found = m;
    // Discogs, if the person gave a token, for what MusicBrainz didn't
    // match well.
    final artistName =
        vote(Field.albumArtist) ??
        ctx.folderArtist ??
        ctx.consensusArtist ??
        vote(Field.artist);
    final albumName = isAlbum
        ? (ctx.folderAlbum ?? vote(Field.album))
        : vote(Field.album);
    if ((found == null || found.confidence < 0.6) &&
        settings.discogsToken.isNotEmpty &&
        artistName != null &&
        albumName != null) {
      if (_discogs?.token != settings.discogsToken) {
        _discogs = DiscogsLookup(
          fetch: _fetch,
          cache: _disco.cache,
          token: settings.discogsToken,
        );
      }
      final d = await _discogs!.matchFolder(
        files: files,
        artistName: artistName,
        albumName: albumName,
        year: yearB?.value as int?,
      );
      if (d != null && (found == null || d.confidence > found.confidence)) {
        found = d;
      }
    }
    state.running = false;
    state.match = (found != null && found.confidence >= 0.35) ? found : null;
    state.status = state.match != null
        ? LookupStatus.ok
        : (_disco.lastStatus ?? LookupStatus.noMatch);
    unawaited(_disco.cache.save());
    if (state.match != null) {
      for (final p in mates) {
        final c = _cards[p];
        if (c != null && c.loaded) _applyBeliefs(c, ctx);
      }
      cardEpoch++;
    }
    if (!_disposed) notifyListeners();
    // Outside an album folder, the files the match left over (or all of
    // them, with no match) may each be from a different album: place them
    // one by one. In an album folder they belong together, so they don't.
    if (!isAlbum) {
      final left = [
        for (final p in mates)
          if (state.match?.assignment.pairs.containsKey(p) != true) p
      ];
      if (left.isNotEmpty) await _placeLoose(ctx, left);
    }
  }

  /// Loose files placed on their artist's albums: path → where.
  final Map<String, TrackPlacement> _placed = {};
  final Set<String> _placing = {};

  /// Where [path] was placed in its artist's discography, if anywhere.
  TrackPlacement? placementOf(String path) => _placed[path];

  /// Places [paths] on their artists' studio albums and EPs, by title and
  /// length (see [placeLooseFiles]). Only files whose own tags name no
  /// album: one tagged "Greatest Hits" is left as it is.
  Future<void> _placeLoose(FolderContext ctx, List<String> paths) async {
    if (!settings.onlineLookups) return;
    final byArtist = <String, List<FileFacts>>{};
    for (final p in paths) {
      if (_placed.containsKey(p) || !_placing.add(p)) continue;
      final ev = ctx.evidence[p] ?? const <Evidence>[];
      if (ev.any((e) => e.field == Field.album && e.source == EvidenceSource.currentTag)) continue;
      final b = ctx.beliefsFor(p);
      final a = b.best(Field.artist) ?? b.best(Field.albumArtist);
      if (a == null || a.probability < settings.autofillThreshold) continue;
      final facts = ctx.files.where((f) => f.path == p).firstOrNull;
      if (facts == null) continue;
      byArtist.putIfAbsent(a.value as String, () => []).add(facts);
    }
    var any = false;
    for (final MapEntry(key: artist, value: files) in byArtist.entries) {
      if (!settings.onlineLookups || _disposed) break;
      final got = await placeLooseFiles(_disco, files, artist);
      _placed.addAll(got);
      any |= got.isNotEmpty;
    }
    unawaited(_disco.cache.save());
    // Not placed (offline, busy, no fit): free to be tried again later; a
    // second try costs nothing for what the cache already holds.
    _placing.removeWhere((p) => paths.contains(p) && !_placed.containsKey(p));
    if (!any || _disposed) return;
    for (final p in paths) {
      final c = _cards[p];
      if (c != null && c.loaded && _placed.containsKey(p)) _applyBeliefs(c, ctx);
    }
    cardEpoch++;
    notifyListeners();
  }

  /// [artistName]'s discography as a tree, with every album matched so far
  /// hung on its node. From the cache when lookups are off (null if it was
  /// never fetched); fetched and cached when they are on.
  Future<DiscographyTree?> treeFor(String artistName, {bool cacheOnly = false}) async {
    final d = cacheOnly || !settings.onlineLookups ? _discoCached : _disco;
    final artist = await d.artist(artistName);
    if (artist == null) return null;
    final tree = DiscographyTree(artist, await d.groups(artist.id));
    for (final a in _albums.values) {
      final m = a.match;
      if (m == null) continue;
      if (m.artist != null && m.artist!.id != artist.id) continue;
      tree.place(_rel(dirOf(a.paths.first)), m);
    }
    for (final MapEntry(key: path, value: p) in _placed.entries) {
      if (p.artist.id != artist.id) continue;
      tree.nodeFor(p.group.id)?.folders[_rel(path)] = 0.8 * p.score.score;
    }
    tree.markAlbumSingles(await _albumTracks(tree, _discoCached));
    if (d == _disco) unawaited(_disco.cache.save());
    return tree;
  }

  /// Track titles of the tree's studio albums and EPs, from whatever the
  /// lookup can reach (only the cache while [Discography.cacheOnly]).
  Future<Map<String, List<String>>> _albumTracks(DiscographyTree tree, Discography d) async {
    final out = <String, List<String>>{};
    for (final n in tree.nodes) {
      if (n.branch != Branch.studio && n.branch != Branch.ep) continue;
      final r = (await d.releases(n.group.id)).where((r) => r.tracks.isNotEmpty).firstOrNull;
      if (r != null) out[n.group.id] = [for (final t in r.tracks) t.title];
    }
    return out;
  }

  /// Fetches the tracklists [treeFor] didn't have cached, when online, and
  /// marks the tree's singles again. True if anything changed.
  Future<bool> fillAlbumSingles(DiscographyTree tree) async {
    if (!settings.onlineLookups) return false;
    final before = [for (final n in tree.nodes) n.albumSingle];
    tree.markAlbumSingles(await _albumTracks(tree, _disco));
    unawaited(_disco.cache.save());
    return [for (final n in tree.nodes) n.albumSingle].join() != before.join();
  }

  /// The artist a card's tree is for: its album match's, else its draft's.
  String? treeArtistFor(CardData c) =>
      albumOf(c.path)?.match?.artist?.name ?? c.draft.albumArtist ?? c.draft.artist;

  // ---- the library: artists, their trees, the leftovers (tk-521f) -------

  /// While [scanLibrary] runs: (folders read, folders in all).
  (int, int)? scanProgress;

  /// The opened folder's artists, most tracks first; null until scanned.
  List<LibraryArtist>? artists;

  /// Folders read at once while scanning (each in its own isolate).
  static const int scanParallel = 4;

  /// Groups the tracks by artist: album artist where the evidence has one,
  /// else the track artist. Tracks with neither go under no artist and are
  /// leftovers from the start.
  ///
  /// Fast on a big library (tk-328d, Al: 291 of 653 folders in over an hour):
  /// folders unchanged since the last scan come from [ScanCache] without
  /// being read; the rest are read [scanParallel] at a time (local tags and
  /// names, no network); and [artists] fills in as folders finish, so the
  /// library can be sorted while the scan carries on.
  Future<void> scanLibrary() async {
    final inQueue = queue.toSet();
    final byDir = <String, List<String>>{};
    for (final p in queue) {
      byDir.putIfAbsent(dirOf(p), () => []).add(p);
    }
    final dirs = byDir.keys.toList();
    final groups = <String, LibraryArtist>{};
    final spellings = <String, Map<String, int>>{};
    void add(String path, String name) {
      final key = normaliseName(name);
      groups.putIfAbsent(key, () => LibraryArtist(name)).paths.add(path);
      spellings.putIfAbsent(key, () => {}).update(name, (v) => v + 1, ifAbsent: () => 1);
    }

    void publish() {
      for (final MapEntry(key: k, value: a) in groups.entries) {
        final votes = spellings[k]!.entries.toList()..sort((x, y) => y.value.compareTo(x.value));
        a.name = votes.first.key;
      }
      for (final name in settings.addedArtists[root] ?? const <String>[]) {
        groups.putIfAbsent(normaliseName(name), () => LibraryArtist(name)..added = true);
      }
      artists = groups.values.toList()..sort((a, b) => b.paths.length.compareTo(a.paths.length));
      if (!_disposed) notifyListeners();
    }

    scanProgress = (0, dirs.length);
    notifyListeners();
    final cache = await ScanCache.load(appDir, root);
    // what's in each folder, cheaply (names, sizes, dates), in the background
    final sigs = <String, String?>{};
    const chunk = 64;
    for (var i = 0; i < dirs.length && !_disposed; i += chunk) {
      final part = dirs.sublist(i, i + chunk > dirs.length ? dirs.length : i + chunk);
      sigs.addAll(await _signatures(part));
    }
    var done = 0;
    final todo = <String>[];
    for (final d in dirs) {
      final hit = cache.lookup(d, sigs[d]);
      if (hit == null) {
        todo.add(d);
        continue;
      }
      for (final MapEntry(key: path, value: name) in hit.entries) {
        if (inQueue.contains(path)) add(path, name);
      }
      done++;
    }
    scanProgress = (done, dirs.length);
    if (done > 0) publish();

    var next = 0, sincePublish = 0;
    Future<void> worker() async {
      while (!_disposed && next < todo.length) {
        final d = todo[next++];
        final ctx = await _contextFor(d, paths: byDir[d]);
        final found = <String, String>{};
        for (final f in ctx.files) {
          if (!inQueue.contains(f.path)) continue;
          final name = artistOf(f.path);
          if (name == null) continue;
          found[f.path] = name;
          add(f.path, name);
        }
        cache.put(d, sigs[d], found);
        done++;
        scanProgress = (done, dirs.length);
        if (++sincePublish >= 8) {
          sincePublish = 0;
          publish();
          unawaited(cache.save(root)); // a scan cut short still keeps what it read
        } else if (!_disposed) {
          notifyListeners();
        }
      }
    }

    await Future.wait([for (var i = 0; i < scanParallel; i++) worker()]);
    cache.keepOnly(byDir.keys.toSet());
    await cache.save(root);
    scanProgress = null;
    publish();
    unawaited(refreshCompletion());
  }

  // ---- bubbles and the radial discography (tk-1cab) ---------------------

  /// Artist photos and album covers, cached under [appDir].
  late final ArtistArt art = ArtistArt(dir: appDir, fetch: _fetch);

  bool _inRoot(String p) => p == root || p.startsWith('$root/');

  /// [p] as the tree labels it: relative to the opened folder, or its last
  /// two parts for a folder assigned from elsewhere.
  String _rel(String p) {
    if (p == root) return splitPath(root).$2;
    if (_inRoot(p)) return p.substring(root.length + 1);
    final parts = p.split('/').where((x) => x.isNotEmpty).toList();
    return parts.length < 2 ? p : parts.sublist(parts.length - 2).join('/');
  }

  /// Tracks of [a] that are on an album: saved already, or placed on one by
  /// a match (at any confidence: the bubble shows what is mapped, the swipe
  /// takes what is unsure). What the bubble's size shows.
  int ownedTracks(LibraryArtist a) => a.paths.where((p) {
        if (!session.isPending(p)) return true;
        if (albumOf(p)?.match?.assignment.pairs.containsKey(p) == true) return true;
        return _placed.containsKey(p);
      }).length;

  /// Artist name (normalised) → (studio albums and EPs owned, in all), from
  /// cached discographies only.
  final Map<String, (int, int)> completion = {};

  /// Recomputes [completion] for every artist from the cache (no network).
  Future<void> refreshCompletion() async {
    for (final a in [...?artists]) {
      if (_disposed) return;
      final tree = await treeFor(a.name, cacheOnly: true);
      if (tree == null) continue;
      final main = tree.nodes.where((n) => n.branch == Branch.studio || n.branch == Branch.ep);
      completion[normaliseName(a.name)] = (main.where((n) => n.owned).length, main.length);
    }
    if (!_disposed) notifyListeners();
  }

  (int, int)? completionOf(LibraryArtist a) => completion[normaliseName(a.name)];

  /// While [prepareArt] runs: (artists done, artists in all).
  (int, int)? artProgress;
  bool _arting = false;

  /// Fetches every artist's photo that isn't cached yet. Only while online
  /// lookups are on, like the rest of the prep.
  Future<void> prepareArt() async {
    if (!settings.onlineLookups || _arting || _disposed) return;
    _arting = true;
    try {
      final all = [...?artists];
      for (var i = 0; i < all.length; i++) {
        if (!settings.onlineLookups || _disposed) break;
        if (art.artistCached(all[i].name) != null) continue;
        artProgress = (i, all.length);
        await art.artist(all[i].name);
        notifyListeners();
      }
    } finally {
      _arting = false;
      artProgress = null;
      if (!_disposed) notifyListeners();
    }
  }

  /// Fetches the covers of [tree]'s main releases (and any owned one) that
  /// aren't cached, calling [each] after every new one. Online only.
  Future<void> fetchCovers(DiscographyTree tree, {void Function()? each}) async {
    for (final n in tree.nodes) {
      if (!settings.onlineLookups || _disposed) return;
      if (!(n.owned || n.branch == Branch.studio || n.branch == Branch.ep)) continue;
      if (art.coverCached(n.group.id) != null) continue;
      if (await art.cover(n.group.id) != null) each?.call();
    }
  }

  /// Tracks of release group [n] in the folder (on a match or placed), and
  /// how many the album has (from the cached track list), for the radial
  /// view's "12/14".
  (int, int?) tracksOf(TreeNode n) {
    final id = n.group.id;
    final paths = <String>{};
    int? total;
    for (final a in _albums.values) {
      final m = a.match;
      if (m == null || (m.group?.id ?? m.release.releaseGroupId) != id) continue;
      paths.addAll(m.assignment.pairs.keys);
      total ??= m.release.tracks.length;
    }
    for (final MapEntry(key: p, value: pl) in _placed.entries) {
      if (pl.group.id == id) paths.add(p);
    }
    if (total == null) {
      final raw = _disco.cache.get('releases:$id');
      if (raw != null) {
        try {
          final j = jsonDecode(raw);
          if (j is List) {
            for (final r in j) {
              final rel = MbRelease.fromJson(r as Map);
              if (rel.tracks.isNotEmpty) {
                total = rel.tracks.length;
                break;
              }
            }
          }
        } catch (_) {}
      }
    }
    return (paths.length, total);
  }

  /// Adds [name] to the library by hand: it shows grey until folders are
  /// assigned to its albums. Online, its discography and photo are fetched
  /// now. Returns the added artist (or the one already there).
  Future<LibraryArtist> addArtist(String name) async {
    name = name.trim();
    final key = normaliseName(name);
    final list = artists ??= [];
    var a = list.where((x) => normaliseName(x.name) == key).firstOrNull;
    if (a == null) {
      a = LibraryArtist(name)..added = true;
      list.add(a);
      final saved = settings.addedArtists.putIfAbsent(root, () => []);
      if (!saved.any((x) => normaliseName(x) == key)) saved.add(name);
      await settings.save();
      notifyListeners();
    }
    if (settings.onlineLookups) {
      await treeFor(name);
      await art.artist(name);
      await refreshCompletion();
    }
    return a;
  }

  /// Assigns folder [dir] to release group [n] of [artist] (a missing album
  /// tapped on the discography): reads its audio files, matches them to
  /// that album's track list and hangs the folder on the node. A folder
  /// outside the opened one is read with it from then on. Nothing is
  /// written to any file; the tracks wait for the album's confirm like any
  /// other match. Returns null when it worked, else what went wrong.
  Future<String?> assignFolder(String dir, TreeNode n, MbArtist artist) async {
    final files = await scanFolder(dir, recursive: false);
    if (files.isEmpty) return 'There are no audio files directly in that folder.';
    final have = queue.toSet();
    final fresh = [for (final p in files) if (!have.contains(p)) p];
    if (fresh.isNotEmpty) {
      queue.addAll(fresh);
      audioDirs.add(dir);
      _contexts.remove(dir);
      _contextJobs.remove(dir);
      if (!_inRoot(dir)) {
        final extra = settings.extraFolders.putIfAbsent(root, () => []);
        if (!extra.contains(dir)) extra.add(dir);
        await settings.save();
      }
    }
    final ctx = await _contextFor(dir);
    final facts = [for (final f in ctx.files) if (files.contains(f.path)) f];
    final m = await (settings.onlineLookups ? _disco : _discoCached)
        .matchFolderTo(files: facts, artist: artist, group: n.group);
    if (settings.onlineLookups) unawaited(_disco.cache.save());
    if (m == null) {
      return settings.onlineLookups
          ? 'None of those files fit the track list of ${n.group.title}.'
          : 'The track list of ${n.group.title} isn\'t downloaded yet. Go online and try again.';
    }
    // The folder belongs to this album now, whatever prep thought before.
    _albums.removeWhere((_, a) => a.paths.any(files.contains));
    for (final p in files) {
      _placed.remove(p);
    }
    final paths = [...files]..sort();
    _albums[paths.first] = AlbumMatchState(paths)
      ..match = m
      ..status = LookupStatus.ok;
    final key = normaliseName(artist.name);
    final list = artists ??= [];
    final la = list.where((x) => normaliseName(x.name) == key).firstOrNull ??
        (LibraryArtist(artist.name)..added = true);
    if (!list.contains(la)) list.add(la);
    for (final p in files) {
      if (!la.paths.contains(p)) la.paths.add(p);
    }
    for (final p in files) {
      final c = _cards[p];
      if (c != null && c.loaded) _applyBeliefs(c, ctx);
    }
    cardEpoch++;
    unawaited(refreshCompletion());
    notifyListeners();
    return null;
  }

  /// The artist a track files under on the library screen.
  String? artistOf(String path) {
    final b = _contexts[dirOf(path)]?.beliefsFor(path);
    if (b == null) return null;
    final v = b.best(Field.albumArtist)?.value ?? b.best(Field.artist)?.value;
    return v is String && v.trim().isNotEmpty ? v : null;
  }

  /// On the tree with confidence: on a track of an album match that is sure
  /// enough to fill fields, or placed on its original album as a loose file.
  bool isPlaced(String path) {
    final m = albumOf(path)?.match;
    if (m != null && m.confidence >= settings.autofillThreshold && m.assignment.pairs.containsKey(path)) {
      return true;
    }
    final pl = _placed[path];
    return pl != null && 0.8 * pl.score.score >= settings.autofillThreshold;
  }

  /// Pending tracks the tree hasn't placed: what the swipe is for.
  List<String> get leftovers => [
        for (final p in queue)
          if (session.isPending(p) && !isPlaced(p)) p
      ];

  /// The matched albums whose release group is [groupId], each with its
  /// tracks still waiting.
  List<AlbumMatchState> albumsForGroup(String groupId) => [
        for (final a in _albums.values)
          if (a.match != null &&
              (a.match!.group?.id ?? a.match!.release.releaseGroupId) == groupId &&
              a.paths.any(session.isPending))
            a
      ];

  /// What confirming [a] would write: every waiting track of the album gets
  /// the evidence's suggestions (the match included) on its empty fields, or
  /// on every field with [replaceDifferent]; the album fields are made the
  /// same across the album. Nothing is written here.
  Future<List<BatchChange>> planAlbum(AlbumMatchState a, {bool replaceDifferent = false}) async {
    final m = a.match;
    if (m == null) return const [];
    final targets = [for (final p in a.paths) if (session.isPending(p)) p];
    if (targets.isEmpty) return const [];
    final unread = [for (final p in targets) if (!card(p).loaded) p];
    if (unread.isNotEmpty) {
      for (final i in await _readTracks(unread)) {
        card(i.path).info = i;
      }
    }
    final ctx = await _contextFor(dirOf(targets.first));
    final now = <String, TagSet>{};
    final own = <String, TagSet>{};
    for (final p in targets) {
      now[p] = card(p).info!.tags;
      own[p] = ctx.beliefsFor(p, extra: m.evidenceFor(p)).asTags(minimum: settings.autofillThreshold);
    }
    final first = own[targets.first]!;
    final shared = first.albumFields();
    return planBatch(
      shared: shared,
      current: now,
      own: {for (final e in own.entries) e.key: TagSet(artist: e.value.artist, title: e.value.title, trackNumber: e.value.trackNumber)},
      replaceDifferent: replaceDifferent,
      artist: shared.albumArtist ?? first.artist,
    );
  }

  /// Writes an approved [plan] as one undoable group. Tracks with nothing to
  /// change are marked done. Returns (written, failed).
  Future<(int, int)> confirmAlbum(List<BatchChange> plan) async {
    if (busy || plan.isEmpty) return (0, 0);
    busy = true;
    final group = journal.newId();
    var written = 0, failed = 0, done = 0;
    batchProgress = (0, plan.length);
    notifyListeners();
    for (final ch in plan) {
      if (ch.isNoop) {
        session.set(ch.path, TrackStatus.accepted);
      } else {
        final ok = await _write(ch.path, ch.after, null, group: group, quiet: true, saveIndex: (done + 1) % 10 == 0);
        ok ? written++ : failed++;
      }
      done++;
      batchProgress = (done, plan.length);
      notifyListeners();
    }
    await journal.save();
    await session.save();
    batchProgress = null;
    busy = false;
    notifyListeners();
    return (written, failed);
  }

  /// Tries the discography again (after being offline).
  Future<void> retryAlbum() async {
    final path = currentPath;
    if (path == null) return;
    final a = albumOf(path);
    if (a != null && !a.running) {
      a.status = null;
      a.match = null;
    }
    final ctx = _contexts[dirOf(path)];
    if (ctx != null) await _matchAlbum(ctx, path);
  }

  /// Switches online lookups on or off from the swipe screen, and looks the
  /// current card up straight away when switched on.
  Future<void> setOnline(bool on) async {
    settings.onlineLookups = on;
    await settings.save();
    notifyListeners();
    if (!on) return;
    final c = current;
    if (c == null) return;
    if (c.lookup == LookupStatus.noMatch && c.online.isEmpty) c.lookup = null;
    final ctx = _contexts[dirOf(c.path)];
    await Future.wait([
      if (c.lookup == null && !c.lookingUp) _lookup(c),
      if (ctx != null) retryAlbum(),
    ]);
    unawaited(prepareAlbums());
  }

  AcoustIdClient? _acoustId;

  bool get canFingerprint =>
      settings.onlineLookups &&
      settings.acoustIdEnabled &&
      settings.acoustIdKey.isNotEmpty;

  /// Fingerprints the card when its title or artist is still unsure.
  Future<void> _maybeFingerprint(CardData c) async {
    if (!canFingerprint || c.fingerprintStatus != null || c.fingerprinting) {
      return;
    }
    final b = c.beliefs;
    final sure =
        b != null &&
        (b.best(Field.title)?.probability ?? 0) >= 0.85 &&
        (b.best(Field.artist)?.probability ?? 0) >= 0.85;
    if (sure) return;
    await fingerprintCard(c);
  }

  /// Decodes the first two minutes on the phone, fingerprints them here, and
  /// asks AcoustID. Public so the card's button can ask for it directly.
  Future<void> fingerprintCard([CardData? card]) async {
    final c = card ?? current;
    if (c == null || !canFingerprint || c.fingerprinting) return;
    c.fingerprinting = true;
    if (_isCurrent(c.path)) notifyListeners();
    try {
      final r = await _decode.invokeMapMethod<String, Object?>('pcm', {
        'path': c.path,
        'seconds': 120,
      });
      final pcm = r?['pcm'] as Uint8List?;
      final rate = r?['rate'] as int?;
      if (pcm == null || rate == null || pcm.length < rate * 2 * 10) {
        c.fingerprintStatus = LookupStatus.noMatch;
      } else {
        final fp = await _fingerprintPcm(pcm, rate);
        if (_acoustId?.key != settings.acoustIdKey) {
          _acoustId = AcoustIdClient(
            fetch: _fetch,
            cache: _cache,
            key: settings.acoustIdKey,
          );
        }
        final secs = c.info?.durationSeconds ?? pcm.length ~/ (rate * 2);
        final matches = await _acoustId!.lookup(fp, secs);
        c.acoustic = acoustIdEvidence(matches);
        c.fingerprintStatus = c.acoustic.isNotEmpty
            ? LookupStatus.ok
            : (_acoustId!.lastStatus ?? LookupStatus.noMatch);
        unawaited(_cache.save());
      }
    } catch (_) {
      // No decoder for this file on this phone (or not on Android).
      c.fingerprintStatus = LookupStatus.noMatch;
    }
    c.fingerprinting = false;
    final ctx = _contexts[dirOf(c.path)];
    if (ctx != null && c.acoustic.isNotEmpty) {
      _applyBeliefs(c, ctx);
      cardEpoch++;
    }
    if (_isCurrent(c.path)) notifyListeners();
  }

  /// Uses another value for one field (from the "why" sheet).
  void useValue(Field f, Object? value) {
    final c = current;
    if (c == null) return;
    c.draft = withField(c.draft, f, value);
    c.touched.add(f);
    c.suggested.remove(f);
    c.conflicts.remove(f);
    cardEpoch++;
    notifyListeners();
  }

  Future<void> _lookup(CardData c) async {
    if (!settings.onlineLookups) {
      c.lookup = LookupStatus.noMatch;
      return;
    }
    final fromName = c.offline.isEmpty ? TagSet.empty : c.offline.first.tags;
    final terms = searchTerms(c.info?.tags ?? TagSet.empty, fromName);
    if (terms == null) {
      c.lookup = LookupStatus.noMatch;
      return;
    }
    c.lookingUp = true;
    if (_isCurrent(c.path)) notifyListeners();
    final (status, found) = await _mb.candidates(
      title: terms.title,
      artist: terms.artist,
      fileSeconds: c.info?.durationSeconds,
    );
    c.online = found;
    c.lookup = status;
    offline = status == LookupStatus.offline;

    final artist = terms.artist;
    if (settings.lastFmKey.isNotEmpty && artist != null) {
      c.genres = await LastFmLookup(
        _lastFm,
        settings.lastFmKey,
      ).genres(artist: artist, title: terms.title);
    }
    c.lookingUp = false;
    unawaited(_cache.save());

    // No cover anywhere yet: fetch the best match's, so it can be embedded.
    if (c.cover == null && found.isNotEmpty) {
      await _fetchCover(
        c,
        found.firstWhere((x) => x.releaseId != null, orElse: () => found.first),
      );
    }
    if (_isCurrent(c.path)) notifyListeners();
  }

  Future<void> _fetchCover(CardData c, Candidate cand) async {
    if (cand.releaseId == null && cand.releaseGroupId == null) return;
    c.fetchingCover = true;
    if (_isCurrent(c.path)) notifyListeners();
    final cacheDir = Directory('${appDir.path}/covers');
    final key = cand.releaseId ?? cand.releaseGroupId!;
    final cached = File('${cacheDir.path}/$key.img');
    Uint8List? bytes;
    try {
      if (await cached.exists()) {
        bytes = await cached.readAsBytes();
      } else {
        for (final url in [
          if (cand.releaseId != null) releaseCoverUrl(cand.releaseId!),
          if (cand.releaseGroupId != null)
            releaseGroupCoverUrl(cand.releaseGroupId!),
        ]) {
          await _coverPacer.wait();
          final r = await _fetch(url);
          if (r.ok && sniffImageType(r.bytes) != null) {
            bytes = r.bytes;
            await cacheDir.create(recursive: true);
            await cached.writeAsBytes(bytes);
            break;
          }
        }
      }
    } catch (_) {
      // Offline or the archive is slow: the card simply has no cover yet.
    }
    final type = bytes == null ? null : sniffImageType(bytes);
    if (bytes != null &&
        type != null &&
        c.coverSource != CoverSource.embedded) {
      c.cover = CoverImage(bytes, type);
      c.coverSource = CoverSource.coverArtArchive;
    }
    c.fetchingCover = false;
    if (_isCurrent(c.path)) notifyListeners();
  }

  /// Retries a lookup that failed because the network was down.
  Future<void> retryLookup() async {
    final c = current;
    if (c == null) return;
    c.lookup = null;
    await _lookup(c);
  }

  // ---- editing -----------------------------------------------------------

  void choose(Candidate cand) {
    final c = current;
    if (c == null) return;
    c.chosen = cand;
    c.draft = c.draft.overlaidWith(cand.tags);
    for (final f in Field.values) {
      if (fieldOf(cand.tags.normalised(), f) != null) {
        c.touched.add(f);
        c.suggested.remove(f);
        c.conflicts.remove(f);
      }
    }
    cardEpoch++; // the editor fields re-read the draft
    notifyListeners();
    if (c.coverSource != CoverSource.embedded &&
        cand.source == CandidateSource.musicBrainz) {
      // A different release may have a different cover; follow the choice.
      unawaited(_fetchCover(c, cand));
    }
  }

  void edit(TagSet Function(TagSet) change) {
    final c = current;
    if (c == null) return;
    final before = c.draft;
    c.draft = change(c.draft);
    for (final f in Field.values) {
      if (fieldOf(before, f) != fieldOf(c.draft, f)) {
        c.touched.add(f);
        c.suggested.remove(f);
        c.conflicts.remove(f);
      }
    }
    // No notify: the text field already shows what was typed, and a rebuild
    // per keystroke would fight the cursor.
  }

  // ---- playback ----------------------------------------------------------

  Future<void> togglePlay() async {
    if (player.playing) {
      await player.pause();
    } else {
      await player.play();
    }
    notifyListeners();
  }

  Future<void> setVolume(double v) async {
    settings.volume = v;
    await player.setVolume(v);
    unawaited(settings.save());
    notifyListeners();
  }

  // ---- the three swipes --------------------------------------------------

  /// Swipe right: write the draft (and the cover, if the file had none).
  Future<void> accept() async {
    final c = current;
    if (c == null || busy) return;
    busy = true;
    notifyListeners();
    final ok = await _write(
      c.path,
      c.draft,
      c.addsCover ? c.cover : null,
      group: journal.newId(),
    );
    busy = false;
    if (ok) await _advance();
    notifyListeners();
  }

  /// Swipe left: leave the file alone and move on.
  Future<void> skip() async {
    final path = currentPath;
    if (path == null || busy) return;
    session.set(path, TrackStatus.skipped);
    unawaited(session.save());
    await _advance();
  }

  /// What a swipe-up would do to each of the rest of the album: their own
  /// suggestions on empty fields, plus this card's album fields where they
  /// have none (or everywhere, with [replaceDifferent]).
  Future<List<BatchChange>> planBatchFor({
    bool replaceDifferent = false,
  }) async {
    final c = current;
    if (c == null) return const [];
    final targets = [for (final i in batchIndexes) queue[i]];
    final unread = [
      for (final p in targets)
        if (!card(p).loaded) p,
    ];
    if (unread.isNotEmpty) {
      final infos = await _readTracks(unread);
      for (final i in infos) {
        card(i.path).info = i;
      }
    }
    final ctx = _contexts[dirOf(c.path)];
    final album = albumOf(c.path)?.match;
    final now = <String, TagSet>{};
    final own = <String, TagSet>{};
    for (final p in targets) {
      final o = card(p);
      now[p] = o.info!.tags;
      if (ctx != null) {
        final b = ctx.beliefsFor(p, extra: album?.evidenceFor(p) ?? const []);
        // Per-track fields only: the album-level ones come from this card.
        final t = b.asTags(minimum: settings.autofillThreshold);
        own[p] = TagSet(
          artist: t.artist,
          title: t.title,
          trackNumber: t.trackNumber,
        );
      }
    }
    return planBatch(
      shared: c.draft.albumFields(),
      current: now,
      own: own,
      replaceDifferent: replaceDifferent,
      artist: c.draft.artist,
    );
  }

  /// Swipe up: save this card, then the planned changes to the rest of its
  /// album, as one undoable group. [plan] is what the review sheet
  /// approved; without one, the default plan (fill empty fields only).
  Future<int> batch({List<BatchChange>? plan}) async {
    final c = current;
    if (c == null || busy) return 0;
    final changes = plan ?? await planBatchFor();
    busy = true;
    notifyListeners();
    final group = journal.newId();
    var written = 0;
    var failed = 0;
    final cover = c.cover;
    batchProgress = (0, changes.length + 1);
    notifyListeners();
    if (await _write(
      c.path,
      c.draft,
      c.addsCover ? cover : null,
      group: group,
    )) {
      var done = 1;
      for (final ch in changes) {
        if (ch.isNoop &&
            (cover == null || card(ch.path).info?.hasCover == true)) {
          // Nothing to write, but it is on the album that was just saved:
          // done, not waiting. Left pending, these came back as cards.
          session.set(ch.path, TrackStatus.accepted);
        } else {
          final hasCover = card(ch.path).info?.hasCover ?? true;
          final ok = await _write(
            ch.path,
            ch.after,
            hasCover ? null : cover,
            group: group,
            quiet: true,
            saveIndex: done % 10 == 0,
          );
          ok ? written++ : failed++;
        }
        done++;
        batchProgress = (done, changes.length + 1);
        notifyListeners();
      }
      await journal.save();
      await session.save();
    }
    batchProgress = null;
    busy = false;
    final n = written + 1;
    message = failed == 0
        ? 'Saved $n ${n == 1 ? 'track' : 'tracks'} of ${c.draft.album ?? 'this album'}'
        : 'Saved $n tracks — $failed could not be written';
    await _advance();
    return written;
  }

  Future<bool> _write(
    String path,
    TagSet tags,
    CoverImage? cover, {
    required String group,
    bool quiet = false,
    bool saveIndex = true,
  }) async {
    final result = await _writeTrack(path, tags, cover);
    if (!result.ok) {
      session.set(path, TrackStatus.failed);
      if (saveIndex) unawaited(session.save());
      if (!quiet) message = "Couldn't save: ${result.error}";
      return false;
    }
    await journal.record(
      group: group,
      path: path,
      before: result.before!,
      coversBefore: result.coversBefore,
      originalTagBlock: result.originalTagBlock,
      noop: result.unchanged,
      save: saveIndex,
    );
    session.set(path, TrackStatus.accepted);
    if (saveIndex) unawaited(session.save());
    // The card's view of the file is now stale.
    _cards.remove(path);
    return true;
  }

  Future<void> _advance() async {
    index = _nextPending(index + 1) ?? _nextPending(0) ?? queue.length;
    await _show();
  }

  // ---- undo --------------------------------------------------------------

  bool get canUndo => journal.entries.isNotEmpty;

  /// Undoes the last save (or the whole last batch), and brings its first
  /// track back as the current card.
  /// [show]: go back to the undone card (the swipe screen); off for the
  /// library and tree screens, which only need the files put back.
  Future<void> undo({bool show = true}) async {
    final group = journal.lastGroup();
    if (group.isEmpty || busy) return;
    busy = true;
    notifyListeners();
    var failed = 0;
    String? first;
    for (final e in group) {
      final block = await journal.blockOf(e);
      final path = e.path;
      final before = e.before;
      final covers = e.coversBefore;
      // A track accepted as it was had nothing written; undoing it only puts
      // it back in the queue.
      final r = e.noop
          ? WriteResult.ok(before: before, coversBefore: covers)
          : await _undoTrack(path, block, before, covers);
      if (r.ok) {
        await journal.remove(e);
        session.set(path, TrackStatus.pending);
        _cards.remove(path);
        first = path;
      } else {
        failed++;
      }
    }
    await session.save();
    busy = false;
    message = failed == 0
        ? 'Undone'
        : '$failed could not be undone — the file changed since?';
    final i = first == null ? -1 : queue.indexOf(first);
    if (i >= 0) index = i;
    if (show) {
      await _show();
    } else {
      notifyListeners();
    }
  }

  /// Brings back the last skipped track before the current one.
  /// The waiting tracks in the current card's folder (this card included).
  List<String> get waitingInFolder {
    final path = currentPath;
    if (path == null) return const [];
    final dir = dirOf(path);
    return [
      for (final p in queue)
        if (dirOf(p) == dir && session.isPending(p)) p
    ];
  }

  /// Skips every waiting track in the current card's folder and moves on to
  /// the next folder. Returns what was skipped, for [unskip].
  Future<List<String>> skipFolder() async {
    if (busy) return const [];
    final skipped = waitingInFolder;
    for (final p in skipped) {
      session.set(p, TrackStatus.skipped);
    }
    await session.save();
    await _advance();
    return skipped;
  }

  /// Brings back tracks [skipFolder] skipped, and shows the first of them.
  Future<void> unskip(List<String> paths) async {
    if (paths.isEmpty) return;
    for (final p in paths) {
      if (session.of(p) == TrackStatus.skipped) session.set(p, TrackStatus.pending);
    }
    await session.save();
    final i = queue.indexOf(paths.first);
    if (i >= 0) index = i;
    await _show();
  }

  Future<void> back() async {
    for (var i = index - 1; i >= 0; i--) {
      if (session.of(queue[i]) == TrackStatus.skipped) {
        session.set(queue[i], TrackStatus.pending);
        unawaited(session.save());
        index = i;
        await _show();
        return;
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    player.dispose();
    unawaited(_cache.save());
    super.dispose();
  }
}
