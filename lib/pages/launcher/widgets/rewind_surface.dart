import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:window_manager/window_manager.dart';

import '../../../models/settings.dart';
import '../../../models/util/theme_colors.dart';
import '../../quickmenu_designs/design_backdrop_stable.dart';

/// On-screen-display caps (Workbench), the voice of a VCR menu.
TextStyle rewindOsdStyle({double size = 12, required Color color, double spacing = 1.4, List<Shadow>? shadows}) =>
    GoogleFonts.workbench(fontSize: size, color: color, letterSpacing: spacing, height: 1.1, shadows: shadows);

/// The Rewind palette, derived from a screen ground, a phosphor text color,
/// and an accent. The tint, the cool fringe, and the sunset stripes are hue
/// turns of the accent, so a user palette keeps them in harmony.
@immutable
class RewindInks {
  const RewindInks._({
    required this.dark,
    required this.ground,
    required this.text,
    required this.accent,
    required this.tint,
    required this.cool,
    required this.stripes,
    required this.dim,
    required this.border,
    required this.selection,
    required this.ledge,
    required this.keyFill,
  });

  factory RewindInks.resolve({required Color ground, required Color text, required Color accent}) {
    final Color opaque = ground.withValues(alpha: 1);
    final bool dark = ThemeData.estimateBrightnessForColor(opaque) == Brightness.dark;
    final HSLColor hue = HSLColor.fromColor(accent);
    Color turn(double degrees, {double? saturation, double? lightness}) => hue
        .withHue((hue.hue + degrees) % 360)
        .withSaturation((saturation ?? hue.saturation).clamp(0.0, 1.0))
        .withLightness((lightness ?? hue.lightness).clamp(0.0, 1.0))
        .toColor();
    final double stripeLight = dark ? hue.lightness.clamp(0.55, 0.72) : hue.lightness.clamp(0.42, 0.56);
    return RewindInks._(
      dark: dark,
      ground: ground,
      text: text,
      accent: accent,
      tint: turn(-55, saturation: hue.saturation * 0.7),
      cool: turn(180, lightness: dark ? 0.68 : 0.45),
      stripes: <Color>[
        turn(-34, lightness: stripeLight),
        turn(-12, lightness: stripeLight),
        turn(12, lightness: stripeLight),
        turn(32, lightness: stripeLight),
      ],
      dim: Color.alphaBlend(text.withValues(alpha: dark ? 0.62 : 0.66), opaque),
      border: text.withValues(alpha: dark ? 0.14 : 0.16),
      selection: Color.alphaBlend(accent.withValues(alpha: dark ? 0.15 : 0.12), opaque),
      ledge: dark ? Colors.black.withValues(alpha: 0.20) : text.withValues(alpha: 0.05),
      keyFill: text.withValues(alpha: dark ? 0.10 : 0.08),
    );
  }

  final bool dark;
  final Color ground;
  final Color text;
  final Color accent;

  /// Dusk tint toward the horizon.
  final Color tint;

  /// The cool half of the color fringe on selected titles.
  final Color cool;

  /// Four sunset stripes, warm to warmer.
  final List<Color> stripes;
  final Color dim;
  final Color border;
  final Color selection;

  /// Darker glass under footers and the QuickMenu status area.
  final Color ledge;
  final Color keyFill;

  /// Red and blue guns a hair out of convergence, plus a little phosphor
  /// bloom. Use on short, prominent text only.
  List<Shadow> fringe({double offset = 0.8}) => <Shadow>[
        Shadow(offset: Offset(-offset, 0), color: cool.withValues(alpha: 0.55)),
        Shadow(offset: Offset(offset, 0), color: accent.withValues(alpha: 0.55)),
        Shadow(blurRadius: 8, color: accent.withValues(alpha: dark ? 0.35 : 0.18)),
      ];

  @override
  bool operator ==(Object other) =>
      other is RewindInks && other.ground == ground && other.text == text && other.accent == accent;

  @override
  int get hashCode => Object.hash(ground, text, accent);
}

