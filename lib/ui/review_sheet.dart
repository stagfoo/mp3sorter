/// The sheets that show suggestions before anything is written: the album
/// review (what a swipe-up would change on each track, with a tick per
/// track) and "why" (every value the evidence offers for one field, and
/// where each came from).
library;

import 'package:flutter/material.dart';
import 'package:stagfoo_design/stagfoo_design.dart';

import '../core/batch.dart';
import '../core/evidence.dart';
import '../core/library.dart' show splitPath;
import 'theme.dart';

String _show(Object? v) => v == null ? '—' : '$v';

/// What the person approved on the album review.
class ReviewResult {
  const ReviewResult(this.plan);
  final List<BatchChange> plan;
}

/// Shows the batch plan. [replan] rebuilds it when "replace different
/// values" is switched (it changes what the plan contains).
Future<ReviewResult?> showAlbumReview(
  BuildContext context, {
  required String album,
  required List<BatchChange> plan,
  required Future<List<BatchChange>> Function(bool replaceDifferent) replan,
}) {
  return showModalBottomSheet<ReviewResult>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _AlbumReview(album: album, plan: plan, replan: replan),
  );
}

class _AlbumReview extends StatefulWidget {
  const _AlbumReview({
    required this.album,
    required this.plan,
    required this.replan,
  });
  final String album;
  final List<BatchChange> plan;
  final Future<List<BatchChange>> Function(bool) replan;

  @override
  State<_AlbumReview> createState() => _AlbumReviewState();
}

class _AlbumReviewState extends State<_AlbumReview> {
  late List<BatchChange> plan = widget.plan;
  late Set<String> ticked = {
    for (final c in plan)
      if (!c.isNoop) c.path,
  };
  bool replace = false;
  bool working = false;

  int get conflicts => plan.where((c) => c.conflicts.isNotEmpty).length;

  Future<void> _toggleReplace(bool v) async {
    setState(() => working = true);
    final p = await widget.replan(v);
    if (!mounted) return;
    setState(() {
      replace = v;
      plan = p;
      ticked = {
        for (final c in p)
          if (!c.isNoop && (ticked.contains(c.path) || c.conflicts.isNotEmpty))
            c.path,
      };
      working = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final m = SfMood.of(context);
    final changing = plan.where((c) => ticked.contains(c.path)).length;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.8,
      maxChildSize: 0.95,
      builder: (context, scroll) => Container(
        decoration: BoxDecoration(
          color: m.bgAlt,
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(SfRadius.lg),
          ),
          border: Border.all(color: m.rim, width: SfBorder.rim),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Give the rest of the album these details?',
                      style: SfTheme.style(
                        SfTypeScale.heading,
                        color: m.ink,
                        family: m.font,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${plan.length} more ${plan.length == 1 ? 'track' : 'tracks'} of '
                      '${widget.album}. Empty fields are filled; '
                      '${conflicts == 0 ? 'none of them says anything different.' : '$conflicts already ${conflicts == 1 ? 'has' : 'have'} different values and keep${conflicts == 1 ? 's' : ''} them unless you switch on Replace.'}',
                      style: SfTheme.style(SfTypeScale.small, color: m.inkSoft),
                    ),
                  ],
                ),
              ),
              if (conflicts > 0)
                SwitchListTile(
                  title: const Text('Replace different values'),
                  subtitle: const Text(
                    'Off: a track that already names another album keeps it.',
                  ),
                  value: replace,
                  onChanged: working ? null : _toggleReplace,
                ),
              const Divider(height: 1),
              Expanded(
                child: ListView.builder(
                  controller: scroll,
                  itemCount: plan.length,
                  itemBuilder: (context, i) {
                    final c = plan[i];
                    final name = splitPath(c.path).$2;
                    final lines = [
                      for (final f in c.changed)
                        '${fieldLabel(f)}: ${_show(fieldOf(c.before, f))} → ${_show(fieldOf(c.after, f))}'
                        '${c.respelled.containsKey(f) ? ' (same name, one spelling)' : ''}',
                      for (final e in c.conflicts.entries)
                        if (!c.changed.contains(e.key))
                          '${fieldLabel(e.key)} kept: ${e.value.$1} (not ${e.value.$2})',
                    ];
                    return CheckboxListTile(
                      value: ticked.contains(c.path),
                      onChanged: c.isNoop
                          ? null
                          : (v) => setState(
                              () => v == true
                                  ? ticked.add(c.path)
                                  : ticked.remove(c.path),
                            ),
                      title: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        lines.isEmpty ? 'Nothing to change' : lines.join('\n'),
                        style: TextStyle(
                          color: c.conflicts.isNotEmpty && !replace
                              ? Palette.batch
                              : Palette.textDim,
                          fontSize: 12,
                        ),
                      ),
                    );
                  },
                ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: Row(
                    children: [
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('Cancel'),
                      ),
                      const Spacer(),
                      FilledButton(
                        onPressed: working
                            ? null
                            : () => Navigator.of(context).pop(
                                ReviewResult([
                                  for (final c in plan)
                                    if (ticked.contains(c.path)) c,
                                ]),
                              ),
                        child: Text('Save this + $changing'),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Every value the evidence offers for [field], with its confidence and
/// sources. Returns the value picked (or null when dismissed).
Future<(Object?,)?> showWhy(
  BuildContext context, {
  required Field field,
  required List<Belief> beliefs,
  required Object? current,
}) {
  return showModalBottomSheet<(Object?,)>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (context) {
      final m = SfMood.of(context);
      return Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.7,
        ),
        decoration: BoxDecoration(
          color: m.bgAlt,
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(SfRadius.lg),
          ),
          border: Border.all(color: m.rim, width: SfBorder.rim),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: SafeArea(
            top: false,
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
              children: [
                Text(
                  '${fieldLabel(field)}: where the suggestions come from',
                  style: SfTheme.style(
                    SfTypeScale.heading,
                    color: m.ink,
                    family: m.font,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Tap one to use it. The card shows the best one when it is sure enough.',
                  style: SfTheme.style(SfTypeScale.small, color: m.inkSoft),
                ),
                const SizedBox(height: 8),
                for (final b in beliefs)
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                    leading: _Confidence(b.probability),
                    title: Text(
                      '${b.value}',
                      style: TextStyle(
                        fontWeight: b.value == current
                            ? FontWeight.w800
                            : FontWeight.w500,
                      ),
                    ),
                    subtitle: Text(
                      b.reasons.join('\n'),
                      style: const TextStyle(
                        color: Palette.textDim,
                        fontSize: 12,
                      ),
                    ),
                    onTap: () => Navigator.of(context).pop((b.value,)),
                  ),
                if (current != null)
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                    leading: const Icon(
                      Icons.backspace_outlined,
                      color: Palette.textDim,
                    ),
                    title: const Text('Leave it empty'),
                    onTap: () => Navigator.of(context).pop((null,)),
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// A small ring with the percentage in it.
class _Confidence extends StatelessWidget {
  const _Confidence(this.p);
  final double p;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 40,
    height: 40,
    child: Stack(
      alignment: Alignment.center,
      children: [
        CircularProgressIndicator(
          value: p,
          strokeWidth: 3,
          color: confidenceColour(p),
          backgroundColor: Palette.glassBorder,
        ),
        Text(
          '${(p * 100).round()}',
          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
        ),
      ],
    ),
  );
}

/// Green when sure, yellow when middling, pink when it's a guess.
Color confidenceColour(double p) =>
    p >= 0.85 ? Palette.save : (p >= 0.6 ? Palette.batch : Palette.skip);
