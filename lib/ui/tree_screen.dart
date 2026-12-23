import 'dart:async';

import 'package:flutter/material.dart';
import 'package:stagfoo_design/stagfoo_design.dart';

import '../core/discography_tree.dart';
import 'review_sheet.dart' show confidenceColour, showAlbumReview;
import 'shelf.dart';
import 'tagger.dart';
import 'theme.dart';

/// An artist's discography as a timeline: a trunk of years, each year's
/// releases on their branch. Albums in the opened folder that matched light
/// up with the folder they're in; the rest are grey, which makes the gaps in
/// the collection visible. Read-only: nothing here writes a tag or moves a
/// file.
class TreeScreen extends StatefulWidget {
  const TreeScreen({
    super.key,
    required this.artist,
    required this.load,
    required this.online,
    required this.goOnline,
    this.refine,
    this.waiting,
    this.confirm,
  });

  /// From a [Tagger]: its tree for [artist], online state and switch.
  factory TreeScreen.of(Tagger t, String artist) => TreeScreen(
        artist: artist,
        load: () => t.treeFor(artist),
        online: () => t.settings.onlineLookups,
        goOnline: () => t.setOnline(true),
        refine: t.fillAlbumSingles,
        waiting: (n) => {
          for (final a in t.albumsForGroup(n.group.id))
            for (final p in a.paths)
              if (t.session.isPending(p)) p
        }.length,
        confirm: (context, n) => confirmNode(context, t, n),
      );

  final String artist;
  final Future<DiscographyTree?> Function() load;
  final bool Function() online;
  final Future<void> Function() goOnline;

  /// Fills in what the first load left out (album tracklists, to tell
  /// album singles apart); true if the tree changed.
  final Future<bool> Function(DiscographyTree)? refine;

  /// Tracks of [TreeNode]'s matched folders still waiting to be saved.
  final int Function(TreeNode)? waiting;

  /// Reviews and saves a matched album's tags in one go (the bulk confirm).
  final Future<void> Function(BuildContext, TreeNode)? confirm;

  @override
  State<TreeScreen> createState() => _TreeScreenState();
}

class _TreeScreenState extends State<TreeScreen> {
  late Future<DiscographyTree?> _tree = _load();

  /// Branches shown; studio albums and EPs to start, as the trunk most
  /// people mean by "discography". Singles and live releases run to dozens.
  final Set<Branch> _shown = {Branch.studio, Branch.ep};

  /// Singles that are also on an album are hidden unless asked for.
  bool _albumSingles = false;

  /// Releases not in the collection, shown grey; can be folded away.
  bool _missing = true;

  Future<DiscographyTree?> _load() async {
    final tree = await widget.load();
    final refine = widget.refine;
    if (tree != null && refine != null) {
      unawaited(refine(tree).then((changed) {
        if (changed && mounted) setState(() {});
      }));
    }
    return tree;
  }

  void _reload() => setState(() => _tree = _load());

  /// On a branch at all: singles that an album covers only when asked for
  /// (or when they're in the collection).
  bool _onBranch(TreeNode n) => n.branch != Branch.single || _albumSingles || !n.albumSingle || n.owned;

  bool _visible(TreeNode n) => _shown.contains(n.branch) && _onBranch(n) && (_missing || n.owned);

