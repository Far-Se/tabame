import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../models/settings.dart';
import '../../../models/util/theme_colors.dart';
import '../../quickmenu_designs/design_backdrop_stable.dart';

/// Geist, the sidebar's quiet sans. [tabular] keeps counts from shifting.
TextStyle folioTextStyle({
  double size = 13,
  required Color color,
  FontWeight weight = FontWeight.w400,
  double spacing = 0,
  bool tabular = false,
}) =>
    GoogleFonts.geist(
      fontSize: size,
      color: color,
      fontWeight: weight,
      letterSpacing: spacing,
      height: 1.3,
      fontFeatures: tabular ? const <ui.FontFeature>[ui.FontFeature.tabularFigures()] : null,
    );

/// Sentence case for section labels that arrive in capitals, like "Chats".
String folioSentenceCase(String label) {
  if (label.isEmpty || label != label.toUpperCase() || label == label.toLowerCase()) return label;
  return label[0] + label.substring(1).toLowerCase();
}

/// The Folio palette: a browser sidebar of frosted slate glass. Tiles, the
/// search field and tab folders sit on one soft fill, the selected tab on a
/// lighter pill, and the accent is kept for focus outlines and the halftone
/// dot field. Everything derives from the ground, text and accent, so edited
/// palettes keep their contrast.
@immutable
class FolioInks {
  const FolioInks._({
    required this.dark,
    required this.ground,
    required this.text,
    required this.accent,
    required this.top,
    required this.bottom,
    required this.fill,
    required this.fillEdge,
    required this.pill,
    required this.hover,
    required this.hairline,
    required this.edge,
    required this.dim,
    required this.faint,
    required this.dot,
    required this.focusFill,
    required this.focusEdge,
    required this.accentText,
  });

  factory FolioInks.resolve({required Color ground, required Color text, required Color accent}) {
    final Color opaque = ground.withValues(alpha: 1);
    final bool dark = ThemeData.estimateBrightnessForColor(opaque) == Brightness.dark;
    final HSLColor hue = HSLColor.fromColor(accent);
    return FolioInks._(
      dark: dark,
      ground: ground,
      text: text,
      accent: accent,
      top: dark ? Color.lerp(opaque, Colors.white, 0.04)! : Color.lerp(opaque, Colors.white, 0.30)!,
      bottom: dark ? Color.lerp(opaque, Colors.black, 0.12)! : Color.lerp(opaque, Colors.black, 0.03)!,
      fill: dark ? Colors.white.withValues(alpha: 0.08) : Colors.white.withValues(alpha: 0.62),
      fillEdge: dark ? Colors.white.withValues(alpha: 0.035) : text.withValues(alpha: 0.07),
      pill: dark ? Colors.white.withValues(alpha: 0.12) : Colors.white,
      hover: dark ? Colors.white.withValues(alpha: 0.06) : text.withValues(alpha: 0.05),
      hairline: text.withValues(alpha: dark ? 0.09 : 0.10),
      edge: dark ? Colors.white.withValues(alpha: 0.11) : text.withValues(alpha: 0.13),
      dim: Color.alphaBlend(text.withValues(alpha: dark ? 0.64 : 0.66), opaque),
      faint: Color.alphaBlend(text.withValues(alpha: dark ? 0.44 : 0.48), opaque),
      dot: dark ? Color.lerp(accent, Colors.white, 0.08)! : accent,
      focusFill: accent.withValues(alpha: dark ? 0.16 : 0.12),
      focusEdge: accent.withValues(alpha: dark ? 0.72 : 0.62),
      accentText: dark
          ? Color.lerp(accent, Colors.white, 0.25)!
          : hue.withLightness((hue.lightness * 0.78).clamp(0.0, 1.0)).toColor(),
    );
  }

  final bool dark;
  final Color ground;
  final Color text;
  final Color accent;

  /// Glass wash, top to bottom.
  final Color top;
  final Color bottom;

  /// Tiles, the search field, tab folders and the status pill.
  final Color fill;
  final Color fillEdge;

  /// The selected tab.
  final Color pill;
  final Color hover;

  /// Dividers inside the panel.
  final Color hairline;

