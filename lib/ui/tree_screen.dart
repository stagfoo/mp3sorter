import 'package:flutter/material.dart';
import 'package:stagfoo_design/stagfoo_design.dart';

import '../core/discography_tree.dart';
import 'review_sheet.dart' show confidenceColour;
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
  });

  /// From a [Tagger]: its tree for [artist], online state and switch.
  factory TreeScreen.of(Tagger t, String artist) => TreeScreen(
        artist: artist,
        load: () => t.treeFor(artist),
        online: () => t.settings.onlineLookups,
        goOnline: () => t.setOnline(true),
      );

  final String artist;
  final Future<DiscographyTree?> Function() load;
  final bool Function() online;
  final Future<void> Function() goOnline;

  @override
  State<TreeScreen> createState() => _TreeScreenState();
}

class _TreeScreenState extends State<TreeScreen> {
  late Future<DiscographyTree?> _tree = widget.load();

  /// Branches shown; studio albums and EPs to start, as the trunk most
  /// people mean by "discography". Singles and live releases run to dozens.
  final Set<Branch> _shown = {Branch.studio, Branch.ep};

  void _reload() => setState(() => _tree = widget.load());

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
            if (tree == null) return _missing();
            return _body(tree);
          },
        ),
      ),
    );
  }

  Widget _missing() {
    final online = widget.online();
    return Center(
      child: CritterState(
        mood: online ? 'sad' : 'offline',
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
    final cov = tree.coverage();
    final years = tree.timeline.entries
        .map((e) => MapEntry(e.key, {
              for (final b in e.value.entries)
                if (_shown.contains(b.key)) b.key: b.value
            }))
        .where((e) => e.value.isNotEmpty)
        .toList();
    final shown = tree.nodes.where((n) => _shown.contains(n.branch));
    final owned = shown.where((n) => n.owned).length;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
      children: [
        Text(
          owned == 0
              ? 'None of this artist\'s releases matched a folder yet.'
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
            ],
          ),
        ),
      ),
    );
  }
}
