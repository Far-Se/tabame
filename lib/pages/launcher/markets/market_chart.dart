import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show PointerExitEvent, PointerHoverEvent;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;

import 'market_models.dart';

/// Rise and fall colors tuned for legibility on both light and dark surfaces.
({Color up, Color down}) marketTrendColors(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
        ? (up: const Color(0xFF3DD68C), down: const Color(0xFFFF6369))
        : (up: const Color(0xFF16834A), down: const Color(0xFFD03238));

String formatMarketTime(DateTime time, MarketPeriod period, {bool precise = false}) {
  final DateTime local = time.toLocal();
  if (precise) {
    return period.isIntraday || period == MarketPeriod.month
        ? DateFormat('EEE, MMM d · HH:mm').format(local)
        : DateFormat('MMM d, y').format(local);
  }
  return switch (period) {
    MarketPeriod.day => DateFormat('HH:mm').format(local),
    MarketPeriod.week => DateFormat('EEE d').format(local),
    MarketPeriod.month || MarketPeriod.quarter || MarketPeriod.half || MarketPeriod.ytd =>
      DateFormat('MMM d').format(local),
    MarketPeriod.year => DateFormat('MMM yy').format(local),
    MarketPeriod.fiveYears || MarketPeriod.max => DateFormat('y').format(local),
  };
}

/// The detailed price chart: area line, baseline, high/low marks, volume, and
/// a hover crosshair that reports the point under the pointer.
class MarketChart extends StatefulWidget {
  const MarketChart({
    super.key,
    required this.series,
    required this.period,
    required this.textStyle,
    this.onHover,
  });

  final MarketSeries series;
  final MarketPeriod period;
  final TextStyle textStyle;
  final ValueChanged<MarketPoint?>? onHover;

  @override
  State<MarketChart> createState() => _MarketChartState();
}

class _MarketChartState extends State<MarketChart> {
  int? _hovered;

  @override
  void didUpdateWidget(covariant MarketChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.series, widget.series)) _hovered = null;
  }

  void _hover(Offset position, Size size) {
    final List<MarketPoint> points = widget.series.points;
    if (points.length < 2) return;
    final double plotWidth = size.width - _MarketChartPainter.gutter;
    final double t = (position.dx / plotWidth).clamp(0.0, 1.0);
    final int index = (t * (points.length - 1)).round();
    if (index == _hovered) return;
    setState(() => _hovered = index);
    widget.onHover?.call(points[index]);
  }

  void _exit() {
    if (_hovered == null) return;
    setState(() => _hovered = null);
    widget.onHover?.call(null);
  }

  @override
  Widget build(BuildContext context) {
    final ({Color up, Color down}) trend = marketTrendColors(context);
    final Color ink = Theme.of(context).colorScheme.onSurface;
    final MarketSeries series = widget.series;
    final Color color = series.change >= 0 ? trend.up : trend.down;
    return LayoutBuilder(builder: (BuildContext context, BoxConstraints constraints) {
      final Size size = Size(constraints.maxWidth, constraints.maxHeight);
      return MouseRegion(
        cursor: SystemMouseCursors.precise,
        onHover: (PointerHoverEvent event) => _hover(event.localPosition, size),
        onExit: (PointerExitEvent event) => _exit(),
        child: CustomPaint(
          size: size,
          painter: _MarketChartPainter(
            series: series,
            period: widget.period,
            color: color,
            ink: ink,
            surface: Theme.of(context).colorScheme.surface,
            hovered: _hovered,
            textStyle: widget.textStyle,
          ),
        ),
      );
    });
  }
}

class _MarketChartPainter extends CustomPainter {
  _MarketChartPainter({
    required this.series,
    required this.period,
    required this.color,
    required this.ink,
    required this.surface,
    required this.hovered,
    required this.textStyle,
  });

  static const double gutter = 64;
  static const double axisHeight = 18;

  final MarketSeries series;
  final MarketPeriod period;
  final Color color;
  final Color ink;
  final Color surface;
  final int? hovered;
  final TextStyle textStyle;

  TextPainter _label(String text, {Color? color, double size = 10, FontWeight weight = FontWeight.w600}) =>
      TextPainter(
        text: TextSpan(
            text: text,
            style: textStyle.copyWith(
              fontSize: size,
              color: color ?? ink.withValues(alpha: 0.55),
              fontWeight: weight,
              height: 1,
              fontFeatures: const <ui.FontFeature>[ui.FontFeature.tabularFigures()],
            )),
        textDirection: TextDirection.ltr,
      )..layout();

