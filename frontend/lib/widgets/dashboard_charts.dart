import 'dart:math' as math;
import 'package:flutter/material.dart';

class ChartSeriesBarGroup {
  final String label;
  final List<double> values;

  const ChartSeriesBarGroup({
    required this.label,
    required this.values,
  });
}

class ChartSeriesMeta {
  final String name;
  final Color color;

  const ChartSeriesMeta(this.name, this.color);
}

class DonutSegmentItem {
  final String label;
  final double value;
  final Color color;

  const DonutSegmentItem({
    required this.label,
    required this.value,
    required this.color,
  });
}

class HorizontalBarItem {
  final String label;
  final String? badge;
  final double value;
  final String formattedValue;
  final Color color;

  const HorizontalBarItem({
    required this.label,
    this.badge,
    required this.value,
    required this.formattedValue,
    required this.color,
  });
}

class DashboardChartCard extends StatelessWidget {
  final String title;
  final String? subtitle;
  final List<ChartSeriesMeta>? legend;
  final Widget child;
  final VoidCallback? onTap;

  const DashboardChartCard({
    super.key,
    required this.title,
    this.subtitle,
    this.legend,
    required this.child,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 1.5,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: Theme.of(context).dividerColor.withValues(alpha: 0.6)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        if (subtitle != null && subtitle!.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            subtitle!,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: Colors.grey.shade600,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (onTap != null)
                    Icon(Icons.open_in_new, size: 16, color: Colors.grey.shade600),
                ],
              ),
              if (legend != null && legend!.isNotEmpty) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 14,
                  runSpacing: 6,
                  children: legend!
                      .map(
                        (s) => Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 10,
                              height: 10,
                              decoration: BoxDecoration(
                                color: s.color,
                                borderRadius: BorderRadius.circular(3),
                              ),
                            ),
                            const SizedBox(width: 5),
                            Text(
                              s.name,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: Colors.grey.shade700,
                              ),
                            ),
                          ],
                        ),
                      )
                      .toList(),
                ),
              ],
              const SizedBox(height: 14),
              child,
            ],
          ),
        ),
      ),
    );
  }
}

String _compactAxisValue(double v) {
  final av = v.abs();
  if (av >= 10000000) return '${(v / 10000000).toStringAsFixed(1)}Cr';
  if (av >= 100000) return '${(v / 100000).toStringAsFixed(1)}L';
  if (av >= 1000) return '${(v / 1000).toStringAsFixed(1)}K';
  if (v == v.roundToDouble()) return v.toInt().toString();
  return v.toStringAsFixed(1);
}

/// Interactive responsive grouped bar chart using Flutter CustomPainter.
class DashboardGroupedBarChart extends StatefulWidget {
  final List<ChartSeriesBarGroup> groups;
  final List<ChartSeriesMeta> series;
  final String Function(double value) valueFormatter;
  final double height;
  final String emptyMessage;

  const DashboardGroupedBarChart({
    super.key,
    required this.groups,
    required this.series,
    required this.valueFormatter,
    this.height = 200,
    this.emptyMessage = 'No records in selected period.',
  });

  @override
  State<DashboardGroupedBarChart> createState() =>
      _DashboardGroupedBarChartState();
}

class _DashboardGroupedBarChartState extends State<DashboardGroupedBarChart> {
  int? _selectedIndex;

  @override
  Widget build(BuildContext context) {
    final hasNonZero = widget.groups.any((g) => g.values.any((v) => v > 0));
    if (widget.groups.isEmpty || !hasNonZero) {
      return SizedBox(
        height: 120,
        child: Center(
          child: Text(
            widget.emptyMessage,
            style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600),
          ),
        ),
      );
    }

