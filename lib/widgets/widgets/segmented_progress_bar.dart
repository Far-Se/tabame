import 'package:flutter/material.dart';

/// Number of chunks a usage window's bar is split into, so each chunk reads as one
/// unit of its period: 5 for a 5-hour window (an hour each), 7 for a weekly one
/// (a day each). Returns null for windows with no natural unit.
int? usageWindowSegments(String label) {
  final String lower = label.toLowerCase();
  if (lower.contains('5-hour') || lower.contains('5h') || lower.contains('5 hour')) return 5;
  if (lower.contains('week') || lower.contains('7-day') || lower.contains('7 day')) return 7;
  return null;
}

/// Where the current time sits inside a usage window, as a 0..1 position on its bar.
///
/// [segments] picks the window length (5 → 5 hours, 7 → 7 days). With
/// [remaining] true the position is the fraction of time left (for bars showing
/// remaining quota); otherwise it is the fraction elapsed (for bars showing used
/// quota). Null when the window length or reset time is unknown.
double? usageTimeMarker(DateTime? reset, int? segments, {required bool remaining}) {
  if (reset == null) return null;
  final Duration? period = switch (segments) {
    5 => const Duration(hours: 5),
    7 => const Duration(days: 7),
    _ => null,
  };
  if (period == null) return null;
  final double left =
      (reset.difference(DateTime.now()).inSeconds / period.inSeconds).clamp(0.0, 1.0).toDouble();
  return remaining ? left : 1 - left;
}

/// A horizontal progress bar split into [segments] equal chunks, filled left to right.
/// With [segments] null or 1 it draws a single bar; with [value] null it shows an
/// indeterminate [LinearProgressIndicator]. [marker] (0..1) draws a vertical tick
/// at that position, e.g. the current time within the usage window.
class SegmentedProgressBar extends StatelessWidget {
  const SegmentedProgressBar({
    super.key,
    required this.value,
    required this.color,
    required this.backgroundColor,
    this.segments,
    this.height = 4,
    this.gap = 2,
    this.marker,
    this.markerColor = Colors.white,
  });

  /// Filled fraction in 0..1, or null while loading.
  final double? value;
  final int? segments;
  final Color color;
  final Color backgroundColor;
  final double height;
  final double gap;
  final double? marker;
  final Color markerColor;

  static const double _markerOverhang = 2;
  static const double _markerWidth = 1.5;

  @override
  Widget build(BuildContext context) {
    final BorderRadius radius = BorderRadius.circular(height / 2);
    if (value == null) {
      return ClipRRect(
        borderRadius: radius,
        child: LinearProgressIndicator(minHeight: height, color: color, backgroundColor: backgroundColor),
      );
    }

    final int count = (segments ?? 1).clamp(1, 100);
    final double filled = value!.clamp(0.0, 1.0) * count;
    final Widget bar = SizedBox(
      height: height,
      child: Row(
        children: <Widget>[
          for (int i = 0; i < count; i++) ...<Widget>[
            if (i > 0) SizedBox(width: gap),
            Expanded(child: _chunk((filled - i).clamp(0.0, 1.0), radius)),
          ],
        ],
      ),
    );
    if (marker == null) return bar;

    return SizedBox(
      height: height + _markerOverhang * 2,
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final double x = _markerX(marker!.clamp(0.0, 1.0), count, constraints.maxWidth);
          return Stack(
            children: <Widget>[
              Positioned(left: 0, right: 0, top: _markerOverhang, child: bar),
              Positioned(
                left: (x - _markerWidth / 2).clamp(0.0, constraints.maxWidth - _markerWidth),
                top: 0,
                bottom: 0,
                width: _markerWidth,
                child: DecoratedBox(
                  decoration: BoxDecoration(color: markerColor, borderRadius: BorderRadius.circular(1)),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  /// Maps a 0..1 position to an x offset, skipping the gaps between chunks so the
  /// tick lands at the same fraction of a chunk as the fill does.
  double _markerX(double position, int count, double width) {
    final double chunkWidth = (width - gap * (count - 1)) / count;
    final double units = position * count;
    final int index = units.floor().clamp(0, count - 1);
    return index * (chunkWidth + gap) + (units - index) * chunkWidth;
  }

  Widget _chunk(double fill, BorderRadius radius) {
    return ClipRRect(
      borderRadius: radius,
      child: ColoredBox(
        color: backgroundColor,
        child: Align(
          alignment: Alignment.centerLeft,
          child: FractionallySizedBox(
            widthFactor: fill,
            heightFactor: 1,
            child: ColoredBox(color: color),
          ),
        ),
      ),
    );
  }
}
