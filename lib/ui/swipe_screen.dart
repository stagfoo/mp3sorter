import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:stagfoo_design/stagfoo_design.dart'
    show SfSwipe, SfSwipeCard, SfSwipeController;

import '../core/batch.dart';
import '../core/evidence.dart';
import '../core/library.dart';
import '../core/net.dart' show LookupStatus;
import '../core/tags.dart';
import 'review_sheet.dart';
import 'shelf.dart';
import 'tagger.dart';
import 'theme.dart';
import 'tree_screen.dart';

enum SwipeAction {
  save(SfSwipe.right),
  skip(SfSwipe.left),
  batch(SfSwipe.up);

  const SwipeAction(this.direction);
  final SfSwipe direction;
  static SwipeAction of(SfSwipe d) => values.firstWhere((a) => a.direction == d);
}

class SwipeScreen extends StatefulWidget {
  const SwipeScreen({super.key, required this.tagger});
  final Tagger tagger;

  @override
  State<SwipeScreen> createState() => _SwipeScreenState();
}

class _SwipeScreenState extends State<SwipeScreen> {
  Tagger get t => widget.tagger;

  final SfSwipeController _swipe = SfSwipeController();
  bool _editorOpen = false;
  String? _shownMessage;
  final FocusNode _keys = FocusNode(debugLabel: 'swipe-keys');

  @override
  void initState() {
    super.initState();
    t.addListener(_onTagger);
    t.start();
  }

  @override
  void dispose() {
    t.removeListener(_onTagger);
    _keys.dispose();
    super.dispose();
  }

