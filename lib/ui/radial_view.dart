import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:stagfoo_design/stagfoo_design.dart';

import '../core/discography_tree.dart';
import 'theme.dart';

/// The colour of a branch's connector lines and node rims: the design
/// system's tag cycle, in branch order, so the chips double as the legend.
Color branchColour(Branch b) =>
    b == Branch.other ? Palette.textDim : SfNeon.tagCycle[b.index % SfNeon.tagCycle.length];

/// Where each node sits around the artist: angles grouped by branch (with a
/// gap between branches), oldest first within one; a second ring takes
/// every other node when there are too many for one.
class RadialLayout {
  RadialLayout(List<TreeNode> visible) {
    final byBranch = <Branch, List<TreeNode>>{};
    for (final n in visible) {
      byBranch.putIfAbsent(n.branch, () => []).add(n);
    }
    final branches = byBranch.keys.toList()..sort((a, b) => a.index.compareTo(b.index));
    for (final b in branches) {
      byBranch[b]!.sort((x, y) => (x.group.year ?? 9999).compareTo(y.group.year ?? 9999));
    }
    final gaps = branches.length > 1 ? branches.length : 0;
    final slots = visible.length + gaps;
    twoRings = slots > 18;
    final spacing = twoRings ? 50.0 : 92.0;
    inner = math.max(130.0, slots * spacing / (2 * math.pi));
    outer = twoRings ? inner + 84 : inner;
    var slot = 0;
    var k = 0;
    for (final b in branches) {
      for (final n in byBranch[b]!) {
        final a = -math.pi / 2 + 2 * math.pi * slot / math.max(1, slots);
        final r = twoRings && k.isOdd ? outer : inner;
        spots.add((n, Offset(r * math.cos(a), r * math.sin(a))));
        slot++;
        k++;
      }
      if (gaps > 0) slot++;
    }
    size = 2 * (outer + 72);
  }

  /// Node and its offset from the centre.
  final List<(TreeNode, Offset)> spots = [];
  late final bool twoRings;
  late final double inner, outer, size;
}

/// The radial discography (tk-1cab): the artist in the middle, releases
/// around on lines coloured by branch, cover art on each node, owned ones
/// lit and missing ones grey. Pinch to zoom, drag to pan, tap to select.
class RadialDiscography extends StatefulWidget {
  const RadialDiscography({
    super.key,
    required this.artist,
    required this.nodes,
    required this.selected,
    required this.onSelect,
    this.photo,
    this.cover,
    this.tracks,
  });

  final String artist;
  final List<TreeNode> nodes;
  final TreeNode? selected;
  final void Function(TreeNode?) onSelect;
  final File? photo;
  final File? Function(String groupId)? cover;
  final (int, int?) Function(TreeNode)? tracks;

  @override
  State<RadialDiscography> createState() => _RadialDiscographyState();
}

class _RadialDiscographyState extends State<RadialDiscography> {
  final _ctl = TransformationController();
  Size? _fittedFor;
  double? _fittedSize;

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  void _fit(Size view, double size) {
    if (_fittedFor == view && _fittedSize == size) return;
    _fittedFor = view;
    _fittedSize = size;
    final s = math.min(view.width, view.height) / size;
    final dx = (view.width - size * s) / 2, dy = (view.height - size * s) / 2;
    _ctl.value = Matrix4.identity()
      ..translateByDouble(dx, dy, 0, 1)
      ..scaleByDouble(s, s, 1, 1);
  }