  /// Panel outline.
  final Color edge;
  final Color dim;

  /// Timestamps, counts, hints and the search placeholder.
  final Color faint;

  /// The halftone dot field.
  final Color dot;

  /// The accent outline of a focused folder, like a drop target.
  final Color focusFill;
  final Color focusEdge;

  /// Accent for small glyphs and text on the panel.
  final Color accentText;

  /// The selected pill lifts off a light sidebar with a soft shadow; on a
  /// dark one the lighter fill alone carries it.
  List<BoxShadow> get pillShadow => dark
      ? const <BoxShadow>[]
      : <BoxShadow>[
          BoxShadow(color: Colors.black.withValues(alpha: 0.09), blurRadius: 3, offset: const Offset(0, 1)),
          BoxShadow(color: Colors.black.withValues(alpha: 0.04), blurRadius: 1),
        ];

  @override
  bool operator ==(Object other) =>
      other is FolioInks && other.ground == ground && other.text == text && other.accent == accent;

  @override
  int get hashCode => Object.hash(ground, text, accent);
}

/// Frosted sidebar glass: a quiet top-to-bottom wash, a hairline of light on
/// the top edge, and a halftone dot field rising from one corner, as if a
/// dot-matrix page shows through. Painted once; nothing moves. High contrast
/// keeps the plain ground and drops the dots.
class FolioGlass extends StatelessWidget {
  const FolioGlass({
    super.key,
    required this.inks,
    required this.child,
    this.paintGround = true,
    this.groundAlpha = 1,
    this.includeBackdrop = false,
    this.followPanelOpacity = false,
    this.halftone = true,
    this.halftoneAnchor = Alignment.bottomRight,
    this.halftoneReach = 0.78,
  });

  final FolioInks inks;
  final Widget child;

  /// Off when a parent decoration already fills the ground; the glass then
  /// adds only its lift, shade and dots.
  final bool paintGround;
  final double groundAlpha;
  final bool includeBackdrop;

  /// Apply the QuickMenu theme's panel opacity gradient to the glass.
  final bool followPanelOpacity;
  final bool halftone;
  final Alignment halftoneAnchor;

  /// How far the dot field reaches from its corner, as a share of the
  /// panel's longest side.
  final double halftoneReach;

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
    Widget material = Stack(
      fit: StackFit.expand,
      children: <Widget>[
        CustomPaint(
          painter: _FolioGlassPainter(
            inks: inks,
            paintGround: paintGround,
            groundAlpha: highContrast ? 1 : groundAlpha.clamp(0.0, 1.0).toDouble(),
            highContrast: highContrast,
          ),
        ),
        if (halftone && !highContrast)
          FolioHalftone(
            color: inks.dot,
            anchor: halftoneAnchor,
            reach: halftoneReach,
            opacity: inks.dark ? 0.42 : 0.30,
          ),
      ],
    );
    final List<double> points = Design.panelOpacityPoints;
    if (followPanelOpacity && !highContrast && points.length >= 4 && _panelFades(points)) {
      material = ShaderMask(blendMode: BlendMode.dstIn, shaderCallback: _opacityShader, child: material);
    }
    // Passthrough keeps a parent's minimum height on the child, so outlines
    // drawn by the child cover the same area as the glass.
    return Stack(
      fit: StackFit.passthrough,
      children: <Widget>[
        if (includeBackdrop) const StableBackdrop(),
        Positioned.fill(child: IgnorePointer(child: ExcludeSemantics(child: RepaintBoundary(child: material)))),
        child,
      ],
    );
  }
}

class _FolioGlassPainter extends CustomPainter {
  const _FolioGlassPainter({
    required this.inks,
    required this.paintGround,
    required this.groundAlpha,
    required this.highContrast,
  });