  void _onTagger() {
    final m = t.message;
    if (m != null && m != _shownMessage && mounted) {
      _shownMessage = m;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text(m),
          action: t.canUndo && !m.startsWith('Undone')
              ? SnackBarAction(label: 'Undo', onPressed: t.undo)
              : null,
        ));
    }
    if (mounted) setState(() {});
  }

  void _openTree(String artist) => Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => TreeScreen.of(t, artist)));

  Future<void> _skipFolder() async {
    final messenger = ScaffoldMessenger.of(context);
    final skipped = await t.skipFolder();
    if (skipped.isEmpty || !mounted) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text('Skipped ${_tracks(skipped.length)} in this folder'),
        action: SnackBarAction(label: 'Bring back', onPressed: () => t.unskip(skipped)),
      ));
  }

  // ---- swiping -----------------------------------------------------------

  // The card's drag, fling, fly-out and spring-back are SfSwipeCard's
  // (stagfoo_design); buttons and keys go through the same controller so
  // they animate the same way.
  void _perform(SwipeAction a) => _swipe.swipe(a.direction);

  Future<void> _onSwipe(SfSwipe d) async {
    switch (SwipeAction.of(d)) {
      case SwipeAction.save:
        await t.accept();
      case SwipeAction.skip:
        await t.skip();
      case SwipeAction.batch:
        // A big album is confirmed on the review sheet first; cancelling
        // brings the card back.
        if (t.batchIndexes.length > kConfirmBatchOver) {
          await _reviewAlbum();
        } else {
          await t.batch();
        }
    }
  }

  Future<void> _reviewAlbum() async {
    final c = t.current;
    if (c == null) return;
    final plan = await t.planBatchFor();
    if (!mounted) return;
    final res = await showAlbumReview(
      context,
      album: c.draft.album ?? 'this album',
      plan: plan,
      replan: (replace) => t.planBatchFor(replaceDifferent: replace),
    );
    if (res != null) await t.batch(plan: res.plan);
  }

  Future<void> _why(Field f) async {
    final c = t.current;
    final beliefs = c?.beliefs?.byField[f];
    if (c == null || beliefs == null || beliefs.isEmpty) return;
    final pick = await showWhy(context, field: f, beliefs: beliefs, current: fieldOf(c.draft, f));
    if (pick != null) t.useValue(f, pick.$1);
  }

  // ---- keyboard ----------------------------------------------------------

  bool get _typing {
    final ctx = FocusManager.instance.primaryFocus?.context;
    return ctx != null && ctx.widget is EditableText;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent || _typing) return KeyEventResult.ignored;
    final k = e.logicalKey;
    final ctrl = HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed;
    if (ctrl && k == LogicalKeyboardKey.keyZ) {
      t.undo();
    } else if (k == LogicalKeyboardKey.arrowRight ||
        k == LogicalKeyboardKey.enter) {
      _perform(SwipeAction.save);
    } else if (k == LogicalKeyboardKey.arrowLeft) {
      _perform(SwipeAction.skip);
    } else if (k == LogicalKeyboardKey.arrowUp) {
      _perform(SwipeAction.batch);
    } else if (k == LogicalKeyboardKey.arrowDown ||
        k == LogicalKeyboardKey.backspace) {
      t.back();
    } else if (k == LogicalKeyboardKey.space) {
      t.togglePlay();
    } else if (k == LogicalKeyboardKey.keyE) {
      setState(() => _editorOpen = !_editorOpen);
    } else {
      final digit = int.tryParse(k.keyLabel);
      final cands = t.current?.candidates ?? const [];
      if (digit != null && digit >= 1 && digit <= cands.length) {
        t.choose(cands[digit - 1]);
      } else {
        return KeyEventResult.ignored;
      }
    }
    return KeyEventResult.handled;
  }

  // ---- layout ------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final folder = t.root.split('/').last;
    return Backdrop(
      child: Focus(
        focusNode: _keys,
        autofocus: true,
        onKeyEvent: _onKey,
        child: Scaffold(
          appBar: AppBar(
            leading: IconButton(
              icon: const Icon(Icons.keyboard_arrow_down),
              tooltip: 'Back to folders',
              onPressed: () => Navigator.of(context).pop(),
            ),
            title: Column(
              children: [
                const Text('MP3 Sorter',
                    style: TextStyle(fontWeight: FontWeight.w700)),
                Text(folder,
                    style: const TextStyle(
                        fontSize: 12, color: Palette.textDim)),
              ],
            ),
            actions: [
              IconButton(
                tooltip: t.settings.onlineLookups
                    ? 'Online lookups are on (tap to go offline)'
                    : 'Offline (tap to look things up online)',
                icon: Icon(t.settings.onlineLookups ? Icons.cloud_done_outlined : Icons.cloud_off_outlined),
                onPressed: () => t.setOnline(!t.settings.onlineLookups),
              ),
              IconButton(
                tooltip: 'Undo last save (Ctrl+Z)',
                icon: const Icon(Icons.undo),
                onPressed: t.canUndo && !t.busy ? t.undo : null,
              ),
              PopupMenuButton<String>(
                onSelected: (v) {
                  if (v == 'back') t.back();
                  if (v == 'keys') _showKeys();
                  if (v == 'folder') _skipFolder();
                  if (v == 'tree' && t.current != null) {
                    final a = t.treeArtistFor(t.current!);
                    if (a != null) _openTree(a);
                  }
                },
                itemBuilder: (_) => [
                  if (!t.finished && t.waitingInFolder.isNotEmpty)
                    PopupMenuItem(
                        value: 'folder',
                        child: Text('Skip this folder '
                            '(${_tracks(t.waitingInFolder.length)} waiting)')),
                  if (t.current case final c? when t.treeArtistFor(c) != null)
                    PopupMenuItem(
                        value: 'tree',
                        child: Text('${t.treeArtistFor(c)}\'s discography')),
                  const PopupMenuItem(
                      value: 'back', child: Text('Bring back last skipped')),
                  const PopupMenuItem(value: 'keys', child: Text('Keyboard shortcuts')),
                ],
              ),
            ],
          ),
          body: t.finished ? _done() : _working(),
        ),
      ),
    );
  }

  void _showKeys() {
    showDialog<void>(
      context: context,
      builder: (_) => const AlertDialog(
        title: Text('Keyboard'),
        content: Text(
          '→ or Enter   save\n'
          '←            skip\n'
          '↑            save + album details to the rest of its album\n'
          '↓ or ⌫       bring back last skipped\n'
          'Space        play / pause\n'
          '1–9          pick a suggestion\n'
          'E            show / hide the fields\n'
          'Ctrl+Z       undo',
          style: TextStyle(fontFamily: 'monospace', height: 1.6),
        ),
      ),
    );
  }

  Widget _done() {
    return CritterState(
      mood: 'success',
      title: t.only == null ? 'Folder done' : 'Leftovers sorted',
      message: '${t.doneCount} saved · ${t.skippedCount} skipped',
      actions: [
        if (t.skippedCount > 0)
          OutlinedButton(onPressed: t.back, child: const Text('Revisit skipped')),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Back to the library'),
        ),
      ],
    );
  }

  Widget _working() {
    final c = t.current!;
    final total = t.queueTotal;
    final position = total - t.pendingCount + 1;
    return LayoutBuilder(builder: (context, box) {
      final cardWidth = math.min(box.maxWidth * 0.68, 320.0);
      return ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          SizedBox(
            height: cardWidth * 1.42,
            child: _carousel(c, cardWidth),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              '$position of $total'
              '${t.skippedCount > 0 ? ' · ${t.skippedCount} skipped' : ''}',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Palette.textDim, fontSize: 13),
            ),
          ),
          if (t.contextOf(c.path) case final ctx?)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 2, 20, 0),
              child: Text(
                ctx.roleNote,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Palette.textDim, fontSize: 12),
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: _nowPlaying(c),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: _Scrubber(tagger: t),
          ),
          if (t.batchProgress case (final done, final all))
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 4),
              child: Column(
                children: [
                  LinearProgressIndicator(value: all == 0 ? null : done / all),
                  const SizedBox(height: 4),
                  Text('Saving $done of $all…',
                      style: const TextStyle(color: Palette.textDim, fontSize: 12)),
                ],
              ),
            ),
          _controls(c),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
            child: _variations(c),
          ),
          if (_editorOpen)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: _Editor(
                key: ValueKey('${c.path}#${t.cardEpoch}'),
                card: c,
                onWhy: _why,
                draft: c.draft,
                onChanged: (f) {
                  t.edit(f);
                  setState(() {});
                },
              ),
            ),
        ],
      );
    });
  }

  Widget _carousel(CardData c, double width) {
    final prev = t.previousPath;
    final next = t.nextPath;
    return Stack(
      alignment: Alignment.center,
      clipBehavior: Clip.none,
      children: [
        if (prev != null)
          Positioned(
            right: null,
            left: -width * 0.62,
            child: Opacity(
              opacity: 0.45,
              child: Transform.scale(
                scale: 0.86,
                child: SizedBox(
                    width: width, child: _TrackCard(card: t.card(prev))),
              ),
            ),
          ),
        if (next != null)
          Positioned(
            right: -width * 0.62,
            child: Opacity(
              opacity: 0.45,
              child: Transform.scale(
                scale: 0.86,
                child: SizedBox(
                    width: width, child: _TrackCard(card: t.card(next))),
              ),
            ),
          ),
        SfSwipeCard(
          controller: _swipe,
          directions: {for (final a in SwipeAction.values) a.direction},
          labels: const {
            SfSwipe.right: 'Save tags',
            SfSwipe.left: 'Skip',
            SfSwipe.up: 'Save, and give the rest of its album these album details',
          },
          enabled: !t.busy && !t.finished,
          keyboard: false, // the screen's own key handler calls _perform
          onSwipe: _onSwipe,
          builder: (context, s) {
            final intent = s.intent == null ? null : SwipeAction.of(s.intent!);
            final glow = switch (intent) {
              SwipeAction.save => Palette.save,
              SwipeAction.skip => Palette.skip,
              SwipeAction.batch => Palette.batch,
              null => null,
            };
            return SizedBox(
              width: width,
              child: Stack(
                children: [
                  _TrackCard(card: c, glow: glow, live: true),
                  if (intent != null)
                    Positioned.fill(
                        child: _IntentStamp(
                            intent: intent, batchCount: t.batchIndexes.length)),
                  if (t.busy)
                    const Positioned.fill(
                      child: Center(child: CircularProgressIndicator()),
                    ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _nowPlaying(CardData c) {
    final d = c.draft;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                d.title ?? splitPath(c.path).$2,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style:
                    const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
              ),
              Text(
                d.artist ?? 'Unknown artist',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Palette.textDim, fontSize: 15),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Edit fields (E)',
          icon: Icon(_editorOpen ? Icons.edit_off : Icons.edit,
              color: Palette.accent),
          onPressed: () => setState(() => _editorOpen = !_editorOpen),
        ),
      ],
    );
  }

  Widget _controls(CardData c) {
    final canBatch = t.batchIndexes.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          IconButton(
            tooltip: 'Skip (←)',
            iconSize: 30,
            color: Palette.skip,
            icon: const Icon(Icons.close_rounded),
            onPressed: t.busy ? null : () => _perform(SwipeAction.skip),
          ),
          IconButton(
            tooltip: 'Bring back last skipped (↓)',
            iconSize: 28,
            icon: const Icon(Icons.skip_previous_rounded),
            onPressed: t.busy ? null : t.back,
          ),
          StreamBuilder<bool>(
            stream: t.player.playingStream,
            builder: (context, snap) {
              final playing = snap.data ?? false;
              return GestureDetector(
                onTap: t.togglePlay,
                child: Container(
                  width: 64,
                  height: 64,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFFE6ECFF), Palette.accentDeep],
                    ),
                    boxShadow: [
                      BoxShadow(color: Color(0x66000000), blurRadius: 16),
                    ],
                  ),
                  child: Icon(
                    playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    size: 36,
                    color: Palette.bgBottom,
                  ),
                ),
              );
            },
          ),
          IconButton(
            tooltip: canBatch
                ? 'Save + album details to ${_tracks(t.batchIndexes.length)} more '
                    'of ${c.draft.album ?? 'this album'} (↑)'
                : 'No other waiting tracks on this album',
            iconSize: 28,
            color: Palette.batch,
            icon: Badge(
              isLabelVisible: canBatch,
              label: Text('${t.batchIndexes.length}'),
              child: const Icon(Icons.library_add_check_outlined),
            ),
            onPressed: t.busy || !canBatch
                ? null
                : () => _perform(SwipeAction.batch),
          ),
          IconButton(
            tooltip: 'Save (→)',
            iconSize: 30,
            color: Palette.save,
            icon: const Icon(Icons.check_rounded),
            onPressed: t.busy ? null : () => _perform(SwipeAction.save),
          ),
        ],
      ),
    );
  }

  Widget _variations(CardData c) {
    final cands = c.candidates;
    final status = switch (c.lookup) {
      _ when c.lookingUp => const SizedBox(
          width: 14,
          height: 14,
          child: CircularProgressIndicator(strokeWidth: 2)),
      LookupStatus.offline || LookupStatus.rateLimited => TextButton.icon(
          onPressed: t.retryLookup,
          icon: const Icon(Icons.cloud_off, size: 16),
          label: Text(c.lookup == LookupStatus.offline ? 'Offline' : 'Busy'),
        ),
      LookupStatus.noMatch => const Text('No online match',
          style: TextStyle(color: Palette.textDim, fontSize: 12)),
      _ => const SizedBox.shrink(),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _albumPanel(c),
        Row(
          children: [
            const Text('Suggestions',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            const SizedBox(width: 10),
            status,
            const Spacer(),
            IconButton(
              tooltip: 'Fields (E)',
              icon: Icon(_editorOpen
                  ? Icons.keyboard_arrow_up
                  : Icons.keyboard_arrow_down),
              onPressed: () => setState(() => _editorOpen = !_editorOpen),
            ),
          ],
        ),
        SizedBox(
          height: 40,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: cands.length + c.genres.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, i) {
              final cand =
                  i < cands.length ? cands[i] : c.genres[i - cands.length];
              final selected = identical(cand, c.chosen) ||
                  (c.chosen == null && cand.tags == c.draft);
              return Tooltip(
                message: [
                  cand.tags.artist,
                  cand.tags.title,
                  cand.detail,
                ].whereType<String>().where((s) => s.isNotEmpty).join('\n'),
                child: ChoiceChip(
                  selected: selected,
                  showCheckmark: false,
                  avatar: i < 9 && i < cands.length
                      ? Text('${i + 1}',
                          style: const TextStyle(
                              color: Palette.textDim, fontSize: 11))
                      : null,
                  label: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 230),
                    child: Text(_chipText(cand),
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                  onSelected: (_) => t.choose(cand),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  /// The discography match for this card's album: what it matched, how
  /// sure, and a review of what it would change.
  Widget _albumPanel(CardData c) {
    final a = t.albumOf(c.path);
    final n = t.batchIndexes.length;
    Widget? body;
    final placed = t.placementOf(c.path);
    if (a?.match == null && placed != null) {
      body = Row(children: [
        Icon(Icons.album_outlined, size: 20, color: confidenceColour(0.8 * placed.score.score)),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('From ${placed.group.title}${placed.group.year == null ? '' : ' (${placed.group.year})'}',
                maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700)),
            Text('Track ${placed.track.position} in ${placed.artist.name}\'s discography · '
                'matched by title${placed.score.secondsOff == null ? '' : ' and length'}',
                style: const TextStyle(color: Palette.textDim, fontSize: 12)),
          ]),
        ),
        IconButton(
          tooltip: '${placed.artist.name}\'s discography',
          icon: const Icon(Icons.account_tree_outlined, size: 20),
          onPressed: () => _openTree(placed.artist.name),
        ),
      ]);
    } else if (a == null) {
      if (!t.settings.onlineLookups) {
        body = Row(children: [
          const Icon(Icons.cloud_off_outlined, size: 18, color: Palette.textDim),
          const SizedBox(width: 8),
          const Expanded(
              child: Text('Offline: suggestions come from the folder, filenames and tags.',
                  style: TextStyle(color: Palette.textDim, fontSize: 12))),
          TextButton(onPressed: () => t.setOnline(true), child: const Text('Go online')),
        ]);
      }
    } else if (a.running) {
      body = const Row(children: [
        SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
        SizedBox(width: 10),
        Expanded(child: Text('Asking MusicBrainz which album this is…', style: TextStyle(fontSize: 13))),
      ]);
    } else if (a.match case final m?) {
      final pct = (m.confidence * 100).round();
      body = Row(children: [
        SizedBox(
          width: 36,
          height: 36,
          child: Stack(alignment: Alignment.center, children: [
            CircularProgressIndicator(
                value: m.confidence, strokeWidth: 3, color: confidenceColour(m.confidence),
                backgroundColor: Palette.glassBorder),
            Text('$pct', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
          ]),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${m.release.title}${m.year == null ? '' : ' (${m.year})'}',
                maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700)),
            Text(
              '${m.via == 'Discogs' ? 'Discogs' : m.via == 'discography' ? 'MusicBrainz discography' : 'MusicBrainz (embedded id)'} · '
              '${m.assignment.pairs.length} of ${m.release.tracks.length} tracks matched',
              style: const TextStyle(color: Palette.textDim, fontSize: 12),
            ),
          ]),
        ),
        if (m.artist != null)
          IconButton(
            tooltip: '${m.artist!.name}\'s discography',
            icon: const Icon(Icons.account_tree_outlined, size: 20),
            onPressed: () => _openTree(m.artist!.name),
          ),
        if (n > 0)
          TextButton(onPressed: t.busy ? null : _reviewAlbum, child: Text('Review ${_tracks(n + 1)}')),
      ]);
    } else if (a.status == LookupStatus.offline || a.status == LookupStatus.rateLimited) {
      body = Row(children: [
        const Icon(Icons.cloud_off, size: 18, color: Palette.textDim),
        const SizedBox(width: 8),
        Expanded(
            child: Text(
                a.status == LookupStatus.offline ? 'Couldn\'t reach MusicBrainz.' : 'MusicBrainz is busy.',
                style: const TextStyle(color: Palette.textDim, fontSize: 12))),
        TextButton(onPressed: t.retryAlbum, child: const Text('Try again')),
      ]);
    } else {
      body = const Text('No matching album in the artist\'s MusicBrainz discography.',
          style: TextStyle(color: Palette.textDim, fontSize: 12));
    }
    final fp = _fingerprintLine(c);
    if (fp != null) {
      body = body == null ? fp : Column(children: [body, const SizedBox(height: 6), fp]);
    }
    if (t.prepProgress case (final done, final all)) {
      final prep = Row(children: [
        const Icon(Icons.download_for_offline_outlined, size: 18, color: Palette.textDim),
        const SizedBox(width: 8),
        Expanded(
            child: Text(
                'Matching albums ahead: folder ${done + 1} of $all'
                '${t.prepMatched > 0 ? ' · ${t.prepMatched} matched' : ''}',
                style: const TextStyle(color: Palette.textDim, fontSize: 12))),
      ]);
      body = body == null ? prep : Column(children: [body, const SizedBox(height: 6), prep]);
    }
    if (body == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Glass(padding: const EdgeInsets.fromLTRB(12, 8, 8, 8), radius: 16, child: body),
    );
  }

  /// The fingerprint's state, when fingerprinting is switched on.
  Widget? _fingerprintLine(CardData c) {
    if (!t.canFingerprint) return null;
    final (String text, Widget? action) = switch (c) {
      CardData(fingerprinting: true) => ('Listening: fingerprinting the first two minutes…', null),
      CardData(fingerprintStatus: LookupStatus.ok) => (
          'Fingerprint: ${c.acoustic.where((e) => e.field == Field.title).map((e) => e.value).firstOrNull ?? 'matched'}'
              ' · ${c.acoustic.firstOrNull?.note ?? ''}',
          null
        ),
      CardData(fingerprintStatus: null) => (
          'Fingerprint not needed: title and artist are sure.',
          TextButton(onPressed: () => t.fingerprintCard(c), child: const Text('Fingerprint'))
        ),
      CardData(fingerprintStatus: LookupStatus.offline) => (
          'Couldn\'t reach AcoustID.',
          TextButton(
              onPressed: () {
                c.fingerprintStatus = null;
                t.fingerprintCard(c);
              },
              child: const Text('Try again'))
        ),
      _ => ('AcoustID doesn\'t know this recording.', null),
    };
    return Row(children: [
      const Icon(Icons.graphic_eq, size: 18, color: Palette.textDim),
      const SizedBox(width: 8),
      Expanded(child: Text(text, style: const TextStyle(color: Palette.textDim, fontSize: 12))),
      ?action,
    ]);
  }

  String _chipText(Candidate c) {
    return switch (c.source) {
      CandidateSource.musicBrainz =>
        c.tags.album == null ? c.label : '${c.label} · ${c.tags.album}',
      CandidateSource.lastFm => '# ${c.label}',
      _ => c.label,
    };
  }
}