/// A late-night CRT. The screen pass paints a dusk gradient, a horizon glow,
/// two slow out-of-focus lights, and an occasional VHS tracking line under the
/// child; the glass pass lays scanlines, a rolling hum bar, the tube vignette,
/// a glare, and grain over it.
///
/// The clock runs at about 30 frames a second while the window is focused and
/// motion is allowed, and stops otherwise. High contrast drops both passes to
/// the plain ground. The glass never takes pointer events.
class RewindScreen extends StatefulWidget {
  const RewindScreen({
    super.key,
    required this.inks,
    required this.child,
    this.radius = 0,
    this.paintGround = true,
    this.surfaceOpacity = 1,
    this.includeBackdrop = false,
    this.followPanelOpacity = false,
    this.screen = true,
    this.glass = true,
  });

  final RewindInks inks;
  final Widget child;

  /// Corner radius of the tube, for the vignette.
  final double radius;

  /// Off when the frame's decoration already fills the ground.
  final bool paintGround;
  final double surfaceOpacity;
  final bool includeBackdrop;

  /// Apply the QuickMenu theme's panel opacity gradient to the screen pass.
  final bool followPanelOpacity;
  final bool screen;
  final bool glass;

  @override
  State<RewindScreen> createState() => _RewindScreenState();
}

class _RewindScreenState extends State<RewindScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver, WindowListener {
  static Future<ui.FragmentProgram>? _program;
  static const Duration _frame = Duration(microseconds: 33333);

  ui.FragmentShader? _screenShader;
  ui.FragmentShader? _glassShader;
  late final Ticker _ticker = createTicker(_tick);
  final ValueNotifier<double> _time = ValueNotifier<double>(0);
  Duration _lastFrame = Duration.zero;
  double _scan = 3;
  bool _motion = false;
  bool _focused = true;
  bool _resumed = true;

  bool get _running => _motion && _focused && _resumed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    windowManager.addListener(this);
    _load();
  }

  Future<void> _load() async {
    try {
      final ui.FragmentProgram program =
          await (_program ??= ui.FragmentProgram.fromAsset('resources/shaders/rewind.frag'));
      final ui.FragmentShader screen = program.fragmentShader();
      final ui.FragmentShader glass = program.fragmentShader();
      if (!mounted) {
        screen.dispose();
        glass.dispose();
        return;
      }
      setState(() {
        _screenShader = screen;
        _glassShader = glass;
      });
    } catch (error) {
      _program = null;
      debugPrint('Rewind shader unavailable: $error');
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final double ratio = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1;
    // Three device pixels per line at any scale, so the lines never beat.
    _scan = (3 * ratio).roundToDouble().clamp(2.0, 12.0) / ratio;
    _motion = !(MediaQuery.maybeDisableAnimationsOf(context) ?? false) &&
        !(MediaQuery.maybeHighContrastOf(context) ?? false) &&
        TickerMode.valuesOf(context).enabled;
    // Without motion, rest at the start of the loop: hum bar and tracking
    // line are both off screen there.
    if (!_motion) _time.value = 0;
    _sync();
  }

  void _sync() {
    if (_running) {
      if (!_ticker.isActive) {
        _lastFrame = Duration.zero;
        _ticker.start();
      }
    } else if (_ticker.isActive) {
      _ticker.stop();
    }
  }

  void _tick(Duration elapsed) {
    final Duration step = elapsed - _lastFrame;
    if (step < _frame) return;
    _lastFrame = elapsed;
    _time.value = (_time.value + step.inMicroseconds / 1e6) % 3080;
  }

  @override
  void onWindowFocus() {
    _focused = true;
    _sync();
  }

  @override
  void onWindowBlur() {
    _focused = false;
    _sync();
  }

  @override
  void onWindowMinimize() => onWindowBlur();

  @override
  void onWindowRestore() => onWindowFocus();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _resumed = state == AppLifecycleState.resumed;
    _sync();
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    WidgetsBinding.instance.removeObserver(this);
    _ticker.dispose();
    _time.dispose();
    _screenShader?.dispose();
    _glassShader?.dispose();
    super.dispose();
  }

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

  _RewindPainter _painter(ui.FragmentShader? shader, int mode, double groundAlpha, bool highContrast) => _RewindPainter(
        shader: shader,
        mode: mode,
        inks: widget.inks,
        time: _time,
        scan: _scan,
        radius: widget.radius,
        groundAlpha: groundAlpha,
        highContrast: highContrast,
      );

  @override
  Widget build(BuildContext context) {
    final bool highContrast = MediaQuery.maybeHighContrastOf(context) ?? false;
    final double opacity = highContrast ? 1 : widget.surfaceOpacity.clamp(0.0, 1.0).toDouble();
    Widget? screen;
    if (widget.screen) {
      screen = CustomPaint(
        painter: _painter(_screenShader, 0, widget.paintGround ? opacity : 0, highContrast),
        size: Size.infinite,
      );
      final List<double> points = Design.panelOpacityPoints;
      if (widget.followPanelOpacity && !highContrast && points.length >= 4 && _panelFades(points)) {
        screen = ShaderMask(blendMode: BlendMode.dstIn, shaderCallback: _opacityShader, child: screen);
      }
    }

    // Passthrough keeps a parent's minimum height on the child, so frames
    // drawn by the child cover the same area as the screen.
    return Stack(
      fit: StackFit.passthrough,
      children: <Widget>[
        if (widget.includeBackdrop) const StableBackdrop(),
        if (screen != null) Positioned.fill(child: IgnorePointer(child: RepaintBoundary(child: screen))),
        RepaintBoundary(child: widget.child),
        if (widget.glass && !highContrast)
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(painter: _painter(_glassShader, 1, 0, highContrast), size: Size.infinite),
              ),
            ),
          ),
      ],
    );
  }
}