  /// Picks a 1/2/2.5/5 × 10ⁿ step so axis labels land on round numbers.
  static double _niceStep(double range, int ticks) {
    if (range <= 0) return 1;
    final double raw = range / ticks;
    final double magnitude = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
    final double residual = raw / magnitude;
    final double nice = residual <= 1
        ? 1
        : residual <= 2
            ? 2
            : residual <= 2.5
                ? 2.5
                : residual <= 5
                    ? 5
                    : 10;
    return nice * magnitude;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final List<MarketPoint> points = series.points;
    if (points.length < 2 || size.width <= gutter + 20 || size.height <= axisHeight + 30) return;

    final double plotWidth = size.width - gutter;
    final bool showVolume = series.hasVolume && size.height > 170;
    final double volumeHeight = showVolume ? (size.height - axisHeight) * 0.16 : 0;
    final double priceBottom = size.height - axisHeight - volumeHeight - (showVolume ? 6 : 0);
    const double priceTop = 10;

    double low = series.low;
    double high = series.high;
    final double baseline = series.baseline;
    low = math.min(low, baseline);
    high = math.max(high, baseline);
    if (high == low) {
      final double pad = high == 0 ? 1 : high.abs() * 0.01;
      high += pad;
      low -= pad;
    }
    final double padding = (high - low) * 0.08;
    final double minY = low - padding;
    final double maxY = high + padding;

    double xFor(int index) => index / (points.length - 1) * plotWidth;
    double yFor(double price) => priceBottom - (price - minY) / (maxY - minY) * (priceBottom - priceTop);

    // Grid and price axis.
    final Paint gridPaint = Paint()
      ..color = ink.withValues(alpha: 0.06)
      ..strokeWidth = 1;
    final double step = _niceStep(maxY - minY, 4);
    for (double value = (minY / step).ceil() * step; value <= maxY; value += step) {
      final double y = yFor(value);
      canvas.drawLine(Offset(0, y), Offset(plotWidth, y), gridPaint);
      final TextPainter label = _label(formatMarketAxis(value, step));
      label.paint(canvas, Offset(plotWidth + 8, y - label.height / 2));
    }

    // Time axis.
    final int labelCount = math.max(2, math.min(6, (plotWidth / 110).floor()));
    double lastRight = -double.infinity;
    for (int i = 0; i < labelCount; i++) {
      final int index = ((points.length - 1) * i / (labelCount - 1)).round();
      final TextPainter label = _label(formatMarketTime(points[index].time, period));
      final double x = (xFor(index) - label.width / 2).clamp(0.0, plotWidth - label.width);
      if (x < lastRight + 8) continue;
      label.paint(canvas, Offset(x, size.height - axisHeight + 5));
      lastRight = x + label.width;
    }

    // Volume strip.
    if (showVolume) {
      final double maxVolume =
          points.map((MarketPoint point) => point.volume ?? 0).fold<double>(0, (double a, double b) => math.max(a, b));
      if (maxVolume > 0) {
        final double volumeBottom = size.height - axisHeight;
        final double barWidth = math.max(1, plotWidth / points.length - 1);
        final Paint upPaint = Paint()..color = color.withValues(alpha: 0.22);
        final Paint downPaint = Paint()..color = ink.withValues(alpha: 0.13);
        for (int i = 0; i < points.length; i++) {
          final double volume = points[i].volume ?? 0;
          if (volume <= 0) continue;
          final double h = volume / maxVolume * volumeHeight;
          final bool rising = i == 0 || points[i].price >= points[i - 1].price;
          canvas.drawRect(Rect.fromLTWH(xFor(i) - barWidth / 2, volumeBottom - h, barWidth, h),
              rising ? upPaint : downPaint);
        }
      }
    }

    // Baseline: previous close for intraday stocks, otherwise the period's opening price.
    final double baseY = yFor(baseline);
    final Paint dashPaint = Paint()
      ..color = ink.withValues(alpha: 0.28)
      ..strokeWidth = 1;
    for (double x = 0; x < plotWidth; x += 7) {
      canvas.drawLine(Offset(x, baseY), Offset(math.min(x + 3, plotWidth), baseY), dashPaint);
    }

    // Area and line.
    final Path line = Path()..moveTo(0, yFor(points.first.price));
    for (int i = 1; i < points.length; i++) {
      line.lineTo(xFor(i), yFor(points[i].price));
    }
    final Path area = Path.from(line)
      ..lineTo(plotWidth, priceBottom)
      ..lineTo(0, priceBottom)
      ..close();
    canvas.drawPath(
        area,
        Paint()
          ..shader = ui.Gradient.linear(const Offset(0, priceTop), Offset(0, priceBottom),
              <Color>[color.withValues(alpha: 0.16), color.withValues(alpha: 0.0)]));
    canvas.drawPath(
        line,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..strokeJoin = StrokeJoin.round);

    // Period high and low.
    int highIndex = 0;
    int lowIndex = 0;
    for (int i = 1; i < points.length; i++) {
      if (points[i].price > points[highIndex].price) highIndex = i;
      if (points[i].price < points[lowIndex].price) lowIndex = i;
    }
    void mark(int index, bool above) {
      final Offset at = Offset(xFor(index), yFor(points[index].price));
      canvas.drawCircle(at, 2.5, Paint()..color = ink.withValues(alpha: 0.7));
      final TextPainter label = _label('${above ? 'H' : 'L'} ${formatMarketPrice(points[index].price)}',
          color: ink.withValues(alpha: 0.7));
      final double x = (at.dx - label.width / 2).clamp(0.0, plotWidth - label.width);
      final double y = above ? math.max(0, at.dy - label.height - 5) : math.min(priceBottom + 2, at.dy + 5);
      label.paint(canvas, Offset(x, y));
    }

    if (hovered == null) {
      mark(highIndex, true);
      mark(lowIndex, false);
    }

    // Last price tag on the axis.
    final double lastY = yFor(points.last.price);
    final TextPainter lastLabel = _label(formatMarketPrice(points.last.price), color: Colors.white);
    final Rect tag = Rect.fromLTWH(plotWidth + 4, lastY - lastLabel.height / 2 - 3, lastLabel.width + 8,
        lastLabel.height + 6);
    canvas.drawRRect(RRect.fromRectAndRadius(tag, const Radius.circular(3)), Paint()..color = color);
    lastLabel.paint(canvas, Offset(tag.left + 4, tag.top + 3));

    // Crosshair.
    final int? index = hovered;
    if (index != null && index < points.length) {
      final Offset at = Offset(xFor(index), yFor(points[index].price));
      final Paint crossPaint = Paint()
        ..color = ink.withValues(alpha: 0.35)
        ..strokeWidth = 1;
      canvas.drawLine(Offset(at.dx, priceTop), Offset(at.dx, size.height - axisHeight), crossPaint);
      canvas.drawLine(Offset(0, at.dy), Offset(plotWidth, at.dy), crossPaint);
      canvas.drawCircle(at, 4.5, Paint()..color = color);
      canvas.drawCircle(
          at,
          4.5,
          Paint()
            ..color = ink.withValues(alpha: 0.9)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2);
      final TextPainter timeLabel = _label(formatMarketTime(points[index].time, period, precise: true),
          color: ink.withValues(alpha: 0.9));
      final double x = (at.dx - timeLabel.width / 2 - 5).clamp(0.0, plotWidth - timeLabel.width - 10);
      final Rect box = Rect.fromLTWH(x, size.height - axisHeight + 1, timeLabel.width + 10, axisHeight - 2);
      canvas.drawRRect(RRect.fromRectAndRadius(box, const Radius.circular(3)),
          Paint()..color = Color.alphaBlend(ink.withValues(alpha: 0.10), surface.withValues(alpha: 1)));
      canvas.drawRRect(
          RRect.fromRectAndRadius(box, const Radius.circular(3)),
          Paint()
            ..color = ink.withValues(alpha: 0.25)
            ..style = PaintingStyle.stroke);
      timeLabel.paint(canvas, Offset(box.left + 5, box.top + (box.height - timeLabel.height) / 2));
    }
  }