/// A pan that claims the gesture the moment a finger lands on the card.
///
/// The card itself: cover, then the tags as they will be written.
class _TrackCard extends StatelessWidget {
  const _TrackCard({required this.card, this.glow, this.live = false});
  final CardData card;
  final Color? glow;
  final bool live;

  @override
  Widget build(BuildContext context) {
    final d = card.draft;
    final info = card.info;
    final secs = info?.durationSeconds;
    final source = card.chosen?.label ??
        (info != null && !info.tags.isEmpty ? 'As tagged' : 'Guessed');
    return Glass(
      glow: glow ?? (live ? Palette.accent.withValues(alpha: 0.6) : null),
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          AspectRatio(
            aspectRatio: 1.25,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (card.cover != null)
                    Image.memory(card.cover!.bytes,
                        fit: BoxFit.cover, gaplessPlayback: true)
                  else
                    Container(
                      color: const Color(0x22FFFFFF),
                      child: Icon(
                        card.fetchingCover
                            ? Icons.downloading
                            : Icons.music_note_rounded,
                        size: 56,
                        color: Palette.textDim,
                      ),
                    ),
                  if (card.addsCover)
                    Positioned(
                      left: 6,
                      bottom: 6,
                      child: _Badge(
                        text: card.coverSource == CoverSource.folder
                            ? 'Cover from folder · will embed'
                            : 'Cover Art Archive · will embed',
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          _line('Artist', d.artist, Field.artist),
          _line('Track', d.title ?? splitPath(card.path).$2, Field.title),
          _line('Album', d.album, Field.album),
          _line('Source', source, null),
          _line('Genre', d.genre, Field.genre),
          const SizedBox(height: 6),
          Row(
            children: [
              Text(d.year?.toString() ?? '',
                  style: const TextStyle(color: Palette.textDim)),
              const Spacer(),
              if (secs != null)
                Text(_mmss(secs),
                    style: const TextStyle(color: Palette.textDim)),
            ],
          ),
          if (info?.readError != null)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text("Tags couldn't be read",
                  style: TextStyle(color: Palette.skip, fontSize: 12)),
            ),
        ],
      ),
    );
  }