  final FolioInks inks;
  final bool paintGround;
  final double groundAlpha;
  final bool highContrast;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final Rect bounds = Offset.zero & size;
    if (highContrast) {
      if (paintGround) canvas.drawRect(bounds, Paint()..color = inks.ground.withValues(alpha: 1));
      return;
    }
    final Paint wash = Paint();
    if (paintGround) {
      wash.shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[
          inks.top.withValues(alpha: groundAlpha),
          inks.ground.withValues(alpha: groundAlpha),
          inks.bottom.withValues(alpha: groundAlpha),
        ],
        stops: const <double>[0, 0.35, 1],
      ).createShader(bounds);
    } else {
      // Over a ground filled by the parent: only the lift and the shade.
      wash.shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[
          Colors.white.withValues(alpha: inks.dark ? 0.035 : 0.22),
          Colors.white.withValues(alpha: 0),
          Colors.black.withValues(alpha: inks.dark ? 0.10 : 0.025),
        ],
        stops: const <double>[0, 0.35, 1],
      ).createShader(bounds);
    }
    canvas.drawRect(bounds, wash);
    // Light catching the top edge of the glass.
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, 1),
      Paint()..color = Colors.white.withValues(alpha: inks.dark ? 0.07 : 0.5),
    );
  }

  @override
  bool shouldRepaint(_FolioGlassPainter oldDelegate) =>
      inks != oldDelegate.inks ||
      paintGround != oldDelegate.paintGround ||
      groundAlpha != oldDelegate.groundAlpha ||
      highContrast != oldDelegate.highContrast;
}

/// A dot-matrix screen: a square grid of round dots whose size and strength
/// follow ribbons sweeping up from [anchor], fading out within [reach]. The
/// dots are batched by strength into a few point draws.
class FolioHalftone extends StatelessWidget {
  const FolioHalftone({
    super.key,
    required this.color,
    this.anchor = Alignment.bottomRight,
    this.reach = 0.78,
    this.opacity = 0.4,
  });

  final Color color;
  final Alignment anchor;
  final double reach;
  final double opacity;

  @override
  Widget build(BuildContext context) => CustomPaint(
        painter: _FolioHalftonePainter(color: color, anchor: anchor, reach: reach, opacity: opacity),
        size: Size.infinite,
      );
}

class _FolioHalftonePainter extends CustomPainter {
  const _FolioHalftonePainter({
    required this.color,
    required this.anchor,
    required this.reach,
    required this.opacity,
  });

  static const double _pitch = 6;
  static const double _maxRadius = 1.35;
  static const int _levels = 5;

  final Color color;
  final Alignment anchor;
  final double reach;
  final double opacity;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || opacity <= 0 || reach <= 0) return;
    final Offset origin = anchor.alongSize(size);
    final double span = size.longestSide * reach;
    final List<List<double>> buckets = <List<double>>[for (int i = 0; i < _levels; i++) <double>[]];
    for (double y = _pitch / 2; y < size.height; y += _pitch) {
      for (double x = _pitch / 2; x < size.width; x += _pitch) {
        final double distance = (Offset(x, y) - origin).distance / span;
        if (distance >= 1) continue;
        final double envelope = math.pow(1 - distance, 1.6).toDouble();
        // Ribbons rising from the lower left to the upper right, bent by a
        // slow swell, with brighter patches along each ridge.
        final double phase = (x * 0.55 + y * 0.85) / 14 + math.sin(y / 60 + x / 140) * 1.4;
        final double ridge = math.pow(0.5 + 0.5 * math.sin(phase), 2.2).toDouble();
        final double patch = 0.6 + 0.4 * math.sin(x / 45 - y / 80);
        final double value = ridge * patch * envelope;
        if (value < 0.06) continue;
        buckets[math.min(_levels - 1, (value * _levels).floor())]
          ..add(x)
          ..add(y);
      }
    }
    for (int level = 0; level < _levels; level++) {
      final List<double> points = buckets[level];
      if (points.isEmpty) continue;
      final double t = (level + 1) / _levels;
      canvas.drawRawPoints(
        ui.PointMode.points,
        Float32List.fromList(points),
        Paint()
          ..color = color.withValues(alpha: color.a * opacity * (0.25 + 0.75 * t))
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 2 * _maxRadius * (0.5 + 0.5 * t),
      );
    }
  }

  @override
  bool shouldRepaint(_FolioHalftonePainter oldDelegate) =>
      color != oldDelegate.color ||
      anchor != oldDelegate.anchor ||
      reach != oldDelegate.reach ||
      opacity != oldDelegate.opacity;
}
