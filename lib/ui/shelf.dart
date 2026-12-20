/// The parts every Stagfoo shelf app shares: the mascot and its state
/// screens, the links out (privacy, feedback, launch page), and the
/// manifesto the app is built to.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:stagfoo_design/stagfoo_design.dart';
import 'package:url_launcher/url_launcher.dart';

import 'theme.dart';

/// The mascot's key in stagfoo-design's tokens.json (pinned: #981744).
const critterName = 'mp3sorter';

const privacyPolicyUrl = 'https://stagfoo.com/privacy/mp3sorter';
const feedbackUrl = 'https://stagfoo.com/mp3sorter/feedback';
const launchPageUrl = 'https://stagfoo.com/mp3sorter/';
const sourceUrl = 'https://github.com/stagfoo/mp3sorter';

/// Opens [url] in the browser; says where to go if there isn't one.
Future<void> openLink(BuildContext context, String url) async {
  final messenger = ScaffoldMessenger.of(context);
  final ok = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication)
      .catchError((_) => false);
  if (!ok) {
    messenger.showSnackBar(SnackBar(content: Text('No browser found. Visit $url')));
  }
}

/// A state screen with MP3 Sorter's critter: critter, heading, one line,
/// and the action that gets out of the state.
class CritterState extends StatelessWidget {
  const CritterState({
    super.key,
    required this.mood,
    required this.title,
    this.message,
    this.say,
    this.actions = const [],
    this.size = 110,
  });

  final String mood;
  final String title;
  final String? message;
  final String? say;
  final List<Widget> actions;
  final double size;

  @override
  Widget build(BuildContext context) => SfStateView(
        name: critterName,
        mood: mood,
        title: title,
        message: message,
        say: say,
        actions: actions,
        critterSize: size,
      );
}

/// "Opening…" with the critter, shown only once a wait passes [delay], so a
/// quick folder doesn't flash it.
class CritterLoading extends StatefulWidget {
  const CritterLoading({super.key, this.message, this.delay = const Duration(seconds: 1)});
  final String? message;
  final Duration delay;

  @override
  State<CritterLoading> createState() => _CritterLoadingState();
}

class _CritterLoadingState extends State<CritterLoading> {
  Timer? _t;
  bool _show = false;

  @override
  void initState() {
    super.initState();
    _t = Timer(widget.delay, () {
      if (mounted) setState(() => _show = true);
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _show
      ? CritterState(mood: 'loading', title: 'Reading the folder…', message: widget.message)
      : const SizedBox.shrink();
}

/// The Stagfoo manifesto's eight principles (as Al set them, 9 Dec 2026),
/// each with what it means in this app.
const List<(String, String)> kManifesto = [
  (
    'Be honest about what the app is doing',
    'Every suggestion says where it came from and how sure it is. When it '
        'asks MusicBrainz, the card says so while it waits.'
  ),
  (
    'Internet only when necessary, and off by default',
    'Online lookups start switched off. Tap them on, they fetch and cache, '
        'and a folder looked up once works offline afterwards. Fingerprinting '
        'is a separate switch.'
  ),
  (
    'File first',
    'Your music files are the library. Tags go into the files themselves; '
        'there is no account and no database of yours anywhere else.'
  ),
  (
    'Avoid a cloud middleman',
    'It talks to MusicBrainz (and Discogs or AcoustID, only if you add a key) '
        'directly. There is no Stagfoo server in between.'
  ),
  (
    'Rituals, not automation',
    'One card at a time, with the track playing. It suggests and fills empty '
        'fields; you swipe. Nothing is rewritten in the background.'
  ),
  (
    'No ads, no tracking',
    'None, and no analytics either.'
  ),
  (
    'Your agency over retention',
    'No streaks, no nags. Close it halfway through a folder and it remembers '
        'where you were; that is all.'
  ),
  (
    'So good you never need to rebuy it',
    'Only changed fields are written, other tags survive byte for byte, and '
        'every save can be undone exactly.'
  ),
];

class ManifestoScreen extends StatelessWidget {
  const ManifestoScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final m = SfMood.of(context);
    return Backdrop(
      child: Scaffold(
        appBar: AppBar(title: const Text('How it is made')),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            Text(
              'MP3 Sorter is one of the Stagfoo shelf apps, built to the same '
              'eight principles.',
              style: SfTheme.style(SfTypeScale.body, color: m.inkSoft),
            ),
            const SizedBox(height: 12),
            for (var i = 0; i < kManifesto.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Glass(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${i + 1}', style: SfTheme.style(SfTypeScale.label, color: Palette.accent)),
                      const SizedBox(height: 4),
                      Text(kManifesto[i].$1,
                          style: SfTheme.style(SfTypeScale.heading, color: m.ink, family: m.font)),
                      const SizedBox(height: 6),
                      Text(kManifesto[i].$2, style: SfTheme.style(SfTypeScale.small, color: m.inkSoft)),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 8),
            const Center(child: SfCritter(name: critterName, mood: 'happy', size: 64)),
          ],
        ),
      ),
    );
  }
}
