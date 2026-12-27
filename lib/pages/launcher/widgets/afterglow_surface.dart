import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Onest: a round, even grotesque. [tabular] keeps counts from shifting.
TextStyle afterglowTextStyle({
  double size = 13,
  required Color color,
  FontWeight weight = FontWeight.w500,
  double spacing = 0,
  bool tabular = false,
}) =>
    GoogleFonts.onest(
      fontSize: size,
      color: color,
      fontWeight: weight,
      letterSpacing: spacing,
      height: 1.3,
      fontFeatures: tabular ? const <FontFeature>[FontFeature.tabularFigures()] : null,
    );

/// Corner radii inside the frame, scaled from the theme's panel radius. Rows
/// sit four pixels inside a panel, so the two curves stay concentric.
abstract final class AfterglowRadii {
  static double panel(double frame) => (frame * 0.8).clamp(0.0, 20.0);
  static double row(double frame) => (panel(frame) - 4).clamp(0.0, 14.0);
}

/// The Afterglow palette: black glass in a dark room, lit by one warm lamp off
/// the top right corner. Light is the only decoration. It falls across the
/// ground, runs along the edge of the bar that takes input, and fills the
/// current item. Everything derives from the ground, text and accent, so
/// edited palettes keep their contrast.
@immutable
class AfterglowInks {
  const AfterglowInks._({
    required this.dark,
    required this.ground,
    required this.text,
    required this.accent,
    required this.cool,
    required this.well,
    required this.panel,
    required this.edge,
    required this.hover,
    required this.pill,
    required this.pillEdge,
    required this.dim,
    required this.faint,
  });

  factory AfterglowInks.resolve({required Color ground, required Color text, required Color accent}) {
    final Color opaque = ground.withValues(alpha: 1);
    final bool dark = ThemeData.estimateBrightnessForColor(opaque) == Brightness.dark;
    final Color panel = Color.alphaBlend(Colors.white.withValues(alpha: dark ? 0.02 : 0.72), opaque);
    final Color well = panel.withValues(alpha: dark ? 0.60 : 0.78);
    final HSLColor warm = HSLColor.fromColor(accent);
    return AfterglowInks._(
      dark: dark,
      ground: ground,
      text: text,
      accent: accent,
      cool: warm
          .withHue((warm.hue + 193) % 360)
          .withSaturation(warm.saturation.clamp(0.0, 0.78))
          .withLightness(dark ? 0.68 : 0.36)
          .toColor(),
      well: well,
      panel: panel,
      edge: text.withValues(alpha: dark ? 0.15 : 0.18),
      hover: text.withValues(alpha: dark ? 0.05 : 0.045),
      // Laid over the well, so the lamp behind a row cannot flatten the fade.
      pill: _acrossRow(<Color>[
        Color.alphaBlend(accent.withValues(alpha: dark ? 0.38 : 0.24), well),
        Color.alphaBlend(accent.withValues(alpha: dark ? 0.20 : 0.12), well),
        Color.alphaBlend(accent.withValues(alpha: dark ? 0.05 : 0.04), well),
      ]),
      pillEdge: accent.withValues(alpha: dark ? 0.85 : 0.70),
      dim: Color.alphaBlend(text.withValues(alpha: dark ? 0.68 : 0.76), panel),
      faint: Color.alphaBlend(text.withValues(alpha: dark ? 0.52 : 0.64), panel),
    );
  }

  static LinearGradient _acrossRow(List<Color> colors) =>
      LinearGradient(colors: colors, stops: const <double>[0, 0.45, 1]);

  final bool dark;
  final Color ground;
  final Color text;

  /// The lamp.
  final Color accent;

  /// Across the wheel from the accent, for things that are already running.
  final Color cool;

  /// The fill of panels. Translucent, so the light and any glass behind the
  /// frame still read through them.
  final Color well;

  /// The panel tone as one opaque color, for dialogs and popups.
  final Color panel;

  /// The window outline.
  final Color edge;
  final Color hover;

  /// The current item, lit from its leading edge.
  final LinearGradient pill;
  final Color pillEdge;

  /// Secondary lines, such as locations.
  final Color dim;

  /// Hints and the search placeholder.
  final Color faint;

  /// The strongest tone the pill reaches, for contrast checks and flat fills.
  Color get pillTone => Color.alphaBlend(pill.colors.first, panel);

  /// A row's fill in each state. Every state is the same kind of gradient, so
  /// an animated row crosses from one to the next without a jump.
  LinearGradient rowFill({required bool selected, required bool hovered}) =>
      selected ? pill : _acrossRow(List<Color>.filled(3, hovered ? hover : hover.withValues(alpha: 0)));

  @override
  bool operator ==(Object other) =>
      other is AfterglowInks && other.ground == ground && other.text == text && other.accent == accent;

  @override
  int get hashCode => Object.hash(ground, text, accent);
}