  @override
  Widget build(BuildContext context) {
    return Backdrop(
      child: Scaffold(
        appBar: AppBar(title: Text(widget.artist)),
        body: FutureBuilder<DiscographyTree?>(
          future: _tree,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const CritterLoading(message: 'Reading the discography…');
            }
            final tree = snap.data;
            if (tree == null) return _notFound();
            return _body(tree);
          },
        ),
      ),
    );
  }

  Widget _notFound() {
    final online = widget.online();
    return Center(
      child: CritterState(
        mood: online ? 'empty' : 'offline',
        title: online ? 'No discography found' : 'Not downloaded yet',
        message: online
            ? 'MusicBrainz has no artist called "${widget.artist}", or it was busy.'
            : 'Online lookups are off, and this artist\'s discography '
                'hasn\'t been fetched before. Go online once and it is kept '
                'for offline use.',
        actions: [
          if (online)
            SfPill(label: 'Try again', onPressed: _reload)
          else
            SfPill(
              label: 'Go online',
              accent: true,
              onPressed: () async {
                await widget.goOnline();
                _reload();
              },
            ),
        ],
      ),
    );
  }

  Widget _body(DiscographyTree tree) {
    final cov = <Branch, (int, int)>{};
    for (final n in tree.nodes.where(_onBranch)) {
      final (o, a) = cov[n.branch] ?? (0, 0);
      cov[n.branch] = (o + (n.owned ? 1 : 0), a + 1);
    }
    final years = tree.timeline.entries
        .map((e) => MapEntry(e.key, {
              for (final b in e.value.entries)
                if (b.value.where(_visible).toList() case final ns when ns.isNotEmpty) b.key: ns
            }))
        .where((e) => e.value.isNotEmpty)
        .toList();
    final shown = tree.nodes.where((n) => _shown.contains(n.branch) && _onBranch(n));
    final owned = shown.where((n) => n.owned).length;
    final missing = shown.length - owned;
    final hiddenSingles =
        tree.nodes.where((n) => n.branch == Branch.single && n.albumSingle && !n.owned).length;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
      children: [
        Text(
          owned == 0
              ? (tree.nodes.any((n) => n.owned)
                  ? 'None of the releases shown are in your collection.'
                  : 'None of this artist\'s releases matched a folder yet.')
              : '$owned of ${shown.length} ${_shown.length == 1 ? _shown.first.label.toLowerCase() : 'releases shown'} are in your collection.',
          textAlign: TextAlign.center,
          style: const TextStyle(color: Palette.textDim, fontSize: 13),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            for (final b in Branch.values)
              if (cov[b] case (final o, final a))
                FilterChip(
                  label: Text('${b.label} $o/$a'),
                  selected: _shown.contains(b),
                  onSelected: (v) => setState(() => v ? _shown.add(b) : _shown.remove(b)),
                ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            if (missing > 0)
              FilterChip(
                label: Text('Missing $missing'),
                selected: _missing,
                onSelected: (v) => setState(() => _missing = v),
              ),
            if (_shown.contains(Branch.single) && hiddenSingles > 0)
              FilterChip(
                label: Text('Singles from albums $hiddenSingles'),
                selected: _albumSingles,
                onSelected: (v) => setState(() => _albumSingles = v),
              ),
          ],
        ),
        if (!_missing && owned == 0)
          const Padding(
            padding: EdgeInsets.only(top: 24),
            child: Text('Nothing here is in your collection yet.',
                textAlign: TextAlign.center, style: TextStyle(color: Palette.textDim, fontSize: 13)),
          ),
        const SizedBox(height: 16),
        for (final (i, MapEntry(key: year, value: branches)) in years.indexed)
          _year(year, branches, last: i == years.length - 1),
      ],
    );
  }

  /// One year on the trunk: a dot and the year, the trunk line running down
  /// beside its releases.
  Widget _year(int? year, Map<Branch, List<TreeNode>> branches, {required bool last}) {
    final any = branches.values.expand((n) => n).any((n) => n.owned);
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 56,
            child: Column(
              children: [
                Text(year?.toString() ?? '?',
                    style: SfTheme.style(SfTypeScale.label, color: any ? Palette.primary : Palette.textDim)),
                const SizedBox(height: 4),
                Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: any ? Palette.primary : Colors.transparent,
                    border: Border.all(color: any ? Palette.primary : Palette.textDim, width: 2),
                  ),
                ),
                if (!last)
                  Expanded(
                    child: Container(width: 2, color: Palette.glassBorder),
                  ),
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final e in branches.entries)
                    for (final n in e.value) _node(n),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _node(TreeNode n) {
    final wait = n.owned ? (widget.waiting?.call(n) ?? 0) : 0;
    final best = n.folders.entries.fold<MapEntry<String, double>?>(
        null, (a, b) => a == null || b.value > a.value ? b : a);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Opacity(
        opacity: n.owned ? 1 : 0.55,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          decoration: BoxDecoration(
            color: Palette.glass,
            borderRadius: BorderRadius.circular(SfRadius.md),
            border: Border.all(
              color: n.owned ? confidenceColour(best!.value) : Palette.glassBorder,
              width: 1.5,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Expanded(
                  child: Text(n.group.title,
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                ),
                const SizedBox(width: 8),
                SfTag(n.branch.label),
              ]),
              const SizedBox(height: 4),
              Text(
                n.owned
                    ? '${best!.key} · ${(best.value * 100).round()}% match'
                        '${n.folders.length > 1 ? ' · ${n.folders.length} folders' : ''}'
                    : 'Not in your collection',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Palette.textDim, fontSize: 12),
              ),
              if (wait > 0 && widget.confirm != null) ...[
                const SizedBox(height: 8),
                SfPill(
                  label: 'Confirm $wait ${wait == 1 ? 'track' : 'tracks'}',
                  icon: Icons.done_all,
                  onPressed: () async {
                    await widget.confirm!(context, n);
                    if (mounted) setState(() {});
                  },
                ),
              ],
              if (n.editions.values.toSet() case final eds when eds.isNotEmpty)
                Text(
                  'Edition: ${eds.join(', ')}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Palette.textDim, fontSize: 12),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The bulk confirm: for each folder matched to [n] with tracks waiting,
/// shows exactly what would change (the swipe-up review) and saves what the
/// person approves, as one undoable group per album.
Future<void> confirmNode(BuildContext context, Tagger t, TreeNode n) async {
  final messenger = ScaffoldMessenger.of(context);
  var written = 0, failed = 0;
  for (final a in t.albumsForGroup(n.group.id)) {
    final plan = await t.planAlbum(a);
    if (plan.isEmpty || !context.mounted) continue;
    final res = await showAlbumReview(
      context,
      album: n.group.title,
      plan: plan,
      replan: (replace) => t.planAlbum(a, replaceDifferent: replace),
    );
    if (res == null) continue;
    final (w, f) = await t.confirmAlbum(res.plan);
    written += w;
    failed += f;
  }
  if (written + failed > 0) {
    messenger.showSnackBar(SnackBar(
      content: Text(failed == 0
          ? 'Saved $written ${written == 1 ? 'track' : 'tracks'} of ${n.group.title}'
          : 'Saved $written, $failed could not be written'),
    ));
  }
}
