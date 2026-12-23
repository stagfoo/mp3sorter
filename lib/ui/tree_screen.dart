import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';

import 'package:flutter/material.dart';
import 'package:stagfoo_design/stagfoo_design.dart';

import '../core/discography.dart' show MbArtist;
import '../core/discography_tree.dart';
import 'radial_view.dart';
import 'review_sheet.dart' show confidenceColour, showAlbumReview;
import 'shelf.dart';
import 'tagger.dart';
import 'theme.dart';

/// An artist's discography, three ways (tk-1cab): radial (the artist in the
/// middle, releases around on branch-coloured lines), a timeline (a trunk
/// of years), and by folder. Albums in the opened folder that matched light
/// up; the rest are grey, which makes the gaps in the collection visible,
/// and tapping a grey one assigns a folder to it. Nothing here writes a tag
/// without the confirm review, and nothing moves a file.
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
    this.photo,
    this.cover,
    this.fetchCovers,
    this.tracks,
    this.assign,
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
        photo: () => t.art.artistCached(artist),
        cover: t.art.coverCached,
        fetchCovers: (tree, each) async {
          if (t.settings.onlineLookups) {
            await t.art.artist(artist);
            each();
          }
          await t.fetchCovers(tree, each: each);
        },
        tracks: t.tracksOf,
        assign: (context, n, a) => assignNode(context, t, n, a),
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

  /// The artist's photo and a release group's cover, when cached.
  final File? Function()? photo;
  final File? Function(String groupId)? cover;

  /// Downloads missing photo and covers (online only), calling back as each
  /// one lands.
  final Future<void> Function(DiscographyTree, VoidCallback)? fetchCovers;

  /// (Tracks in the folder, tracks on the album) for a node.
  final (int, int?) Function(TreeNode)? tracks;

  /// Picks a folder for a missing album and matches it; true if it lit up.
  final Future<bool> Function(BuildContext, TreeNode, MbArtist)? assign;

  @override
  State<TreeScreen> createState() => _TreeScreenState();
}

enum _View { radial, timeline, folders }

