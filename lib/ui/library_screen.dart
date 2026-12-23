import 'package:flutter/material.dart';
import 'package:stagfoo_design/stagfoo_design.dart';

import 'shelf.dart';
import 'swipe_screen.dart';
import 'tagger.dart';
import 'theme.dart';
import 'tree_screen.dart';

/// The opened folder as a library (tk-521f): its artists, each opening onto
/// their discography tree, where matched albums are confirmed in bulk. The
/// swipe is what's left: the tracks the tree couldn't place with confidence.
class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key, required this.tagger});
  final Tagger tagger;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  Tagger get t => widget.tagger;

  @override
  void initState() {
    super.initState();
    t.addListener(_changed);
    () async {
      await t.scanLibrary();
      await t.prepareAlbums();
    }();
  }

  @override
  void dispose() {
    t.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _swipe({bool leftoversOnly = true}) async {
    final left = t.leftovers.toSet();
    t.focus(leftoversOnly ? left.contains : null);
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => SwipeScreen(tagger: t)));
    await t.player.stop();
    t.focus(null);
  }

  Future<void> _tree(LibraryArtist a) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => TreeScreen.of(t, a.name)));
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final artists = t.artists;
    final title = t.root.split('/').last;
    return Backdrop(
      child: Scaffold(
        appBar: AppBar(
          title: Text(title),
          actions: [
            if (t.canUndo)
              IconButton(
                tooltip: 'Undo the last save',
                icon: const Icon(Icons.undo),
                onPressed: t.busy ? null : () => t.undo(show: false),
              ),
          ],
        ),
        body: artists == null ? _scanning() : _body(artists),
      ),
    );
  }

  Widget _scanning() {
    final p = t.scanProgress;
    return CritterLoading(
      message: p == null ? null : 'Reading folder ${p.$1 + 1} of ${p.$2}',
    );
  }

  Widget _body(List<LibraryArtist> artists) {
    final left = t.leftovers;
    final pending = t.queue.where(t.session.isPending).length;
    final placed = pending - left.length;
    final prep = t.prepProgress;
    final progress = t.batchProgress;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
      children: [
        Glass(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                pending == 0
                    ? 'Every track here is done.'
                    : '$placed of $pending waiting tracks are placed on an album.',
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              Text(
                t.settings.onlineLookups
                    ? 'Open an artist to see their discography and confirm whole albums. '
                        'What the tree can\'t place is left for the swipe.'
                    : 'Online lookups are off, so nothing can be matched to a discography '
                        'yet (albums looked up before still are). Everything is in the swipe.',
                style: const TextStyle(color: Palette.textDim, fontSize: 13),
              ),
              if (prep != null) ...[
                const SizedBox(height: 10),
                LinearProgressIndicator(value: prep.$2 == 0 ? null : prep.$1 / prep.$2),
                const SizedBox(height: 4),
                Text('Matching albums: folder ${prep.$1 + 1} of ${prep.$2}',
                    style: const TextStyle(color: Palette.textDim, fontSize: 12)),
              ],
              if (progress != null) ...[
                const SizedBox(height: 10),
                LinearProgressIndicator(value: progress.$1 / progress.$2),
              ],
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (left.isNotEmpty)
                    SfPill(
                      label: 'Sort ${left.length} leftover${left.length == 1 ? '' : 's'}',
                      icon: Icons.swipe,
                      accent: true,
                      onPressed: _swipe,
                    ),
                  if (!t.settings.onlineLookups)
                    SfPill(
                      label: 'Go online',
                      icon: Icons.cloud_outlined,
                      onPressed: () => t.setOnline(true),
                    ),
                  if (placed > 0)
                    SfPill(
                      label: 'Swipe through all $pending',
                      onPressed: () => _swipe(leftoversOnly: false),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (artists.isEmpty)
          const CritterState(
            mood: 'empty',
            title: 'No artists found',
            message: 'None of these tracks names an artist in its tags, folder or filename. '
                'The swipe is the way through them.',
            size: 90,
          ),
        for (final a in artists) _artist(a),
      ],
    );
  }

  Widget _artist(LibraryArtist a) {
    final waiting = a.paths.where(t.session.isPending).toList();
    final placed = waiting.where(t.isPlaced).length;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Glass(
        padding: EdgeInsets.zero,
        radius: 16,
        child: ListTile(
          leading: const Icon(Icons.account_tree_outlined),
          title: Text(a.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            waiting.isEmpty
                ? '${a.paths.length} tracks, all done'
                : '${a.paths.length} tracks · $placed of ${waiting.length} waiting placed',
            style: const TextStyle(color: Palette.textDim, fontSize: 12),
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _tree(a),
        ),
      ),
    );
  }
}
