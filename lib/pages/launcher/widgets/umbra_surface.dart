import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../models/settings.dart';
import '../../../models/util/theme_colors.dart';
import '../../quickmenu_designs/design_backdrop_stable.dart';

/// Manrope: light for big numbers and the query, bold for names.
/// [tabular] keeps counts from shifting.
TextStyle umbraTextStyle({
  double size = 13,
  required Color color,
  FontWeight weight = FontWeight.w500,
  double spacing = 0,
  bool tabular = false,
  double height = 1.3,
}) =>
    GoogleFonts.manrope(
      fontSize: size,
      color: color,
      fontWeight: weight,
      letterSpacing: spacing,
      height: height,
      fontFeatures: tabular ? const <ui.FontFeature>[ui.FontFeature.tabularFigures()] : null,
    );

/// Small, widely spaced capitals, like "MENU" and "RECENT ACTIVITY".
TextStyle umbraCapsStyle({double size = 10, required Color color, double spacing = 1.6}) =>
    umbraTextStyle(size: size, color: color, weight: FontWeight.w600, spacing: spacing, height: 1.2);

/// The Umbra palette: a deep field with charcoal glass cards on it, a lighter
/// raised pill for the current item, fading hairlines, and one ember accent
/// for the mark beside the current item and for status dots. Everything
/// derives from the ground, text and accent, so edited palettes keep their
/// contrast; on a light ground the same pieces read as ash and paper.
@immutable
class UmbraInks {
  const UmbraInks._({
    required this.dark,
    required this.ground,
    required this.text,
    required this.accent,
    required this.cardTop,
    required this.cardBottom,
    required this.cardEdge,
    required this.pill,
    required this.pillEdge,
    required this.hover,
    required this.rule,
    required this.dim,
    required this.faint,
    required this.star,
  });

  factory UmbraInks.resolve({required Color ground, required Color text, required Color accent}) {
    final Color opaque = ground.withValues(alpha: 1);
    final bool dark = ThemeData.estimateBrightnessForColor(opaque) == Brightness.dark;
    return UmbraInks._(
      dark: dark,
      ground: ground,
      text: text,
      accent: accent,
      cardTop: dark ? Colors.white.withValues(alpha: 0.075) : Colors.white.withValues(alpha: 0.82),
      cardBottom: dark ? Colors.white.withValues(alpha: 0.03) : Colors.white.withValues(alpha: 0.55),
      cardEdge: dark ? Colors.white.withValues(alpha: 0.085) : text.withValues(alpha: 0.09),
      pill: dark ? Colors.white.withValues(alpha: 0.075) : Colors.white,
      pillEdge: dark ? Colors.white.withValues(alpha: 0.10) : text.withValues(alpha: 0.10),
      hover: dark ? Colors.white.withValues(alpha: 0.04) : text.withValues(alpha: 0.045),
      rule: text.withValues(alpha: dark ? 0.14 : 0.16),
      dim: Color.alphaBlend(text.withValues(alpha: dark ? 0.60 : 0.62), opaque),
      faint: Color.alphaBlend(text.withValues(alpha: dark ? 0.44 : 0.48), opaque),
      star: dark ? Colors.white : text,
    );
  }

  final bool dark;
  final Color ground;
  final Color text;

  /// The ember: the current item's mark and status dots.
  final Color accent;

  /// Charcoal glass, lit from above.
  final Color cardTop;
  final Color cardBottom;
  final Color cardEdge;

  /// The current item's raised pill.
  final Color pill;
  final Color pillEdge;
  final Color hover;

  /// The bright middle of a fading hairline.
  final Color rule;
  final Color dim;

  /// Capital labels, hints and the search placeholder.
  final Color faint;
  final Color star;

  LinearGradient get cardFill => LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[cardTop, cardBottom],
      );

  List<BoxShadow> get cardShadow => <BoxShadow>[
        BoxShadow(
          color: Colors.black.withValues(alpha: dark ? 0.45 : 0.07),
          blurRadius: dark ? 22 : 14,
          offset: Offset(0, dark ? 8 : 4),
        ),
      ];

  List<BoxShadow> get pillShadow => <BoxShadow>[
        BoxShadow(
          color: Colors.black.withValues(alpha: dark ? 0.35 : 0.08),
          blurRadius: dark ? 8 : 4,
          offset: Offset(0, dark ? 2 : 1),
        ),
      ];

  @override
  bool operator ==(Object other) =>
      other is UmbraInks && other.ground == ground && other.text == text && other.accent == accent;

  @override
  int get hashCode => Object.hash(ground, text, accent);
}

