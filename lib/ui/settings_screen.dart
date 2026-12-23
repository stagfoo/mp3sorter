import 'package:flutter/material.dart';
import 'package:stagfoo_design/stagfoo_design.dart';

import '../core/store.dart';
import '../core/version.dart';
import 'shelf.dart';
import 'theme.dart';

/// Settings, laid out like every Stagfoo app's: uppercase section labels,
/// each section's rows on one card, an external-link icon on any row that
/// leaves the app. The app's own sections first, then Privacy, then About.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.settings});
  final Settings settings;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  Settings get s => widget.settings;

  Future<void> _save() async {
    await s.save();
    if (mounted) setState(() {});
  }

  Future<String?> _askKey({
    required String title,
    required String help,
    required String current,
    required String label,
  }) {
    final c = TextEditingController(text: current);
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(help, style: const TextStyle(color: Palette.textDim)),
            const SizedBox(height: 12),
            TextField(controller: c, decoration: InputDecoration(labelText: label)),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.of(context).pop(c.text.trim()), child: const Text('Save')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pct = (s.autofillThreshold * 100).round();
    return Backdrop(
      child: Scaffold(
        appBar: AppBar(title: const Text('Settings')),
        body: ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            _Section('Suggestions', [
              ListTile(
                leading: const Icon(Icons.auto_fix_high_outlined),
                title: const Text('Fill empty fields at'),
                subtitle: const Text(
                  'A suggestion this sure or surer fills an empty field on the '
                  'card. Below it, it is offered but left empty. Filled fields '
                  'never replace what a file already says.',
                ),
                trailing: Text('$pct%', style: SfTheme.style(SfTypeScale.label, color: Palette.text)),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                child: Slider(
                  min: 0.3,
                  max: 0.99,
                  value: s.autofillThreshold,
                  label: '$pct%',
                  onChanged: (v) => setState(() => s.autofillThreshold = v),
                  onChangeEnd: (_) => _save(),
                ),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.account_tree_outlined),
                title: const Text('Include subfolders'),
                subtitle: const Text('Open a whole artist or collection at once.'),
                value: s.includeSubfolders,
                onChanged: (v) {
                  s.includeSubfolders = v;
                  _save();
                },
              ),
            ]),
            _Section('Online', [
              SwitchListTile(
                key: const ValueKey('online'),
                secondary: const Icon(Icons.cloud_outlined),
                title: const Text('Look things up online'),
                subtitle: const Text(
                  'MusicBrainz: searches by title, and matches album folders to '
                  'the artist\'s discography; album covers from the Cover Art '
                  'Archive and artist photos from Deezer. Sends titles and names, '
                  'nothing else. Answers are cached, so it works offline afterwards.',
                ),
                value: s.onlineLookups,
                onChanged: (v) {
                  s.onlineLookups = v;
                  _save();
                },
              ),
              SwitchListTile(
                secondary: const Icon(Icons.graphic_eq),
                title: const Text('Fingerprint tracks (AcoustID)'),
                subtitle: Text(s.acoustIdKey.isEmpty
                    ? 'Needs an AcoustID application key, below.'
                    : 'Decodes the first two minutes of a track on this phone '
                        'and sends only the fingerprint to AcoustID.'),
                value: s.acoustIdEnabled && s.acoustIdKey.isNotEmpty,
                onChanged: s.acoustIdKey.isEmpty
                    ? null
                    : (v) {
                        s.acoustIdEnabled = v;
                        _save();
                      },
              ),
              ListTile(
                leading: const Icon(Icons.key_outlined),
                title: const Text('AcoustID key'),
                subtitle: Text(s.acoustIdKey.isEmpty ? 'Not set' : 'Set'),
                onTap: () async {
                  final k = await _askKey(
                    title: 'AcoustID application key',
                    help: 'Free: register an application at acoustid.org/new-application.',
                    current: s.acoustIdKey,
                    label: 'Key',
                  );
                  if (k == null) return;
                  s.acoustIdKey = k;
                  if (k.isEmpty) s.acoustIdEnabled = false;
                  await _save();
                },
              ),
              ListTile(
                leading: const Icon(Icons.album_outlined),
                title: const Text('Discogs token'),
                subtitle: Text(s.discogsToken.isEmpty
                    ? 'Optional: another discography to match albums against'
                    : 'Set'),
                onTap: () async {
                  final k = await _askKey(
                    title: 'Discogs personal token',
                    help: 'Free: discogs.com → Settings → Developers → Generate token.',
                    current: s.discogsToken,
                    label: 'Token',
                  );
                  if (k == null) return;
                  s.discogsToken = k;
                  await _save();
                },
              ),
              ListTile(
                leading: const Icon(Icons.sell_outlined),
                title: const Text('Last.fm key'),
                subtitle: Text(s.lastFmKey.isEmpty ? 'Optional: genre suggestions' : 'Set'),
                onTap: () async {
                  final k = await _askKey(
                    title: 'Last.fm API key',
                    help: 'Free: get one at last.fm/api.',
                    current: s.lastFmKey,
                    label: 'API key',
                  );
                  if (k == null) return;
                  s.lastFmKey = k;
                  await _save();
                },
              ),
            ]),
            _Section('Privacy', [
              const ListTile(
                leading: Icon(Icons.lock_outline),
                title: Text('Your music stays on this phone'),
                subtitle: Text(
                  'No account, no ads, no analytics. Files are never uploaded. '
                  'Online lookups, when switched on, send only names and '
                  'titles (and a fingerprint, if you turn that on).',
                ),
              ),
              ListTile(
                key: const ValueKey('privacy-policy'),
                leading: const Icon(Icons.policy_outlined),
                title: const Text('Privacy policy'),
                subtitle: const Text('Opens in your browser.'),
                trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                onTap: () => openLink(context, privacyPolicyUrl),
              ),
            ]),
            _Section('About', [
              const ListTile(
                leading: Icon(Icons.info_outline_rounded),
                title: Text('Version'),
                trailing: Text(kAppVersion, style: TextStyle(color: Palette.textDim)),
              ),
              ListTile(
                key: const ValueKey('manifesto'),
                leading: const Icon(Icons.favorite_outline),
                title: const Text('How it is made'),
                subtitle: const Text('The Stagfoo manifesto, and what it means here.'),
                onTap: () => Navigator.of(context)
                    .push(MaterialPageRoute<void>(builder: (_) => const ManifestoScreen())),
              ),
              ListTile(
                key: const ValueKey('feedback'),
                leading: const Icon(Icons.chat_bubble_outline_rounded),
                title: const Text('Send feedback'),
                subtitle: const Text('Ideas, bugs, anything. Opens a short form in your browser.'),
                trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                onTap: () => openLink(context, feedbackUrl),
              ),
              ListTile(
                leading: const Icon(Icons.public),
                title: const Text('Website'),
                subtitle: const Text('stagfoo.com/mp3sorter'),
                trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                onTap: () => openLink(context, launchPageUrl),
              ),
            ]),
            const SizedBox(height: 16),
            const Center(child: Critter3D(mood: 'idle', size: 56)),
          ],
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.title, this.children);
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
              child: Semantics(
                header: true,
                child: Text(title.toUpperCase(), style: SfTheme.style(SfTypeScale.label, color: Palette.textDim)),
              ),
            ),
            Glass(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(children: children),
            ),
          ],
        ),
      );
}