  Widget _line(String label, String? value, Field? f) {
    final sug = f == null ? null : card.suggested[f];
    final con = f == null ? null : card.conflicts[f];
    return Text.rich(
      TextSpan(children: [
        TextSpan(
            text: '$label: ', style: const TextStyle(color: Palette.textDim)),
        TextSpan(text: value ?? '—'),
        if (sug != null)
          TextSpan(
            text: '  guess ${(sug.probability * 100).round()}%',
            style: TextStyle(color: confidenceColour(sug.probability), fontWeight: FontWeight.w700, fontSize: 11),
          ),
        if (con != null)
          const TextSpan(
            text: '  ⚑',
            style: TextStyle(color: Palette.batch, fontWeight: FontWeight.w700),
          ),
      ]),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 13),
    );
  }
}

String _tracks(int n) => '$n ${n == 1 ? 'track' : 'tracks'}';

String _mmss(int s) => '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';

class _Badge extends StatelessWidget {
  const _Badge({required this.text});
  final String text;
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0xAA0C1018),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(text, style: const TextStyle(fontSize: 11)),
    );
  }
}

class _IntentStamp extends StatelessWidget {
  const _IntentStamp({required this.intent, required this.batchCount});
  final SwipeAction intent;
  final int batchCount;

  @override
  Widget build(BuildContext context) {
    final (text, color) = switch (intent) {
      SwipeAction.save => ('SAVE', Palette.save),
      SwipeAction.skip => ('SKIP', Palette.skip),
      SwipeAction.batch => (
          batchCount == 0 ? 'SAVE' : 'ALBUM +${_tracks(batchCount)}',
          Palette.batch
        ),
    };
    return IgnorePointer(
      child: Center(
        child: Transform.rotate(
          angle: -0.2,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            decoration: BoxDecoration(
              border: Border.all(color: color, width: 3),
              borderRadius: BorderRadius.circular(10),
              color: const Color(0x880C1018),
            ),
            child: Text(text,
                style: TextStyle(
                    color: color, fontSize: 26, fontWeight: FontWeight.w800)),
          ),
        ),
      ),
    );
  }
}