class _RewindPainter extends CustomPainter {
  _RewindPainter({
    required this.shader,
    required this.mode,
    required this.inks,
    required this.time,
    required this.scan,
    required this.radius,
    required this.groundAlpha,
    required this.highContrast,
  }) : super(repaint: time);

  final ui.FragmentShader? shader;

  /// 0 paints the screen, 1 the glass.
  final int mode;
  final RewindInks inks;
  final ValueNotifier<double> time;
  final double scan;
  final double radius;
  final double groundAlpha;
  final bool highContrast;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final Rect bounds = Offset.zero & size;
    final ui.FragmentShader? effect = shader;
    if (highContrast || effect == null) {
      // Plain screen while the shader loads, if it cannot compile, or in
      // high contrast. The glass pass simply stays clear.
      if (mode == 0 && groundAlpha > 0) {
        canvas.drawRect(bounds, Paint()..color = inks.ground.withValues(alpha: groundAlpha));
      }
      return;
    }
    effect
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, time.value)
      ..setFloat(3, mode.toDouble())
      ..setFloat(4, inks.dark ? 1 : 0)
      ..setFloat(5, scan)
      ..setFloat(6, radius);
    int slot = 7;
    for (final Color color in <Color>[inks.ground, inks.accent, inks.tint]) {
      effect
        ..setFloat(slot++, color.r)
        ..setFloat(slot++, color.g)
        ..setFloat(slot++, color.b);
    }
    effect.setFloat(slot, groundAlpha);
    canvas.drawRect(bounds, Paint()..shader = effect);
  }

  @override
  bool shouldRepaint(_RewindPainter oldDelegate) =>
      shader != oldDelegate.shader ||
      mode != oldDelegate.mode ||
      inks != oldDelegate.inks ||
      time != oldDelegate.time ||
      scan != oldDelegate.scan ||
      radius != oldDelegate.radius ||
      groundAlpha != oldDelegate.groundAlpha ||
      highContrast != oldDelegate.highContrast;
}

/// Sunset stripes. Horizontal stripes stack down and fill the width; vertical
/// ones sit side by side and fill the height. With [fade], they thin out
/// toward the far end.
class RewindStripes extends StatelessWidget {
  const RewindStripes({
    super.key,
    required this.colors,
    this.band = 2,
    this.vertical = false,
    this.fade = false,
  });

  final List<Color> colors;
  final double band;
  final bool vertical;
  final bool fade;

  @override
  Widget build(BuildContext context) {
    final double thickness = colors.length * band;
    return ExcludeSemantics(
      child: SizedBox(
        width: vertical ? thickness : double.infinity,
        height: vertical ? double.infinity : thickness,
        child: CustomPaint(
          painter: _RewindStripesPainter(colors: colors, band: band, vertical: vertical, fade: fade),
        ),
      ),
    );
  }
}