/// Deep space: the ground with sparse stars and a shaft of light falling from
/// the top edge at [beamAt] across the width. Painted once; nothing moves.
/// Stars sit on a fixed grid, so resizing adds or removes them at the edges
/// without shuffling the rest. High contrast keeps the plain ground.
class UmbraSpace extends StatelessWidget {
  const UmbraSpace({
    super.key,
    required this.inks,
    required this.child,
    this.paintGround = true,
    this.groundAlpha = 1,
    this.includeBackdrop = false,
    this.followPanelOpacity = false,
    this.beam = true,
    this.beamAt = 0.84,
    this.beamLength = 0.75,
  });

  final UmbraInks inks;
  final Widget child;

  /// Off when a parent decoration already fills the ground; the space then
  /// adds only its stars and light.
  final bool paintGround;
  final double groundAlpha;
  final bool includeBackdrop;

  /// Apply the QuickMenu theme's panel opacity gradient to the field.
  final bool followPanelOpacity;
  final bool beam;

  /// Where the shaft falls, as a share of the width.
  final double beamAt;

  /// How far the shaft reaches, as a share of the height.
  final double beamLength;

  static bool _panelFades(List<double> points) {
    for (int i = 1; i < points.length; i += 2) {
      if (points[i] < 0.999) return true;
    }
    return false;
  }

  static Shader _opacityShader(Rect bounds) {
    final List<double> points = Design.panelOpacityPoints;
    return LinearGradient(
      begin: panelAlignmentMap[Design.panelOpacityBegin] ?? Alignment.topCenter,
      end: panelAlignmentMap[Design.panelOpacityEnd] ?? Alignment.bottomCenter,
      colors: <Color>[
        for (int i = 1; i < points.length; i += 2) Colors.white.withValues(alpha: points[i].clamp(0.0, 1.0)),
      ],
      stops: <double>[
        for (int i = 0; i + 1 < points.length; i += 2) points[i],
      ],
    ).createShader(bounds);
  }

  @override
  Widget build(BuildContext context) {
    final bool highContrast = MediaQuery.maybeHighContrastOf(context) ?? false;
    Widget field = CustomPaint(
      painter: _UmbraSpacePainter(
        inks: inks,
        paintGround: paintGround,
        groundAlpha: highContrast ? 1 : groundAlpha.clamp(0.0, 1.0).toDouble(),
        highContrast: highContrast,
        beam: beam,
        beamAt: beamAt,
        beamLength: beamLength,
      ),
      size: Size.infinite,
    );
    final List<double> points = Design.panelOpacityPoints;
    if (followPanelOpacity && !highContrast && points.length >= 4 && _panelFades(points)) {
      field = ShaderMask(blendMode: BlendMode.dstIn, shaderCallback: _opacityShader, child: field);
    }
    // Passthrough keeps a parent's minimum height on the child, so outlines
    // drawn by the child cover the same area as the field.
    return Stack(
      fit: StackFit.passthrough,
      children: <Widget>[
        if (includeBackdrop) const StableBackdrop(),
        Positioned.fill(child: IgnorePointer(child: ExcludeSemantics(child: RepaintBoundary(child: field)))),
        child,
      ],
    );
  }
}

class _UmbraSpacePainter extends CustomPainter {
  const _UmbraSpacePainter({
    required this.inks,
    required this.paintGround,
    required this.groundAlpha,
    required this.highContrast,
    required this.beam,
    required this.beamAt,
    required this.beamLength,
  });

  static const double _cell = 64;

  final UmbraInks inks;
  final bool paintGround;
  final double groundAlpha;
  final bool highContrast;
  final bool beam;
  final double beamAt;
  final double beamLength;

  static int _hash(int x, int y) {
    int h = (x * 374761393 + y * 668265263 + 1013904223) & 0x7fffffff;
    h = ((h ^ (h >> 13)) * 1274126177) & 0x7fffffff;
    return h ^ (h >> 16);
  }

