import 'package:flutter/material.dart';
import 'package:stagfoo_design/stagfoo_design.dart';

import 'artist_bubbles.dart';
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
      await _prep();
    }();
  }

  @override
  void dispose() {
    t.removeListener(_changed);
    super.dispose();
  }

  /// The online prep: albums matched, then artist photos. Nothing runs
  /// while online lookups are off.
  Future<void> _prep() async {
    await t.prepareAlbums();
    await t.refreshCompletion();
    await t.prepareArt();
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

  Future<void> _tree(String name) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => TreeScreen.of(t, name)));
    if (mounted) setState(() {});
  }

  /// "Add artist": typed in, their discography and photo fetched now when
  /// online; the bubble shows grey until folders are assigned to albums.
  Future<void> _add() async {
    final ctl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add an artist'),
        content: TextField(
          controller: ctl,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Artist name'),
          onSubmitted: (v) => Navigator.of(context).pop(v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.of(context).pop(ctl.text), child: const Text('Add')),
        ],
      ),
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    if (t.settings.onlineLookups) {
      messenger.showSnackBar(SnackBar(content: Text('Downloading ${name.trim()}\'s discography…')));
    }
    final a = await t.addArtist(name);
    if (!mounted) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(
      content: Text(t.settings.onlineLookups
          ? (t.completionOf(a) == null
              ? 'Added ${a.name}, but MusicBrainz has no discography for that name.'
              : 'Added ${a.name}. Tap it, then a grey album, to assign its folder.')
          : 'Added ${a.name}. Go online to download their discography.'),
    ));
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
      message: p == null ? null : 'Reading folder ${p.$1} of ${p.$2}',
    );
  }

  Widget _body(List<LibraryArtist> artists) {
    final left = t.leftovers;
    final pending = t.queue.where(t.session.isPending).length;
    final placed = pending - left.length;
    final prep = t.prepProgress;
    final progress = t.batchProgress;
    final scan = t.scanProgress;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
      children: [
        // Artists show as the scan finds them (tk-328d); the scan carries on here.
        if (scan != null) ...[
          Text('Still reading folders: ${scan.$1} of ${scan.$2}. Artists appear as they\'re found.',
              style: const TextStyle(color: Palette.textDim, fontSize: 13)),
          const SizedBox(height: 6),
          LinearProgressIndicator(value: scan.$2 == 0 ? null : scan.$1 / scan.$2),
          const SizedBox(height: 12),
        ],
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
              if (t.artProgress case (final i, final n)) ...[
                const SizedBox(height: 10),
                LinearProgressIndicator(value: n == 0 ? null : i / n),
                const SizedBox(height: 4),
                Text('Artist photos: ${i + 1} of $n',
                    style: const TextStyle(color: Palette.textDim, fontSize: 12)),
              ],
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
                      onPressed: () async {
                        await t.setOnline(true);
                        await _prep();
                      },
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
          CritterState(
            mood: 'empty',
            title: 'No artists found',
            message: 'None of these tracks names an artist in its tags, folder or filename. '
                'The swipe is the way through them, or add an artist by hand.',
            size: 90,
            actions: [SfPill(label: 'Add artist', icon: Icons.add, onPressed: _add)],
          )
        else ...[
          const Text(
            'Bigger bubbles: more of the artist on an album. The ring: how much of their discography you have.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Palette.textDim, fontSize: 12),
          ),
          const SizedBox(height: 12),
          BubblePack(
            artists: [for (final a in artists) _bubble(a)],
            onTap: (b) => _tree(b.name),
            onAdd: _add,
          ),
        ],
      ],
    );
  }

  BubbleArtist _bubble(LibraryArtist a) => BubbleArtist(
        name: a.name,
        tracks: a.paths.length,
        owned: t.ownedTracks(a),
        photo: t.art.artistCached(a.name),
        completion: t.completionOf(a),
        added: a.added,
      );
}
