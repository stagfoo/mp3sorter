import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import '../core/store.dart';
import 'settings_screen.dart';
import 'shelf.dart';
import 'library_screen.dart';
import 'tagger.dart';
import 'theme.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  Directory? _appDir;
  Settings? _settings;
  Journal? _journal;
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final dir = await getApplicationSupportDirectory();
    final settings = await Settings.load(dir);
    final journal = await Journal.load(dir);
    if (!mounted) return;
    setState(() {
      _appDir = dir;
      _settings = settings;
      _journal = journal;
    });
  }

  /// Retagging files anywhere in shared storage needs "All files access",
  /// which Android only grants from its own settings screen. Asked for when
  /// a folder is opened, not at launch.
  Future<bool> _ensureStorageAccess() async {
    if (!Platform.isAndroid) return true;
    if (await Permission.manageExternalStorage.isGranted) return true;
    final status = await Permission.manageExternalStorage.request();
    if (status.isGranted) return true;
    if (!mounted) return false;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Storage access needed'),
        content: const Text(
          'Writing tags into your music files needs the "All files access" '
          'permission. Android only grants it from its own settings screen.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Not now'),
          ),
          FilledButton(
            onPressed: () {
              openAppSettings();
              Navigator.of(context).pop();
            },
            child: const Text('Open settings'),
          ),
        ],
      ),
    );
    return false;
  }

  Future<void> _pick() async {
    if (!await _ensureStorageAccess()) return;
    final path = await FilePicker.getDirectoryPath(
      dialogTitle: 'Choose a folder to tag',
    );
    if (path != null) await _open(path);
  }

  Future<void> _open(String path) async {
    if (!Directory(path).existsSync()) {
      await _problem(
        mood: 'error',
        title: 'That folder isn\'t there',
        message: 'If it\'s on an SD card, check the card is mounted, then '
            'try again.\n$path',
      );
      return;
    }
    if (!await _ensureStorageAccess()) return;
    final settings = _settings!;
    setState(() => _opening = true);
    try {
      final Tagger tagger;
      try {
        tagger = await Tagger.open(
          appDir: _appDir!,
          settings: settings,
          journal: _journal!,
          root: path,
        );
      } catch (e) {
        // Shown in full: on a phone, this text is the only diagnosis.
        await _problem(
          mood: 'error',
          title: 'Couldn\'t read that folder',
          message: '$e',
        );
        return;
      }
      settings.touchFolder(path);
      await settings.save();
      if (!mounted) return;
      if (tagger.queue.isEmpty) {
        tagger.dispose();
        await _problem(
          mood: 'empty',
          title: 'No music in there',
          message: settings.includeSubfolders
              ? 'No MP3, Opus, Ogg, FLAC, M4A or WAV files in that folder or '
                  'its subfolders.'
              : 'No audio files directly in that folder. Switch on Include '
                  'subfolders in Settings to look inside its folders too.',
        );
        return;
      }
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => LibraryScreen(tagger: tagger),
      ));
      tagger.dispose();
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  /// A problem, with the critter: what happened and what to do about it.
  Future<void> _problem({
    required String mood,
    required String title,
    required String message,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: Palette.bgTop,
      builder: (context) => SafeArea(
        child: CritterState(
          mood: mood,
          title: title,
          message: message,
          size: 90,
          actions: [
            FilledButton(
              onPressed: () {
                Navigator.of(context).pop();
                _pick();
              },
              child: const Text('Choose a folder'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => SettingsScreen(settings: _settings!),
    ));
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final settings = _settings;
    return Backdrop(
      child: Scaffold(
        appBar: AppBar(
          title: const Text('MP3 Sorter',
              style: TextStyle(fontWeight: FontWeight.w700)),
          actions: [
            IconButton(
              tooltip: 'Settings',
              icon: const Icon(Icons.settings_outlined),
              onPressed: settings == null ? null : _openSettings,
            ),
          ],
        ),
        body: settings == null
            ? const CritterLoading()
            : ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                children: [
                  Glass(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Open a folder: see each artist\'s discography, '
                          'confirm whole albums, and swipe what\'s left.',
                          style: TextStyle(
                              fontSize: 20, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 10),
                        const _Legend(
                            icon: Icons.arrow_forward,
                            color: Palette.save,
                            text: 'Right — save the tags'),
                        const _Legend(
                            icon: Icons.arrow_back,
                            color: Palette.skip,
                            text: 'Left — skip, leave the file alone'),
                        const _Legend(
                            icon: Icons.arrow_upward,
                            color: Palette.batch,
                            text: 'Up — save, and give the rest of its album '
                                'the same album details'),
                        const SizedBox(height: 6),
                        const Text(
                          'Empty fields are filled from the folder, the '
                          'filenames and the other tracks, each with where it '
                          'came from. Only changed fields are written, other '
                          'tags and covers are kept, and every save can be '
                          'undone.',
                          style:
                              TextStyle(color: Palette.textDim, fontSize: 13),
                        ),
                        const SizedBox(height: 16),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            onPressed: _opening ? null : _pick,
                            icon: _opening
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2))
                                : const Icon(Icons.folder_open),
                            label: const Text('Choose a folder'),
                          ),
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Include subfolders'),
                          value: settings.includeSubfolders,
                          onChanged: (v) async {
                            setState(() => settings.includeSubfolders = v);
                            await settings.save();
                          },
                        ),
                      ],
                    ),
                  ),
                  if (settings.recentFolders.isNotEmpty) ...[
                    const Padding(
                      padding: EdgeInsets.fromLTRB(4, 24, 4, 8),
                      child: Text('Recent',
                          style: TextStyle(color: Palette.textDim)),
                    ),
                    for (final f in settings.recentFolders)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Glass(
                          padding: EdgeInsets.zero,
                          radius: 16,
                          child: ListTile(
                            leading: const Icon(Icons.folder_outlined),
                            title: Text(f.split('/').last),
                            subtitle: Text(f,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    color: Palette.textDim, fontSize: 12)),
                            onTap: _opening ? null : () => _open(f),
                          ),
                        ),
                      ),
                  ],
                  if (settings.recentFolders.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 24),
                      child: CritterState(
                        mood: 'empty',
                        title: 'No folders yet',
                        message: 'Pick a folder of music above: an album, an '
                            'artist, or the whole collection.',
                        size: 90,
                      ),
                    ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        settings.onlineLookups ? Icons.cloud_done_outlined : Icons.cloud_off_outlined,
                        size: 16,
                        color: Palette.textDim,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        settings.onlineLookups ? 'Online lookups on' : 'Offline: online lookups are off',
                        style: const TextStyle(color: Palette.textDim, fontSize: 12),
                      ),
                    ],
                  ),
                ],
              ),
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.icon, required this.color, required this.text});
  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 10),
          Expanded(child: Text(text)),
        ],
      ),
    );
  }
}