class _RewindStripesPainter extends CustomPainter {
  const _RewindStripesPainter({required this.colors, required this.band, required this.vertical, required this.fade});

  final List<Color> colors;
  final double band;
  final bool vertical;
  final bool fade;

  @override
  void paint(Canvas canvas, Size size) {
    for (int i = 0; i < colors.length; i++) {
      final Rect rect =
          vertical ? Rect.fromLTWH(i * band, 0, band, size.height) : Rect.fromLTWH(0, i * band, size.width, band);
      final Paint paint = Paint()..isAntiAlias = false;
      if (fade) {
        paint.shader = LinearGradient(
          begin: vertical ? Alignment.topCenter : Alignment.centerLeft,
          end: vertical ? Alignment.bottomCenter : Alignment.centerRight,
          colors: <Color>[colors[i], colors[i].withValues(alpha: 0)],
          stops: const <double>[0.35, 1],
        ).createShader(rect);
      } else {
        paint.color = colors[i];
      }
      canvas.drawRect(rect, paint);
    }
  }

  @override
  bool shouldRepaint(_RewindStripesPainter oldDelegate) =>
      !listEquals(colors, oldDelegate.colors) ||
      band != oldDelegate.band ||
      vertical != oldDelegate.vertical ||
      fade != oldDelegate.fade;
}

/// A hairline that fades out at both ends, for quiet dividers.
class RewindFadeLine extends StatelessWidget {
  const RewindFadeLine({super.key, required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 1,
        width: double.infinity,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: <Color>[color.withValues(alpha: 0), color, color, color.withValues(alpha: 0)],
              stops: const <double>[0, 0.15, 0.85, 1],
            ),
          ),
        ),
      );
}

/// A tape reel turning while a search runs. Rests still under reduced motion.
class RewindReel extends StatefulWidget {
  const RewindReel({super.key, required this.inks, this.size = 18});

  final RewindInks inks;
  final double size;

  @override
  State<RewindReel> createState() => _RewindReelState();
}

class _RewindReelState extends State<RewindReel> with SingleTickerProviderStateMixin {
  late final AnimationController _turn = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bool still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (!still && TickerMode.valuesOf(context).enabled) {
      if (!_turn.isAnimating) _turn.repeat();
    } else {
      _turn
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: CustomPaint(
          size: Size.square(widget.size),
          painter: _RewindReelPainter(turn: _turn, inks: widget.inks),
        ),
      );
}

class _RewindReelPainter extends CustomPainter {
  _RewindReelPainter({required this.turn, required this.inks}) : super(repaint: turn);

  final Animation<double> turn;
  final RewindInks inks;

  @override
  void paint(Canvas canvas, Size size) {
    final Offset center = size.center(Offset.zero);
    final double radius = size.shortestSide / 2 - 1;
    final Paint rim = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = inks.text.withValues(alpha: 0.8);
    canvas.drawCircle(center, radius, rim);
    canvas.drawCircle(center, radius * 0.28, Paint()..color = inks.accent);
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(turn.value * 6.2831853);
    final Paint spoke = Paint()
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round
      ..color = inks.text.withValues(alpha: 0.8);
    for (int i = 0; i < 3; i++) {
      canvas.rotate(6.2831853 / 3);
      canvas.drawLine(Offset(0, -radius * 0.38), Offset(0, -radius * 0.82), spoke);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_RewindReelPainter oldDelegate) => turn != oldDelegate.turn || inks != oldDelegate.inks;
}

/// The VCR play mark.
class RewindPlayMark extends StatelessWidget {
  const RewindPlayMark({super.key, required this.color, this.size = 8});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: CustomPaint(size: Size(size, size * 1.15), painter: _RewindPlayPainter(color)),
      );
}

class _RewindPlayPainter extends CustomPainter {
  const _RewindPlayPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(
      Path()
        ..moveTo(0, 0)
        ..lineTo(size.width, size.height / 2)
        ..lineTo(0, size.height)
        ..close(),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_RewindPlayPainter oldDelegate) => color != oldDelegate.color;
}
