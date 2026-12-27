import 'package:flutter/material.dart';

import '../../../models/settings.dart';
import '../../../models/util/theme_colors.dart';
import '../../quickmenu_designs/design_backdrop_stable.dart';

/// A window's flat ground, with the theme's backdrop and panel opacity, for
/// surfaces that are not already painted by an outer decoration. [light] is
/// painted over the ground and fades with it; high contrast leaves it out.
class PanelGround extends StatelessWidget {
  const PanelGround({super.key, required this.color, required this.child, this.light});

  final Color color;
  final CustomPainter? light;
  final Widget child;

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
    final double alpha = highContrast || !Design.hasBackdrop ? 1 : 0.86;
    Widget fill = ColoredBox(
      color: color.withValues(alpha: alpha),
      child: light == null || highContrast
          ? const SizedBox.expand()
          : RepaintBoundary(child: CustomPaint(painter: light, size: Size.infinite)),
    );
    final List<double> points = Design.panelOpacityPoints;
    if (!highContrast && points.length >= 4 && _panelFades(points)) {
      fill = ShaderMask(blendMode: BlendMode.dstIn, shaderCallback: _opacityShader, child: fill);
    }
    // Passthrough keeps a parent's minimum height on the child, so outlines
    // drawn by the child cover the same area as the ground.
    return Stack(
      fit: StackFit.passthrough,
      children: <Widget>[
        if (Design.hasBackdrop) const StableBackdrop(),
        Positioned.fill(child: IgnorePointer(child: fill)),
        child,
      ],
    );
  }
}