  @override
  bool shouldRepaint(covariant _MarketChartPainter oldDelegate) =>
      !identical(oldDelegate.series, series) ||
      oldDelegate.hovered != hovered ||
      oldDelegate.color != color ||
      oldDelegate.ink != ink ||
      oldDelegate.surface != surface ||
      oldDelegate.period != period;
}

/// A compact trend line for list rows.
class MarketSparkline extends StatelessWidget {
  const MarketSparkline({super.key, required this.values, this.width = 72, this.height = 26});

  final List<double> values;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final ({Color up, Color down}) trend = marketTrendColors(context);
    final Color color = values.length > 1 && values.last < values.first ? trend.down : trend.up;
    return SizedBox(
      width: width,
      height: height,
      child: values.length < 2
          ? null
          : CustomPaint(painter: _SparklinePainter(values: values, color: color)),
    );
  }
}

class _SparklinePainter extends CustomPainter {
  _SparklinePainter({required this.values, required this.color});

  final List<double> values;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final double low = values.reduce(math.min);
    final double high = values.reduce(math.max);
    final double range = high - low == 0 ? 1 : high - low;
    double yFor(double value) => size.height - 2 - (value - low) / range * (size.height - 4);
    final Path path = Path()..moveTo(0, yFor(values.first));
    for (int i = 1; i < values.length; i++) {
      path.lineTo(i / (values.length - 1) * size.width, yFor(values[i]));
    }
    final Path area = Path.from(path)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(area, Paint()..color = color.withValues(alpha: 0.08));
    canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.3
          ..strokeJoin = StrokeJoin.round);
  }

  @override
  bool shouldRepaint(covariant _SparklinePainter oldDelegate) =>
      !identical(oldDelegate.values, values) || oldDelegate.color != color;
}
