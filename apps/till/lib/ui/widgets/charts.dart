import 'dart:math';

import 'package:flutter/material.dart';

import '../theme.dart';

/// Figures on a chart's axis, kept short: 950, 12K, 3.5M.
String compact(num v) {
  final a = v.abs();
  String one(double x) => x >= 10 || x == x.roundToDouble() ? x.toStringAsFixed(0) : x.toStringAsFixed(1);
  if (a >= 1e6) return '${v < 0 ? '−' : ''}${one(a / 1e6)}M';
  if (a >= 1e3) return '${v < 0 ? '−' : ''}${one(a / 1e3)}K';
  return v.round().toString();
}

/// One line on a [LineChart].
class ChartSeries {
  const ChartSeries(this.name, this.colour, this.values, {this.dashed = false, this.fill = false});
  final String name;
  final Color colour;
  final List<int> values;
  final bool dashed;

  /// Shade the ground under the line, for a chart with a single line.
  final bool fill;
}

/// The coloured key above a chart.
class ChartKey extends StatelessWidget {
  const ChartKey(this.items, {super.key});
  final List<(String, Color, bool)> items;
  @override
  // One line always, so a chart in a box of fixed height keeps its room; on a narrow screen the line scrolls.
  Widget build(BuildContext context) => Center(child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(mainAxisSize: MainAxisSize.min, children: [
        for (final (i, (name, colour, dashed)) in items.indexed) ...[
          if (i > 0) const SizedBox(width: 16),
          Row(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 26,
              height: 10,
              decoration: BoxDecoration(
                color: colour.withValues(alpha: 0.22),
                border: Border.all(color: colour, width: dashed ? 1 : 2),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            const SizedBox(width: 6),
            Text(name, style: TextStyle(fontSize: 13, color: Palette.quiet)),
          ]),
        ],
      ])));
}

/// Lines over a row of labels (days, months), with a grid and a short scale. Resting the mouse on the chart marks the
/// nearest day or month and shows its exact figures in a small card.
class LineChart extends StatefulWidget {
  const LineChart({super.key, required this.series, required this.labels, this.height = 220});
  final List<ChartSeries> series;
  final List<String> labels;
  final double height;

  @override
  State<LineChart> createState() => _LineChartState();
}

class _LineChartState extends State<LineChart> {
  int? _at;

  /// The point nearest the mouse, from where the painter puts the points.
  int? _nearest(double dx, double width) {
    final n = widget.labels.length;
    if (n == 0) return null;
    final (left, w) = _across(widget.series, width);
    if (n == 1) return 0;
    return ((dx - left) / w * (n - 1)).round().clamp(0, n - 1);
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ChartKey([for (final s in widget.series) (s.name, s.colour, s.dashed)]),
        const SizedBox(height: 10),
        SizedBox(
          height: widget.height,
          child: LayoutBuilder(builder: (context, box) {
            final at = _at;
            final (left, w) = _across(widget.series, box.maxWidth);
            final n = widget.labels.length;
            final x = at == null ? 0.0 : (n <= 1 ? left + w / 2 : left + w * at / (n - 1));
            return MouseRegion(
              onHover: (e) {
                final i = _nearest(e.localPosition.dx, box.maxWidth);
                if (i != _at) setState(() => _at = i);
              },
              onExit: (_) => setState(() => _at = null),
              child: Stack(clipBehavior: Clip.none, children: [
                Positioned.fill(
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(begin: 0, end: 1),
                    duration: Motion.of(context, Motion.slow),
                    curve: Motion.curve,
                    builder: (_, grow, _) => CustomPaint(
                      painter: _LinePainter(widget.series, widget.labels, grow, Palette.line, Palette.quiet, Palette.page, mark: at),
                    ),
                  ),
                ),
                if (at != null)
                  Positioned(
                    top: 0,
                    // The card sits beside the mark, on whichever side has room.
                    left: x < box.maxWidth / 2 ? x + 12 : null,
                    right: x < box.maxWidth / 2 ? null : box.maxWidth - x + 12,
                    child: IgnorePointer(child: _HoverCard(label: widget.labels[at], series: widget.series, at: at)),
                  ),
              ]),
            );
          }),
        ),
      ]);
}