    final selIdx = (_selectedIndex != null && _selectedIndex! < widget.groups.length)
        ? _selectedIndex!
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (selIdx != null)
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.7),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.35)),
            ),
            child: Wrap(
              spacing: 12,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  widget.groups[selIdx].label,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                ),
                for (int i = 0; i < widget.series.length; i++)
                  if (i < widget.groups[selIdx].values.length)
                    Text(
                      '${widget.series[i].name}: ${widget.valueFormatter(widget.groups[selIdx].values[i])}',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: widget.series[i].color,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
              ],
            ),
          ),
        SizedBox(
          height: widget.height,
          child: LayoutBuilder(
            builder: (context, constraints) {
              return GestureDetector(
                onTapDown: (details) {
                  if (widget.groups.isEmpty) return;
                  const leftAxisW = 46.0;
                  final usableW = math.max(1.0, constraints.maxWidth - leftAxisW - 6.0);
                  final step = usableW / widget.groups.length;
                  final idx = ((details.localPosition.dx - leftAxisW) / step)
                      .floor()
                      .clamp(0, widget.groups.length - 1);
                  setState(() => _selectedIndex = (_selectedIndex == idx) ? null : idx);
                },
                child: CustomPaint(
                  size: Size(constraints.maxWidth, widget.height),
                  painter: _GroupedBarPainter(
                    groups: widget.groups,
                    series: widget.series,
                    selectedIndex: selIdx,
                    gridColor: Theme.of(context).dividerColor,
                    labelColor: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _GroupedBarPainter extends CustomPainter {
  final List<ChartSeriesBarGroup> groups;
  final List<ChartSeriesMeta> series;
  final int? selectedIndex;
  final Color gridColor;
  final Color labelColor;

  _GroupedBarPainter({
    required this.groups,
    required this.series,
    required this.selectedIndex,
    required this.gridColor,
    required this.labelColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final bottomLabelH = 26.0;
    final topPad = 14.0;
    final leftAxisW = 46.0;
    final chartH = math.max(20.0, size.height - bottomLabelH - topPad);
    final chartW = math.max(24.0, size.width - leftAxisW - 6.0);

    double maxVal = 0.0;
    for (final g in groups) {
      for (final v in g.values) {
        if (v > maxVal) maxVal = v;
      }
    }
    if (maxVal <= 0) maxVal = 1.0;

    final gridPaint = Paint()
      ..color = gridColor.withValues(alpha: 0.45)
      ..strokeWidth = 1.0;

    for (int i = 0; i <= 4; i++) {
      final ratio = 1.0 - (i / 4.0);
      final y = topPad + chartH * (i / 4.0);
      canvas.drawLine(Offset(leftAxisW, y), Offset(size.width - 4, y), gridPaint);
      final axisTp = TextPainter(
        text: TextSpan(
          text: _compactAxisValue(maxVal * ratio),
          style: TextStyle(color: labelColor, fontSize: 9.5, fontWeight: FontWeight.w500),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout(maxWidth: leftAxisW - 4);
      axisTp.paint(canvas, Offset(leftAxisW - axisTp.width - 6, y - axisTp.height / 2));
    }

    final groupCount = groups.length;
    final groupW = chartW / math.max(1, groupCount);
    final seriesCount = math.max(1, series.length);

    for (int gi = 0; gi < groupCount; gi++) {
      final g = groups[gi];
      final gx = leftAxisW + gi * groupW;
      if (selectedIndex == gi) {
        final hlPaint = Paint()..color = Colors.teal.withValues(alpha: 0.07);
        canvas.drawRect(Rect.fromLTWH(gx, topPad, groupW, chartH), hlPaint);
      }

      final usableW = math.min(groupW * 0.74, seriesCount * 22.0 + 12.0);
      final barW = math.max(6.0, (usableW - (seriesCount - 1) * 4.0) / seriesCount);
      final startX = gx + (groupW - (barW * seriesCount + (seriesCount - 1) * 4.0)) / 2;

      for (int si = 0; si < seriesCount; si++) {
        final val = si < g.values.length ? math.max(0.0, g.values[si]) : 0.0;
        final barH = (val / maxVal) * chartH;
        final bx = startX + si * (barW + 4.0);
        final by = topPad + chartH - barH;
        final barPaint = Paint()..color = series[si].color;
        final rrect = RRect.fromRectAndCorners(
          Rect.fromLTWH(bx, by, barW, math.max(barH, val > 0 ? 3.0 : 0.0)),
          topLeft: const Radius.circular(4),
          topRight: const Radius.circular(4),
        );
        canvas.drawRRect(rrect, barPaint);
      }

      final tp = TextPainter(
        text: TextSpan(
          text: g.label.length > 10 ? '${g.label.substring(0, 9)}…' : g.label,
          style: TextStyle(
            color: selectedIndex == gi ? Colors.teal.shade800 : labelColor,
            fontSize: 10.5,
            fontWeight: selectedIndex == gi ? FontWeight.bold : FontWeight.w500,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout(maxWidth: groupW - 4);
      tp.paint(canvas, Offset(gx + (groupW - tp.width) / 2, topPad + chartH + 6));
    }
  }

  @override
  bool shouldRepaint(covariant _GroupedBarPainter oldDelegate) => true;
}

/// Interactive multi-series trend line chart using Flutter CustomPainter.
class DashboardTrendLineChart extends StatefulWidget {
  final List<String> labels;
  final List<List<double>> seriesValues;
  final List<ChartSeriesMeta> series;
  final String Function(double value) valueFormatter;
  final double height;
  final String emptyMessage;

  const DashboardTrendLineChart({
    super.key,
    required this.labels,
    required this.seriesValues,
    required this.series,
    required this.valueFormatter,
    this.height = 190,
    this.emptyMessage = 'No monthly trend data yet.',
  });

  @override
  State<DashboardTrendLineChart> createState() =>
      _DashboardTrendLineChartState();
}

class _DashboardTrendLineChartState extends State<DashboardTrendLineChart> {
  int? _selectedPoint;

  @override
  Widget build(BuildContext context) {
    final hasData = widget.labels.isNotEmpty &&
        widget.seriesValues.any((list) => list.any((v) => v > 0));
    if (!hasData) {
      return SizedBox(
        height: 120,
        child: Center(
          child: Text(
            widget.emptyMessage,
            style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600),
          ),
        ),
      );
    }

    final sel = (_selectedPoint != null && _selectedPoint! < widget.labels.length)
        ? _selectedPoint!
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (sel != null)
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.7),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.35)),
            ),
            child: Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                Text(
                  widget.labels[sel],
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                ),
                for (int si = 0; si < widget.series.length; si++)
                  if (si < widget.seriesValues.length && sel < widget.seriesValues[si].length)
                    Text(
                      '${widget.series[si].name}: ${widget.valueFormatter(widget.seriesValues[si][sel])}',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: widget.series[si].color,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
              ],
            ),
          ),
        SizedBox(
          height: widget.height,
          child: LayoutBuilder(
            builder: (context, constraints) {
              return GestureDetector(
                onTapDown: (details) {
                  final n = widget.labels.length;
                  if (n <= 1) {
                    setState(() => _selectedPoint = 0);
                    return;
                  }
                  const leftAxisW = 46.0;
                  const rightPad = 14.0;
                  final usableW = math.max(1.0, constraints.maxWidth - leftAxisW - rightPad);
                  final step = usableW / (n - 1);
                  final idx = ((details.localPosition.dx - leftAxisW) / step)
                      .round()
                      .clamp(0, n - 1);
                  setState(() => _selectedPoint = (_selectedPoint == idx) ? null : idx);
                },
                child: CustomPaint(
                  size: Size(constraints.maxWidth, widget.height),
                  painter: _LineTrendPainter(
                    labels: widget.labels,
                    seriesValues: widget.seriesValues,
                    series: widget.series,
                    selectedPoint: sel,
                    gridColor: Theme.of(context).dividerColor,
                    labelColor: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _LineTrendPainter extends CustomPainter {
  final List<String> labels;
  final List<List<double>> seriesValues;
  final List<ChartSeriesMeta> series;
  final int? selectedPoint;
  final Color gridColor;
  final Color labelColor;

  _LineTrendPainter({
    required this.labels,
    required this.seriesValues,
    required this.series,
    required this.selectedPoint,
    required this.gridColor,
    required this.labelColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final topPad = 14.0;
    final bottomH = 26.0;
    final leftAxisW = 46.0;
    final rightPad = 14.0;
    final chartH = math.max(20.0, size.height - topPad - bottomH);
    final chartW = math.max(24.0, size.width - leftAxisW - rightPad);

    double maxVal = 0.0;
    for (final list in seriesValues) {
      for (final v in list) {
        if (v > maxVal) maxVal = v;
      }
    }
    if (maxVal <= 0) maxVal = 1.0;

    final gridPaint = Paint()
      ..color = gridColor.withValues(alpha: 0.45)
      ..strokeWidth = 1.0;
    for (int i = 0; i <= 4; i++) {
      final ratio = 1.0 - (i / 4.0);
      final y = topPad + chartH * (i / 4.0);
      canvas.drawLine(Offset(leftAxisW, y), Offset(size.width - rightPad, y), gridPaint);
      final axisTp = TextPainter(
        text: TextSpan(
          text: _compactAxisValue(maxVal * ratio),
          style: TextStyle(color: labelColor, fontSize: 9.5, fontWeight: FontWeight.w500),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout(maxWidth: leftAxisW - 4);
      axisTp.paint(canvas, Offset(leftAxisW - axisTp.width - 6, y - axisTp.height / 2));
    }

    final n = labels.length;
    final step = n > 1 ? chartW / (n - 1) : 0.0;

    for (int si = 0; si < seriesValues.length && si < series.length; si++) {
      final vals = seriesValues[si];
      final color = series[si].color;
      final path = Path();
      final points = <Offset>[];
      for (int i = 0; i < n && i < vals.length; i++) {
        final x = n > 1 ? leftAxisW + i * step : leftAxisW + chartW / 2;
        final y = topPad + chartH - (math.max(0.0, vals[i]) / maxVal) * chartH;
        final pt = Offset(x, y);
        points.add(pt);
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      final stroke = Paint()
        ..color = color
        ..strokeWidth = 2.6
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      canvas.drawPath(path, stroke);

      final dotPaint = Paint()..color = color;
      for (int i = 0; i < points.length; i++) {
        final r = selectedPoint == i ? 5.2 : 3.4;
        canvas.drawCircle(points[i], r, dotPaint);
      }
    }

    for (int i = 0; i < n; i++) {
      final x = n > 1 ? leftAxisW + i * step : leftAxisW + chartW / 2;
      final tp = TextPainter(
        text: TextSpan(
          text: labels[i],
          style: TextStyle(
            color: selectedPoint == i ? Colors.indigo.shade800 : labelColor,
            fontSize: 10.5,
            fontWeight: selectedPoint == i ? FontWeight.bold : FontWeight.w500,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset((x - tp.width / 2).clamp(leftAxisW, size.width - tp.width), topPad + chartH + 6));
    }
  }

  @override
  bool shouldRepaint(covariant _LineTrendPainter oldDelegate) => true;
}

/// Donut breakdown visualization with clean legend.
class DashboardDonutChart extends StatelessWidget {
  final List<DonutSegmentItem> segments;
  final String centerLabel;
  final String centerValue;
  final String emptyMessage;

  const DashboardDonutChart({
    super.key,
    required this.segments,
    required this.centerLabel,
    required this.centerValue,
    this.emptyMessage = 'No data recorded in period.',
  });

  @override
  Widget build(BuildContext context) {
    final total = segments.fold<double>(0.0, (a, b) => a + math.max(0.0, b.value));
    if (total <= 0) {
      return SizedBox(
        height: 110,
        child: Center(
          child: Text(
            emptyMessage,
            style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600),
          ),
        ),
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: 126,
          height: 126,
          child: Stack(
            alignment: Alignment.center,
            children: [
              CustomPaint(
                size: const Size(126, 126),
                painter: _DonutPainter(segments: segments, total: total),
              ),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    centerValue,
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                  ),
                  Text(
                    centerLabel,
                    style: TextStyle(fontSize: 10, color: Colors.grey.shade600),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: segments.map((seg) {
              final pct = ((seg.value / total) * 100).toStringAsFixed(0);
              return Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: Row(
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: seg.color,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        seg.label,
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Text(
                      '${seg.value == seg.value.roundToDouble() ? seg.value.toInt() : seg.value.toStringAsFixed(1)} ($pct%)',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
              );
            }).toList(),
          ),
        ),
      ],
    );
  }
}

class _DonutPainter extends CustomPainter {
  final List<DonutSegmentItem> segments;
  final double total;

  _DonutPainter({required this.segments, required this.total});

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final strokeW = 18.0;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeW
      ..strokeCap = StrokeCap.butt;

    double startAngle = -math.pi / 2;
    for (final seg in segments) {
      if (seg.value <= 0) continue;
      final sweep = (seg.value / total) * 2 * math.pi;
      paint.color = seg.color;
      canvas.drawArc(
        rect.deflate(strokeW / 2 + 2),
        startAngle,
        math.max(0.03, sweep - 0.02),
        false,
        paint,
      );
      startAngle += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _DonutPainter oldDelegate) => true;
}

/// Proportional horizontal bars for inventory / rankings.
class DashboardHorizontalBarList extends StatelessWidget {
  final List<HorizontalBarItem> items;
  final String emptyMessage;

  const DashboardHorizontalBarList({
    super.key,
    required this.items,
    this.emptyMessage = 'No items found.',
  });

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) {
      return SizedBox(
        height: 100,
        child: Center(
          child: Text(
            emptyMessage,
            style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600),
          ),
        ),
      );
    }
    final maxVal = items.fold<double>(
      1.0,
      (m, e) => math.max(m, e.value),
    );

    return Column(
      children: items.map((item) {
        final ratio = (item.value / maxVal).clamp(0.0, 1.0);
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      item.label,
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (item.badge != null) ...[
                    const SizedBox(width: 6),
                    Text(
                      item.badge!,
                      style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                    ),
                  ],
                  const SizedBox(width: 8),
                  Text(
                    item.formattedValue,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.bold,
                      color: item.color,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              ClipRRect(
                borderRadius: BorderRadius.circular(5),
                child: LinearProgressIndicator(
                  value: ratio,
                  minHeight: 7,
                  backgroundColor: item.color.withValues(alpha: 0.14),
                  valueColor: AlwaysStoppedAnimation<Color>(item.color),
                ),
              ),
            ],
          ),
        );
      }).toList(),
    );
  }
}