  static int _next(int h) => (h * 1103515245 + 12345) & 0x7fffffff;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final Rect bounds = Offset.zero & size;
    if (highContrast) {
      if (paintGround) canvas.drawRect(bounds, Paint()..color = inks.ground.withValues(alpha: 1));
      return;
    }
    if (paintGround) canvas.drawRect(bounds, Paint()..color = inks.ground.withValues(alpha: groundAlpha));
    _paintStars(canvas, size);
    if (beam) _paintBeam(canvas, size);
  }

  void _paintStars(Canvas canvas, Size size) {
    final double scale = inks.dark ? 1 : 0.55;
    final List<double> faint = <double>[];
    final List<double> mid = <double>[];
    final List<double> bright = <double>[];
    final List<Offset> glints = <Offset>[];
    for (int cy = 0; cy * _cell < size.height; cy++) {
      for (int cx = 0; cx * _cell < size.width; cx++) {
        int h = _hash(cx, cy);
        // Zero to two stars a cell, one on average: sparse, like the sky
        // behind a city.
        final int count = const <int>[0, 1, 1, 2][h & 3];
        for (int i = 0; i < count; i++) {
          h = _next(h);
          final double x = (cx + (h & 0xffff) / 0xffff) * _cell;
          h = _next(h);
          final double y = (cy + (h & 0xffff) / 0xffff) * _cell;
          h = _next(h);
          if (x > size.width || y > size.height) continue;
          final int tier = (h >> 4) % 100;
          final List<double> bucket = tier < 55
              ? faint
              : tier < 88
                  ? mid
                  : bright;
          if (tier >= 97) {
            glints.add(Offset(x, y));
          } else {
            bucket
              ..add(x)
              ..add(y);
          }
        }
      }
    }
    void dots(List<double> points, double diameter, double alpha) {
      if (points.isEmpty) return;
      canvas.drawRawPoints(
        ui.PointMode.points,
        Float32List.fromList(points),
        Paint()
          ..color = inks.star.withValues(alpha: alpha * scale)
          ..strokeCap = StrokeCap.round
          ..strokeWidth = diameter,
      );
    }

    dots(faint, 1.0, 0.22);
    dots(mid, 1.4, 0.40);
    dots(bright, 1.8, 0.62);
    if (glints.isEmpty) return;
    final Paint halo = Paint()
      ..color = inks.star.withValues(alpha: 0.30 * scale)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5);
    final Paint core = Paint()..color = inks.star.withValues(alpha: 0.90 * scale);
    for (final Offset glint in glints) {
      canvas.drawCircle(glint, 3.2, halo);
      canvas.drawCircle(glint, 1.1, core);
    }
  }

  void _paintBeam(Canvas canvas, Size size) {
    final double x = size.width * beamAt;
    final double reach = math.min(size.height * beamLength, 520);
    final bool dark = inks.dark;
    // A wide soft glow, then the bright core, then the bloom where the light
    // enters at the top edge.
    _shaft(canvas, x, math.min(70, size.width * 0.18), reach * 0.95, dark ? 0.07 : 0.45);
    _shaft(canvas, x, 5, reach * 0.70, dark ? 0.30 : 0.90);
    _shaft(canvas, x, 1.2, reach * 0.55, dark ? 0.45 : 1);
    final Rect bloom = Rect.fromCircle(center: Offset(x, 0), radius: 90);
    canvas.drawRect(
      bloom,
      Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            Colors.white.withValues(alpha: dark ? 0.16 : 0.60),
            Colors.white.withValues(alpha: 0),
          ],
        ).createShader(bloom),
    );
  }

  void _shaft(Canvas canvas, double x, double halfWidth, double length, double alpha) {
    if (length <= 0 || halfWidth <= 0) return;
    final Rect shaft = Rect.fromLTWH(x - halfWidth, 0, halfWidth * 2, length);
    canvas.saveLayer(shaft, Paint());
    canvas.drawRect(
      shaft,
      Paint()
        ..shader = LinearGradient(
          colors: <Color>[
            Colors.white.withValues(alpha: 0),
            Colors.white.withValues(alpha: alpha),
            Colors.white.withValues(alpha: 0),
          ],
        ).createShader(shaft),
    );
    canvas.drawRect(
      shaft,
      Paint()
        ..blendMode = BlendMode.dstIn
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[Colors.white, Colors.white.withValues(alpha: 0.35), Colors.white.withValues(alpha: 0)],
          stops: const <double>[0, 0.35, 1],
        ).createShader(shaft),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_UmbraSpacePainter oldDelegate) =>
      inks != oldDelegate.inks ||
      paintGround != oldDelegate.paintGround ||
      groundAlpha != oldDelegate.groundAlpha ||
      highContrast != oldDelegate.highContrast ||
      beam != oldDelegate.beam ||
      beamAt != oldDelegate.beamAt ||
      beamLength != oldDelegate.beamLength;
}

/// A hairline that fades out at both ends.
class UmbraRule extends StatelessWidget {
  const UmbraRule({super.key, required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 1,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: <Color>[color.withValues(alpha: 0), color, color.withValues(alpha: 0)],
            ),
          ),
        ),
      );
}

/// The ember mark beside the current item, with a little glow.
class UmbraEmberBar extends StatelessWidget {
  const UmbraEmberBar({super.key, required this.color, this.height = 18});

  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: SizedBox(
          width: 2,
          height: height,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(1),
              boxShadow: <BoxShadow>[BoxShadow(color: color.withValues(alpha: 0.6), blurRadius: 6)],
            ),
          ),
        ),
      );
}

/// A small status dot in the ember, like "12 expire soon".
class UmbraDot extends StatelessWidget {
  const UmbraDot({super.key, required this.color, this.size = 6});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: SizedBox.square(
          dimension: size,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              boxShadow: <BoxShadow>[BoxShadow(color: color.withValues(alpha: 0.5), blurRadius: 5)],
            ),
          ),
        ),
      );
}