class _HoverCard extends StatelessWidget {
  const _HoverCard({required this.label, required this.series, required this.at});
  final String label;
  final List<ChartSeries> series;
  final int at;

  static String _full(int v) => v.abs().toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        decoration: BoxDecoration(
          color: Palette.card,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Palette.line),
          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.10), blurRadius: 10, offset: const Offset(0, 3))],
        ),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          for (final s in series)
            if (at < s.values.length)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Container(width: 8, height: 8, decoration: BoxDecoration(color: s.colour, shape: BoxShape.circle)),
                  const SizedBox(width: 6),
                  Text('${s.name}  ', style: TextStyle(fontSize: 13, color: Palette.quiet)),
                  Text('${s.values[at] < 0 ? '−' : ''}${_full(s.values[at])}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                ]),
              ),
        ]),
      );
}

/// Where the plotting area starts and how wide it is, for a chart [width] wide: the painter and the hover agree.
(double, double) _across(List<ChartSeries> series, double width) {
  final top = series.expand((s) => s.values).fold(0, max);
  final (most, steps) = _scale(top);
  final left = [for (var i = 0; i <= steps; i++) _text(compact(most / steps * i), Palette.quiet).width].fold(0.0, max) + 10;
  return (left, width - left - 8);
}

/// A scale from nothing to a round figure at or above [top], in [steps] even steps.
(double, int) _scale(int top, {int steps = 4}) {
  // Nothing to show yet: a plain 0 to 4 scale, so the axis does not repeat a rounded 0 and 1.
  if (top <= 0) return (steps.toDouble(), steps);
  final raw = top / steps;
  final mag = pow(10, (log(raw) / ln10).floor()).toDouble();
  final step = [1, 2, 2.5, 5, 10].map((m) => m * mag).firstWhere((s) => s >= raw);
  return (step * steps, steps);
}

TextPainter _text(String s, Color colour, {double size = 11.5}) =>
    TextPainter(text: TextSpan(text: s, style: TextStyle(fontSize: size, fontFamily: 'Inter', color: colour)), textDirection: TextDirection.ltr)
      ..layout();

class _LinePainter extends CustomPainter {
  _LinePainter(this.series, this.labels, this.grow, this.grid, this.quiet, this.page, {this.mark});
  final List<ChartSeries> series;
  final List<String> labels;
  final double grow;
  final Color grid, quiet, page;

  /// The point the mouse rests on: a guide line and larger dots.
  final int? mark;