  @override
  Widget build(BuildContext context) {
    final layout = RadialLayout(widget.nodes);
    final c = layout.size / 2;
    return LayoutBuilder(builder: (context, box) {
      _fit(box.biggest, layout.size);
      return InteractiveViewer(
        transformationController: _ctl,
        constrained: false,
        minScale: 0.2,
        maxScale: 3,
        boundaryMargin: EdgeInsets.all(layout.size),
        child: SizedBox.square(
          dimension: layout.size,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: () => widget.onSelect(null),
                  child: CustomPaint(painter: _Lines(layout, widget.selected)),
                ),
              ),
              for (final (n, o) in layout.spots) _node(n, Offset(c + o.dx, c + o.dy)),
              Positioned(
                left: c - 46,
                top: c - 46,
                width: 92,
                height: 92,
                child: _centre(),
              ),
            ],
          ),
        ),
      );
    });
  }

  Widget _centre() {
    final photo = widget.photo;
    return GestureDetector(
      onTap: () => widget.onSelect(null),
      child: Container(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: Palette.primary, width: 3),
          boxShadow: [BoxShadow(color: Palette.primary.withValues(alpha: 0.35), blurRadius: 18)],
        ),
        padding: const EdgeInsets.all(3),
        child: ClipOval(
          child: photo != null
              ? Image.file(photo, fit: BoxFit.cover, gaplessPlayback: true)
              : Container(
                  color: HSLColor.fromAHSL(1, hueOf(widget.artist).toDouble(), 0.55, 0.42).toColor(),
                  alignment: Alignment.center,
                  padding: const EdgeInsets.all(8),
                  child: Text(widget.artist,
                      textAlign: TextAlign.center,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                ),
        ),
      ),
    );
  }

  Widget _node(TreeNode n, Offset at) {
    final owned = n.owned;
    final sel = identical(n, widget.selected);
    final d = owned ? 54.0 : 46.0;
    final col = branchColour(n.branch);
    final file = widget.cover?.call(n.group.id);
    final (have, total) = widget.tracks?.call(n) ?? (0, null);
    Widget art = file != null
        ? Image.file(file, fit: BoxFit.cover, width: d, height: d, gaplessPlayback: true,
            errorBuilder: (_, _, _) => _blank(n, col))
        : _blank(n, col);
    if (!owned) {
      art = Opacity(
        opacity: 0.45,
        child: ColorFiltered(colorFilter: const ColorFilter.matrix(_grey), child: art),
      );
    }
    final label = [
      n.group.year?.toString() ?? '?',
      if (total != null) '$have/$total' else if (owned) '$have',
    ].join(' · ');
    return Positioned(
      left: at.dx - 50,
      top: at.dy - d / 2,
      width: 100,
      child: GestureDetector(
        onTap: () => widget.onSelect(sel ? null : n),
        child: Semantics(
          button: true,
          selected: sel,
          label: '${n.group.title}, ${n.group.year ?? 'year unknown'}, ${owned ? 'in your collection' : 'missing'}',
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                width: d,
                height: d,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: sel ? Palette.primary : (owned ? col : Palette.glassBorder),
                    width: sel ? 3 : (owned ? 2.5 : 1.5),
                  ),
                  color: Palette.bgBottom,
                ),
                child: ClipRRect(borderRadius: BorderRadius.circular(9), child: art),
              ),
              const SizedBox(height: 2),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(SfRadius.pill),
                ),
                child: Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.visible,
                  style: SfTheme.style(SfTypeScale.label, color: owned ? Palette.text : Palette.textDim)
                      .copyWith(fontSize: 9),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// A node with no cover: the title's first letters on the branch colour.
  Widget _blank(TreeNode n, Color col) => Container(
        color: col.withValues(alpha: 0.25),
        alignment: Alignment.center,
        padding: const EdgeInsets.all(4),
        child: Text(
          n.group.title,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 8.5, fontWeight: FontWeight.w700, height: 1.1),
        ),
      );
}

const List<double> _grey = [
  0.2126, 0.7152, 0.0722, 0, 0, //
  0.2126, 0.7152, 0.0722, 0, 0, //
  0.2126, 0.7152, 0.0722, 0, 0, //
  0, 0, 0, 1, 0,
];

class _Lines extends CustomPainter {
  _Lines(this.layout, this.selected);
  final RadialLayout layout;
  final TreeNode? selected;

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    // Faint guide rings.
    final guide = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = Palette.glassBorder;
    canvas.drawCircle(c, layout.inner, guide);
    if (layout.twoRings) canvas.drawCircle(c, layout.outer, guide);
    for (final (n, o) in layout.spots) {
      final col = branchColour(n.branch);
      final sel = identical(n, selected);
      canvas.drawLine(
        c,
        c + o,
        Paint()
          ..strokeCap = StrokeCap.round
          ..strokeWidth = sel ? 3.5 : (n.owned ? 2.5 : 1.2)
          ..color = sel ? Palette.primary : col.withValues(alpha: n.owned ? 0.9 : 0.28),
      );
    }
  }

  @override
  bool shouldRepaint(_Lines old) => true;
}