/// Warm light falling in from the top right corner. Painted once; nothing
/// moves.
class AfterglowLight extends CustomPainter {
  const AfterglowLight(this.inks);

  static const List<double> falloff = <double>[1, 0.82, 0.30, 0];
  static const List<double> stops = <double>[0, 0.30, 0.68, 1];
  static double strength({required bool dark}) => dark ? 0.29 : 0.20;

  final AfterglowInks inks;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final double reach = (size.width * 0.80).clamp(140.0, 560.0);
    final double depth = (size.height * 0.80).clamp(90.0, 320.0);
    canvas
      ..save()
      ..clipRect(Offset.zero & size)
      ..translate(size.width, 0)
      ..scale(reach, depth)
      ..drawRect(
        const Rect.fromLTRB(-1, 0, 0, 1),
        Paint()
          ..shader = ui.Gradient.radial(
            Offset.zero,
            1,
            <Color>[
              for (final double alpha in falloff) inks.accent.withValues(alpha: alpha * strength(dark: inks.dark)),
            ],
            stops,
          ),
      )
      ..restore();
  }

  @override
  bool shouldRepaint(AfterglowLight oldDelegate) => inks != oldDelegate.inks;
}

/// A dark glass panel. Its hairline is brightest toward the lamp. The one that
/// [glows] takes the accent along its edge instead and spills light below it;
/// a window should have only one of those. The caller supplies [shape], which
/// carries the user's corner style.
class AfterglowPanel extends StatelessWidget {
  const AfterglowPanel({
    super.key,
    required this.inks,
    required this.shape,
    required this.child,
    this.glows = false,
  });

  final AfterglowInks inks;
  final ShapeBorder shape;
  final Widget child;
  final bool glows;

  @override
  Widget build(BuildContext context) => Stack(
        fit: StackFit.passthrough,
        clipBehavior: Clip.none,
        children: <Widget>[
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _AfterglowPanelPainter(
                    inks: inks,
                    shape: shape,
                    glows: glows,
                    highContrast: MediaQuery.maybeHighContrastOf(context) ?? false,
                  ),
                ),
              ),
            ),
          ),
          Material(
            type: MaterialType.transparency,
            animationDuration: Duration.zero,
            shape: shape,
            clipBehavior: Clip.antiAlias,
            child: child,
          ),
        ],
      );
}

class _AfterglowPanelPainter extends CustomPainter {
  const _AfterglowPanelPainter({
    required this.inks,
    required this.shape,
    required this.glows,
    required this.highContrast,
  });

  final AfterglowInks inks;
  final ShapeBorder shape;
  final bool glows;
  final bool highContrast;

  @override
  void paint(Canvas canvas, Size size) {
    // A bar whose contents are hidden collapses; leave no sliver behind.
    if (size.height < 8 || size.width < 8) return;
    final Rect bounds = Offset.zero & size;
    final Path outline = shape.getOuterPath(bounds.deflate(0.5));
    final Paint stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    if (highContrast) {
      canvas.drawPath(outline, stroke..color = inks.text);
      return;
    }
    if (glows) _paintSpill(canvas, bounds, outline);
    canvas.drawPath(outline, Paint()..color = inks.well);
    stroke.shader = glows
        ? LinearGradient(
            colors: <Color>[
              inks.accent,
              inks.accent.withValues(alpha: 0.85),
              inks.text.withValues(alpha: inks.dark ? 0.26 : 0.22),
            ],
            stops: const <double>[0, 0.45, 1],
          ).createShader(bounds)
        : LinearGradient(
            begin: Alignment.topRight,
            end: Alignment.bottomLeft,
            colors: <Color>[
              inks.text.withValues(alpha: inks.dark ? 0.17 : 0.16),
              inks.text.withValues(alpha: inks.dark ? 0.07 : 0.08),
            ],
          ).createShader(bounds);
    canvas.drawPath(outline, stroke..strokeWidth = glows ? 1.25 : 1);
  }

  /// Light escaping under the panel. Kept outside the outline, so the panel's
  /// own translucent fill stays dark.
  void _paintSpill(Canvas canvas, Rect bounds, Path outline) {
    canvas
      ..save()
      ..clipPath(Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(bounds.inflate(40))
        ..addPath(outline, Offset.zero))
      ..drawPath(
        outline.shift(const Offset(0, 4)),
        Paint()
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8)
          ..shader = LinearGradient(
            colors: <Color>[
              inks.accent.withValues(alpha: inks.dark ? 0.50 : 0.34),
              inks.accent.withValues(alpha: inks.dark ? 0.34 : 0.22),
              inks.accent.withValues(alpha: 0),
            ],
            stops: const <double>[0, 0.55, 1],
          ).createShader(bounds),
      )
      ..restore();
  }

  @override
  bool shouldRepaint(_AfterglowPanelPainter oldDelegate) =>
      inks != oldDelegate.inks ||
      shape != oldDelegate.shape ||
      glows != oldDelegate.glows ||
      highContrast != oldDelegate.highContrast;
}