  @override
  void paint(Canvas canvas, Size size) {
    final top = series.expand((s) => s.values).fold(0, max);
    final (most, steps) = _scale(top);
    final axis = [for (var i = 0; i <= steps; i++) _text(compact(most / steps * i), quiet)];
    final left = axis.map((t) => t.width).fold(0.0, max) + 10;
    const bottom = 24.0, above = 6.0;
    final w = size.width - left - 8, h = size.height - bottom - above;
    final line = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (var i = 0; i <= steps; i++) {
      final y = above + h - h * i / steps;
      canvas.drawLine(Offset(left, y), Offset(left + w, y), line);
      axis[i].paint(canvas, Offset(left - 8 - axis[i].width, y - axis[i].height / 2));
    }
    final n = labels.length;
    double x(int i) => n <= 1 ? left + w / 2 : left + w * i / (n - 1);
    // Labels: as many as fit without touching.
    final widest = labels.map((l) => _text(l, quiet).width).fold(0.0, max) + 10;
    final every = max(1, (widest / (n <= 1 ? w : w / (n - 1))).ceil());
    for (var i = 0; i < n; i++) {
      canvas.drawLine(Offset(x(i), above), Offset(x(i), above + h), line..color = grid.withValues(alpha: 0.5));
      if ((n - 1 - i) % every != 0) continue; // count back from the newest, so it always has its label
      final t = _text(labels[i], quiet);
      t.paint(canvas, Offset((x(i) - t.width / 2).clamp(left - 8, size.width - t.width), above + h + 6));
    }
    if (mark != null && mark! < n) {
      canvas.drawLine(Offset(x(mark!), above), Offset(x(mark!), above + h), Paint()
        ..color = quiet
        ..strokeWidth = 1.2);
    }
    for (final s in series) {
      if (s.values.isEmpty) continue;
      final pts = [for (var i = 0; i < s.values.length; i++) Offset(x(i), above + h - h * max(0, s.values[i]) / most * grow)];
      final path = Path()..moveTo(pts.first.dx, pts.first.dy);
      for (final p in pts.skip(1)) {
        path.lineTo(p.dx, p.dy);
      }
      if (s.fill) {
        final ground = Path.from(path)
          ..lineTo(pts.last.dx, above + h)
          ..lineTo(pts.first.dx, above + h)
          ..close();
        canvas.drawPath(ground, Paint()..color = s.colour.withValues(alpha: 0.16));
      }
      final pen = Paint()
        ..color = s.colour
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round;
      if (s.dashed) {
        for (final metric in path.computeMetrics()) {
          for (var d = 0.0; d < metric.length; d += 10) {
            canvas.drawPath(metric.extractPath(d, min(d + 5, metric.length)), pen);
          }
        }
      } else {
        canvas.drawPath(path, pen);
      }
      if (mark != null && mark! < pts.length) {
        canvas.drawCircle(pts[mark!], 5.5, Paint()..color = page);
        canvas.drawCircle(pts[mark!], 5.5, Paint()
          ..color = s.colour
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.6);
      }
      if (pts.length <= 16) {
        for (final p in pts) {
          canvas.drawCircle(p, 4, Paint()..color = page);
          canvas.drawCircle(p, 4, pen..strokeWidth = 2);
          pen.strokeWidth = 2.6;
        }
      }
    }
  }

  @override
  bool shouldRepaint(_LinePainter old) => true;
}

/// Bars lying down, one per row, with the name on the left: for "best sellers" and the like.
class SideBars extends StatelessWidget {
  const SideBars({super.key, required this.rows, required this.colour, this.lead, this.labelWidth = 170, this.value});
  final List<(String, int)> rows;
  final Color colour;

  /// The first row's colour, when it should stand out.
  final Color? lead;
  final double labelWidth;
  final String Function(int)? value;

  @override
  Widget build(BuildContext context) {
    final top = rows.fold(0, (a, r) => max(a, r.$2));
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Motion.of(context, Motion.slow),
      curve: Motion.curve,
      builder: (_, grow, _) => Column(children: [
        for (var i = 0; i < rows.length; i++)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2.5),
            child: Row(children: [
              SizedBox(
                width: labelWidth,
                child: Text(rows[i].$1, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.right, style: const TextStyle(fontSize: 14)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: LayoutBuilder(
                  builder: (_, box) {
                    final label = (value ?? compact)(rows[i].$2);
                    final room = box.maxWidth - 70;
                    return Row(children: [
                      Container(
                        width: top <= 0 ? 0 : max(2.0, room * rows[i].$2 / top * grow),
                        height: 17,
                        decoration: BoxDecoration(
                          color: i == 0 && lead != null ? lead : colour,
                          borderRadius: const BorderRadius.horizontal(right: Radius.circular(4)),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(child: Text(label, maxLines: 1, style: TextStyle(fontSize: 13, color: Palette.quiet))),
                    ]);
                  },
                ),
              ),
            ]),
          ),
      ]),
    );
  }
}