class _TreeScreenState extends State<TreeScreen> {
  _View _view = _View.radial;
  TreeNode? _selected;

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
    if (tree != null) {
      unawaited(widget.fetchCovers?.call(tree, () {
        if (mounted) setState(() {});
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
    final shown = tree.nodes.where((n) => _shown.contains(n.branch) && _onBranch(n));
    final owned = shown.where((n) => n.owned).length;
    final missing = shown.length - owned;
    final hiddenSingles =
        tree.nodes.where((n) => n.branch == Branch.single && n.albumSingle && !n.owned).length;
    if (_selected != null && !_visible(_selected!)) _selected = null;
    final header = <Widget>[
      Center(
        child: SegmentedButton<_View>(
          segments: const [
            ButtonSegment(value: _View.radial, icon: Icon(Icons.hub_outlined), label: Text('Radial')),
            ButtonSegment(value: _View.timeline, icon: Icon(Icons.timeline), label: Text('Timeline')),
            ButtonSegment(value: _View.folders, icon: Icon(Icons.folder_outlined), label: Text('Folders')),
          ],
          selected: {_view},
          showSelectedIcon: false,
          onSelectionChanged: (v) => setState(() => _view = v.first),
        ),
      ),
      const SizedBox(height: 8),
      Text(
        owned == 0
            ? (tree.nodes.any((n) => n.owned)
                ? 'None of the releases shown are in your collection.'
                : 'None of this artist\'s releases matched a folder yet. Tap a grey one to assign its folder.')
            : '$owned of ${shown.length} ${_shown.length == 1 ? _shown.first.label.toLowerCase() : 'releases shown'} are in your collection.',
        textAlign: TextAlign.center,
        style: const TextStyle(color: Palette.textDim, fontSize: 13),
      ),
      const SizedBox(height: 8),
      // The branch chips are the radial view's legend: each dot is its
      // branch's line colour.
      Wrap(
        spacing: 6,
        runSpacing: 6,
        alignment: WrapAlignment.center,
        children: [
          for (final b in Branch.values)
            if (cov[b] case (final o, final a))
              FilterChip(
                visualDensity: VisualDensity.compact,
                avatar: CircleAvatar(radius: 5, backgroundColor: branchColour(b)),
                showCheckmark: false,
                label: Text('${b.label} $o/$a'),
                selected: _shown.contains(b),
                onSelected: (v) => setState(() => v ? _shown.add(b) : _shown.remove(b)),
              ),
          if (missing > 0)
            FilterChip(
              visualDensity: VisualDensity.compact,
              label: Text('Missing $missing'),
              selected: _missing,
              onSelected: (v) => setState(() => _missing = v),
            ),
          if (_shown.contains(Branch.single) && hiddenSingles > 0)
            FilterChip(
              visualDensity: VisualDensity.compact,
              label: Text('Singles from albums $hiddenSingles'),
              selected: _albumSingles,
              onSelected: (v) => setState(() => _albumSingles = v),
            ),
        ],
      ),
    ];
    final visible = tree.nodes.where(_visible).toList();
    switch (_view) {
      case _View.radial:
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
              child: Column(children: header),
            ),
            Expanded(
              child: visible.isEmpty
                  ? const Center(
                      child: Text('Nothing to show with these filters.',
                          style: TextStyle(color: Palette.textDim, fontSize: 13)))
                  : RadialDiscography(
                      artist: tree.artist.name,
                      nodes: visible,
                      selected: _selected,
                      onSelect: (n) => setState(() => _selected = n),
                      photo: widget.photo?.call(),
                      cover: widget.cover,
                      tracks: widget.tracks,
                    ),
            ),
            _detail(tree),
          ],
        );
      case _View.timeline:
        final years = tree.timeline.entries
            .map((e) => MapEntry(e.key, {
                  for (final b in e.value.entries)
                    if (b.value.where(_visible).toList() case final ns when ns.isNotEmpty) b.key: ns
                }))
            .where((e) => e.value.isNotEmpty)
            .toList();
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
          children: [
            ...header,
            if (!_missing && owned == 0)
              const Padding(
                padding: EdgeInsets.only(top: 24),
                child: Text('Nothing here is in your collection yet.',
                    textAlign: TextAlign.center, style: TextStyle(color: Palette.textDim, fontSize: 13)),
              ),
            const SizedBox(height: 16),
            for (final (i, MapEntry(key: year, value: branches)) in years.indexed)
              _year(year, branches, tree, last: i == years.length - 1),
          ],
        );
      case _View.folders:
        final rows = <(String, TreeNode, double)>[
          for (final n in tree.nodes)
            for (final f in n.folders.entries) (f.key, n, f.value)
        ]..sort((a, b) => a.$1.toLowerCase().compareTo(b.$1.toLowerCase()));
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
          children: [
            ...header,
            const SizedBox(height: 16),
            if (rows.isEmpty)
              const Text('No folder is mapped to this artist\'s releases yet.',
                  textAlign: TextAlign.center, style: TextStyle(color: Palette.textDim, fontSize: 13)),
            for (final (folder, n, conf) in rows)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Glass(
                  padding: EdgeInsets.zero,
                  radius: 16,
                  child: ListTile(
                    leading: Icon(Icons.folder, color: branchColour(n.branch)),
                    title: Text(folder, maxLines: 2, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                    subtitle: Text(
                      '${n.group.title} (${n.group.year ?? '?'}) · ${n.branch.label} · ${(conf * 100).round()}%',
                      style: const TextStyle(color: Palette.textDim, fontSize: 12),
                    ),
                    onTap: () => setState(() {
                      _selected = n;
                      _view = _View.radial;
                      _shown.add(n.branch);
                    }),
                  ),
                ),
              ),
          ],
        );
    }
  }

  /// The panel under the radial graph: the selected release, what's in the
  /// folder of it, and its one action (confirm, or assign a folder).
  Widget _detail(DiscographyTree tree) {
    final n = _selected;
    final Widget child;
    if (n == null) {
      final owned = tree.nodes.where((x) => x.owned).length;
      child = Row(children: [
        const Icon(Icons.touch_app_outlined, color: Palette.textDim),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            '${tree.artist.name}: $owned of ${tree.nodes.length} releases in your collection. '
            'Tap an album for its details; tap a grey one to assign its folder.',
            style: const TextStyle(color: Palette.textDim, fontSize: 13),
          ),
        ),
      ]);
    } else {
      final (have, total) = widget.tracks?.call(n) ?? (0, null);
      final wait = n.owned ? (widget.waiting?.call(n) ?? 0) : 0;
      final best = n.folders.entries.fold<MapEntry<String, double>?>(
          null, (a, b) => a == null || b.value > a.value ? b : a);
      final cover = widget.cover?.call(n.group.id);
      child = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(SfRadius.md),
              child: SizedBox.square(
                dimension: 56,
                child: cover != null
                    ? Image.file(cover, fit: BoxFit.cover)
                    : Container(color: branchColour(n.branch).withValues(alpha: 0.25),
                        child: const Icon(Icons.album_outlined)),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(n.group.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                  const SizedBox(height: 2),
                  Text(
                    '${n.group.year ?? 'Year unknown'} · ${n.branch.label}'
                    '${total != null ? ' · $have of $total tracks' : (have > 0 ? ' · $have tracks' : '')}',
                    style: const TextStyle(color: Palette.textDim, fontSize: 12),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Close',
              icon: const Icon(Icons.close),
              onPressed: () => setState(() => _selected = null),
            ),
          ]),
          const SizedBox(height: 8),
          Text(
            n.owned
                ? '${best!.key} · ${(best.value * 100).round()}% match'
                    '${n.folders.length > 1 ? ' · ${n.folders.length} folders' : ''}'
                : 'Not in your collection. If you have it in a folder somewhere, assign it.',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Palette.textDim, fontSize: 12),
          ),
          if (n.editions.values.toSet() case final eds when eds.isNotEmpty)
            Text('Edition: ${eds.join(', ')}',
                maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Palette.textDim, fontSize: 12)),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            if (wait > 0 && widget.confirm != null)
              SfPill(
                label: 'Confirm $wait ${wait == 1 ? 'track' : 'tracks'}',
                icon: Icons.done_all,
                accent: true,
                onPressed: () async {
                  await widget.confirm!(context, n);
                  if (mounted) setState(() {});
                },
              ),
            if (widget.assign != null)
              SfPill(
                label: n.owned ? 'Assign another folder' : 'Assign a folder',
                icon: Icons.create_new_folder_outlined,
                accent: !n.owned,
                onPressed: () async {
                  final ok = await widget.assign!(context, n, tree.artist);
                  if (ok && mounted) _reload();
                },
              ),
          ]),
        ],
      );
    }
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
        child: Glass(padding: const EdgeInsets.all(14), child: child),
      ),
    );
  }

  /// One year on the trunk: a dot and the year, the trunk line running down
  /// beside its releases.
  Widget _year(int? year, Map<Branch, List<TreeNode>> branches, DiscographyTree tree, {required bool last}) {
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
                    for (final n in e.value) _node(n, tree),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _node(TreeNode n, DiscographyTree tree) {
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
              if (!n.owned && widget.assign != null) ...[
                const SizedBox(height: 8),
                SfPill(
                  label: 'Assign a folder',
                  icon: Icons.create_new_folder_outlined,
                  onPressed: () async {
                    final ok = await widget.assign!(context, n, tree.artist);
                    if (ok && mounted) _reload();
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

/// Assigning a folder to a missing album: the system folder picker, then
/// the folder's files matched to that album's track list. Says what
/// happened; true if the album lit up.
Future<bool> assignNode(BuildContext context, Tagger t, TreeNode n, MbArtist artist) async {
  final messenger = ScaffoldMessenger.of(context);
  final dir = await FilePicker.getDirectoryPath(dialogTitle: 'Folder with ${n.group.title}');
  if (dir == null) return false;
  final problem = await t.assignFolder(dir, n, artist);
  final (have, total) = t.tracksOf(n);
  messenger.showSnackBar(SnackBar(
    content: Text(problem ??
        '${n.group.title}: $have${total == null ? '' : ' of $total'} tracks matched. '
            'Confirm them from the album to save the tags.'),
  ));
  return problem == null;
}