class _Scrubber extends StatelessWidget {
  const _Scrubber({required this.tagger});
  final Tagger tagger;

  @override
  Widget build(BuildContext context) {
    final p = tagger.player;
    return StreamBuilder<Duration?>(
      stream: p.durationStream,
      builder: (context, durSnap) {
        final dur = durSnap.data ?? Duration.zero;
        return StreamBuilder<Duration>(
          stream: p.positionStream,
          builder: (context, posSnap) {
            final pos = posSnap.data ?? Duration.zero;
            final max = dur.inMilliseconds.toDouble();
            final value =
                max <= 0 ? 0.0 : pos.inMilliseconds.clamp(0, max).toDouble();
            return Column(
              children: [
                Slider(
                  value: value,
                  max: max <= 0 ? 1 : max,
                  onChanged: max <= 0
                      ? null
                      : (v) => p.seek(Duration(milliseconds: v.round())),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      Text(_mmss(pos.inSeconds),
                          style: const TextStyle(
                              color: Palette.textDim, fontSize: 12)),
                      const Spacer(),
                      const Icon(Icons.volume_down,
                          size: 16, color: Palette.textDim),
                      SizedBox(
                        width: 90,
                        child: Slider(
                          value: tagger.settings.volume,
                          onChanged: tagger.setVolume,
                        ),
                      ),
                      const Spacer(),
                      Text(_mmss(dur.inSeconds),
                          style: const TextStyle(
                              color: Palette.textDim, fontSize: 12)),
                    ],
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

/// The inline fields. Re-created (by key) whenever a chip is chosen or the
/// card changes, so they always start from the current draft.
class _Editor extends StatefulWidget {
  const _Editor({
    super.key,
    required this.draft,
    required this.onChanged,
    required this.card,
    required this.onWhy,
  });
  final TagSet draft;
  final CardData card;
  final void Function(Field) onWhy;
  final void Function(TagSet Function(TagSet)) onChanged;

  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  late final Map<String, TextEditingController> _c = {
    'title': TextEditingController(text: widget.draft.title ?? ''),
    'artist': TextEditingController(text: widget.draft.artist ?? ''),
    'album': TextEditingController(text: widget.draft.album ?? ''),
    'albumArtist': TextEditingController(text: widget.draft.albumArtist ?? ''),
    'year': TextEditingController(text: widget.draft.year?.toString() ?? ''),
    'track':
        TextEditingController(text: widget.draft.trackNumber?.toString() ?? ''),
    'genre': TextEditingController(text: widget.draft.genre ?? ''),
  };

  /// Album artist follows the artist while it is empty or the same, so a
  /// music app files the album under one name; typing a different album
  /// artist (a compilation's "Various Artists") unlinks it.
  late bool _linked = widget.draft.albumArtist == null ||
      widget.draft.albumArtist == widget.draft.artist;

  void _changed(String key, String v) {
    if (key == 'artist' && _linked) {
      _c['albumArtist']!.text = v;
      widget.onChanged((d) => _rebuild(_rebuild(d, 'artist', v), 'albumArtist', v));
      return;
    }
    if (key == 'albumArtist') {
      _linked = v.trim().isEmpty || v.trim() == _c['artist']!.text.trim();
      setState(() {});
    }
    widget.onChanged((d) => _rebuild(d, key, v));
  }

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  // A cleared field reads as "leave it", never as "erase it" — blank fields
  // are not written (see TagSet). So clearing uses null, and copyWith's
  // null-means-keep would hide that; rebuild the set explicitly instead.
  TagSet _rebuild(TagSet d, String key, String v) {
    final s = v.trim().isEmpty ? null : v.trim();
    final n = int.tryParse(v.trim());
    return TagSet(
      title: key == 'title' ? s : d.title,
      artist: key == 'artist' ? s : d.artist,
      album: key == 'album' ? s : d.album,
      albumArtist: key == 'albumArtist' ? s : d.albumArtist,
      year: key == 'year' ? n : d.year,
      trackNumber: key == 'track' ? n : d.trackNumber,
      genre: key == 'genre' ? s : d.genre,
    );
  }

  static const _fields = {
    'title': Field.title,
    'artist': Field.artist,
    'album': Field.album,
    'albumArtist': Field.albumArtist,
    'year': Field.year,
    'track': Field.trackNumber,
    'genre': Field.genre,
  };

  Widget _field(String key, String label, {bool number = false}) {
    final f = _fields[key]!;
    final c = widget.card;
    final options = c.beliefs?.byField[f] ?? const [];
    final sug = c.suggested[f];
    final con = c.conflicts[f];
    String? helper;
    if (sug != null) {
      helper = 'Suggested, ${(sug.probability * 100).round()}%: ${sug.reasons.first}';
    } else if (con != null) {
      helper = '${con.reasons.first} says "${con.value}" (${(con.probability * 100).round()}%)';
    }
    if (key == 'albumArtist' && _linked && _c['artist']!.text.trim().isNotEmpty) {
      helper = '${helper == null ? '' : '$helper\n'}Follows the artist, so the album sorts together';
    }
    return TextField(
      controller: _c[key],
      keyboardType: number ? TextInputType.number : TextInputType.text,
      inputFormatters:
          number ? [FilteringTextInputFormatter.digitsOnly] : null,
      textInputAction: TextInputAction.next,
      decoration: InputDecoration(
        labelText: label,
        helperText: helper,
        helperMaxLines: 2,
        helperStyle: TextStyle(
            color: sug != null ? confidenceColour(sug.probability) : Palette.batch, fontSize: 11),
        suffixIcon: options.isEmpty
            ? null
            : IconButton(
                tooltip: 'Where suggestions for $label come from',
                icon: Text('${options.length}',
                    style: const TextStyle(color: Palette.accent, fontWeight: FontWeight.w700)),
                onPressed: () => widget.onWhy(f),
              ),
      ),
      onChanged: (v) => _changed(key, v),
    );
  }

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: 10, width: 10);
    return Glass(
      child: Column(
        children: [
          _field('title', 'Title'),
          gap,
          _field('artist', 'Artist'),
          gap,
          _field('album', 'Album'),
          gap,
          _field('albumArtist', 'Album artist'),
          gap,
          Row(
            children: [
              Expanded(child: _field('year', 'Year', number: true)),
              gap,
              Expanded(child: _field('track', 'Track #', number: true)),
            ],
          ),
          gap,
          _field('genre', 'Genre'),
        ],
      ),
    );
  }
}
