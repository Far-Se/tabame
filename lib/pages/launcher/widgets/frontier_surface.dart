import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:window_manager/window_manager.dart';

import '../../../models/settings.dart';
import '../../../models/util/theme_colors.dart';
import '../../quickmenu_designs/design_backdrop_stable.dart';

/// Total width of the square neatline: outer rule, survey bar band, inner rule.
const double frontierNeatline = 7;

/// Engraved map-label caps (IM Fell English SC), widely spaced.
TextStyle frontierLabelStyle({double size = 11, required Color color, double spacing = 2.4}) =>
    GoogleFonts.imFellEnglishSc(fontSize: size, color: color, letterSpacing: spacing, height: 1.15);

/// Wood-type title for the map cartouche (Rye). Used once per surface.
TextStyle frontierTitleStyle({double size = 12, required Color color, double spacing = 1.6}) =>
    GoogleFonts.rye(fontSize: size, color: color, letterSpacing: spacing, height: 1.1);

/// The Frontier palette, derived from a paper ground, an ink, and an accent.
/// Everything is one sepia ink on paper; water is the paper greyed and
/// darkened, and the accent is kept for the route, pins, and boundaries.
@immutable
class FrontierInks {
  const FrontierInks._({
    required this.dark,
    required this.ground,
    required this.text,
    required this.accent,
    required this.ink,
    required this.paper,
    required this.water,
    required this.dim,
    required this.selection,
    required this.ledge,
    required this.keyFill,
    required this.halo,
  });

  factory FrontierInks.resolve({required Color ground, required Color text, required Color accent}) {
    final Color opaque = ground.withValues(alpha: 1);
    final bool dark = ThemeData.estimateBrightnessForColor(opaque) == Brightness.dark;
    final HSLColor paperTone = HSLColor.fromColor(opaque);
    final Color greyed = paperTone
        .withSaturation(paperTone.saturation * 0.15)
        .withLightness((paperTone.lightness * 0.92).clamp(0.0, 1.0))
        .toColor();
    return FrontierInks._(
      dark: dark,
      ground: ground,
      text: text,
      accent: accent,
      ink: text,
      paper: Color.lerp(opaque, Colors.white, dark ? 0.08 : 0.30)!,
      water: dark ? Color.lerp(greyed, Colors.black, 0.25)! : Color.lerp(greyed, text, 0.18)!,
      dim: Color.alphaBlend(text.withValues(alpha: dark ? 0.64 : 0.66), opaque),
      // A sepia wash, the way a region is shaded in ink; the dashed boundary
      // around it carries the accent.
      selection: Color.alphaBlend(text.withValues(alpha: dark ? 0.10 : 0.08), opaque),
      ledge: Color.lerp(opaque, text, dark ? 0.10 : 0.07)!.withValues(alpha: 0.7),
      keyFill: Color.lerp(opaque, Colors.white, dark ? 0.12 : 0.45)!,
      halo: Color.lerp(opaque, Colors.white, dark ? 0.08 : 0.35)!.withValues(alpha: 0.85),
    );
  }

  final bool dark;
  final Color ground;
  final Color text;
  final Color accent;

  /// Printed lines: contours, rules, outlines.
  final Color ink;

  /// Bleached paper, for the light segments of the survey bar.
  final Color paper;
  final Color water;
  final Color dim;
  final Color selection;

  /// Translucent band under footers, like a map legend.
  final Color ledge;

  /// Key caps in the legend.
  final Color keyFill;

  /// Light underlay that keeps the dashed route readable over any terrain.
  final Color halo;

  /// Dash-dot territory boundary.
  Color get boundary => accent.withValues(alpha: 0.55);

  @override
  bool operator ==(Object other) =>
      other is FrontierInks && other.ground == ground && other.text == text && other.accent == accent;

  @override
  int get hashCode => Object.hash(ground, text, accent);
}

/// A hand-inked frontier map on worn, folded parchment: hachured hills,
/// rivers, woodland, and lakes drawn by a shader, with a camera that pans the
/// map under the sheet's worn edges.
///
/// With [routes], rows wrapped in [FrontierWaypoint] report to the sheet. The
/// selected one gets a dashed trail from the [FrontierOrigin], and the map pans
/// to a spot that belongs to that result, so the same result always lands on
/// the same place. With [parallax], the map drifts a little under the pointer.
///
/// Motion is finite: a pan settles in about half a second and nothing runs
/// while the sheet is still. Reduced motion, high contrast, a blurred window,
/// or a hidden app jump straight to the end state.
class FrontierMap extends StatefulWidget {
  const FrontierMap({
    super.key,
    required this.inks,
    required this.child,
    this.paintGround = true,
    this.surfaceOpacity = 1,
    this.includeBackdrop = false,
    this.followPanelOpacity = false,
    this.routes = false,
    this.parallax = false,
  });

  final FrontierInks inks;
  final Widget child;

  /// Off when the frame's decoration already fills the ground.
  final bool paintGround;
  final double surfaceOpacity;
  final bool includeBackdrop;

  /// Apply the QuickMenu theme's panel opacity gradient to the sheet.
  final bool followPanelOpacity;
  final bool routes;
  final bool parallax;

  @override
  State<FrontierMap> createState() => _FrontierMapState();
}

class _FrontierMapState extends State<FrontierMap>
    with TickerProviderStateMixin, WidgetsBindingObserver, WindowListener {
  static Future<ui.FragmentProgram>? _program;

  /// Smoothing times, in seconds, for the camera's critically damped follow.
  /// A pan eases in and out with no sudden start and settles in about three
  /// smoothing times. A new target bends the glide instead of restarting it.
  static const double _travel = 1.7;
  static const double _drift = 1.2;

  ui.FragmentShader? _shader;
  final GlobalKey _sheetKey = GlobalKey();
  final Stopwatch _watch = Stopwatch()..start();
  late final _FrontierRoutes _routes = _FrontierRoutes(_sheetKey, _onWaypoint);
  final ValueNotifier<Offset> _camera = ValueNotifier<Offset>(Offset.zero);
  late final Ticker _pan = createTicker(_onPan);
  late final AnimationController _trail = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
  )..addListener(_onTrail);
  Duration _lastPanTick = Duration.zero;
  double _smoothing = _travel;
  Offset _position = Offset.zero;
  Offset _velocity = Offset.zero;
  Offset _panTo = Offset.zero;
  Offset _trailFrom = Offset.zero;
  int _lastShift = -1000;
  bool _motion = false;
  bool _focused = true;
  bool _resumed = true;

  bool get _motionAllowed => _motion && _focused && _resumed;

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
          await (_program ??= ui.FragmentProgram.fromAsset('resources/shaders/frontier.frag'));
      final ui.FragmentShader shader = program.fragmentShader();
      if (!mounted) {
        shader.dispose();
        return;
      }
      setState(() => _shader = shader);
    } catch (error) {
      _program = null;
      debugPrint('Frontier shader unavailable: $error');
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motion = !(MediaQuery.maybeDisableAnimationsOf(context) ?? false) &&
        !(MediaQuery.maybeHighContrastOf(context) ?? false) &&
        TickerMode.valuesOf(context).enabled;
    if (!_motionAllowed) _settle();
  }

  /// Jump every motion to where it was heading.
  void _settle() {
    _pan.stop();
    _trail.stop();
    _velocity = Offset.zero;
    _position = _panTo;
    _camera.value = _panTo;
    _routes.present(Offset.zero);
  }

  /// Each result owns a spot on the map, picked from its seed.
  static Offset _spotFor(int seed) {
    final math.Random random = math.Random(seed);
    return Offset((random.nextDouble() - 0.5) * 300, (random.nextDouble() - 0.5) * 220);
  }

  void _travelTo(Offset target, double smoothing) {
    if (!_motionAllowed) {
      _panTo = target;
      _settle();
      return;
    }
    if ((target - _panTo).distanceSquared < 0.25) return;
    _panTo = target;
    _smoothing = smoothing;
    if (!_pan.isActive) {
      _lastPanTick = Duration.zero;
      _pan.start();
    }
  }

  /// One step of a critically damped spring toward [_panTo] (the SmoothDamp
  /// form), so speed changes are always gradual.
  void _onPan(Duration elapsed) {
    final double dt = ((elapsed - _lastPanTick).inMicroseconds / 1e6).clamp(0.0, 0.1).toDouble();
    _lastPanTick = elapsed;
    if (dt <= 0) return;
    final double omega = 2 / _smoothing;
    final double x = omega * dt;
    final double decay = 1 / (1 + x + 0.48 * x * x + 0.235 * x * x * x);
    final Offset change = _position - _panTo;
    final Offset carry = (_velocity + change * omega) * dt;
    _velocity = (_velocity - carry * omega) * decay;
    _position = _panTo + (change + carry) * decay;
    if ((_position - _panTo).distance < 0.05 && _velocity.distance < 0.5) {
      _pan.stop();
      _velocity = Offset.zero;
      _position = _panTo;
      _camera.value = _panTo;
      return;
    }
    // Repaint only once the sheet has moved a visible amount.
    if ((_position - _camera.value).distanceSquared >= 0.04) _camera.value = _position;
  }

  void _onTrail() => _routes.present(_trailFrom * (1 - Curves.easeOutCubic.transform(_trail.value)));

  /// A different result became the waypoint. [drift] is where the trail end
  /// was drawn, relative to the new waypoint.
  void _onWaypoint(Offset drift, int seed) {
    _travelTo(_spotFor(seed), _travel);
    // Held arrow keys arrive faster than a trail can be read. Follow them.
    final int now = _watch.elapsedMilliseconds;
    final bool rapid = now - _lastShift < 110;
    _lastShift = now;
    if (!_motionAllowed || rapid || drift == Offset.zero) {
      _trail.stop();
      _routes.present(Offset.zero);
      return;
    }
    _trailFrom = drift;
    _trail.forward(from: 0);
  }

  void _hover(PointerEvent event) {
    if (!widget.parallax || !_motionAllowed) return;
    final RenderObject? box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize || box.size.isEmpty) return;
    final Offset fromCenter = event.localPosition - box.size.center(Offset.zero);
    // Whole pixels, so small hand tremors do not restart the drift.
    final Offset target = Offset((fromCenter.dx * -0.06).roundToDouble(), (fromCenter.dy * -0.06).roundToDouble());
    _travelTo(target, _drift);
  }

  void _exit(PointerEvent event) {
    if (widget.parallax) _travelTo(Offset.zero, _drift);
  }

  @override
  void onWindowFocus() => _focused = true;

  @override
  void onWindowBlur() {
    _focused = false;
    _settle();
  }

  @override
  void onWindowMinimize() => onWindowBlur();

  @override
  void onWindowRestore() => onWindowFocus();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _resumed = state == AppLifecycleState.resumed;
    if (!_resumed) _settle();
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    WidgetsBinding.instance.removeObserver(this);
    _pan.dispose();
    _trail.dispose();
    _routes.dispose();
    _camera.dispose();
    _shader?.dispose();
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

  @override
  Widget build(BuildContext context) {
    final bool highContrast = MediaQuery.maybeHighContrastOf(context) ?? false;
    final double opacity = highContrast ? 1 : widget.surfaceOpacity.clamp(0.0, 1.0).toDouble();
    Widget sheet = CustomPaint(
      painter: _FrontierMapPainter(
        shader: _shader,
        inks: widget.inks,
        camera: _camera,
        groundAlpha: widget.paintGround ? opacity : 0,
        highContrast: highContrast,
      ),
      size: Size.infinite,
    );
    final List<double> points = Design.panelOpacityPoints;
    if (widget.followPanelOpacity && !highContrast && points.length >= 4 && _panelFades(points)) {
      sheet = ShaderMask(blendMode: BlendMode.dstIn, shaderCallback: _opacityShader, child: sheet);
    }

    Widget content = RepaintBoundary(child: widget.child);
    if (widget.routes) {
      content = _FrontierScope(
        routes: _routes,
        child: NotificationListener<ScrollNotification>(
          onNotification: (ScrollNotification notification) {
            _routes.queueGeometry();
            return false;
          },
          child: content,
        ),
      );
    }

    return MouseRegion(
      hitTestBehavior: HitTestBehavior.translucent,
      onHover: widget.parallax ? _hover : null,
      onExit: widget.parallax ? _exit : null,
      // Passthrough keeps a parent's minimum height on the child, so frames
      // drawn by the child cover the same area as the sheet.
      child: Stack(
        fit: StackFit.passthrough,
        children: <Widget>[
          if (widget.includeBackdrop) const StableBackdrop(),
          Positioned.fill(child: IgnorePointer(child: RepaintBoundary(child: sheet))),
          // The trail runs under the rows, so pins and town marks sit on it.
          if (widget.routes)
            Positioned.fill(
              child: IgnorePointer(
                child: RepaintBoundary(
                  child: CustomPaint(
                    key: _sheetKey,
                    painter: _FrontierRoutePainter(routes: _routes, inks: widget.inks, highContrast: highContrast),
                    size: Size.infinite,
                  ),
                ),
              ),
            ),
          content,
        ],
      ),
    );
  }
}

class _FrontierMapPainter extends CustomPainter {
  _FrontierMapPainter({
    required this.shader,
    required this.inks,
    required this.camera,
    required this.groundAlpha,
    required this.highContrast,
  }) : super(repaint: camera);

  final ui.FragmentShader? shader;
  final FrontierInks inks;
  final ValueNotifier<Offset> camera;
  final double groundAlpha;
  final bool highContrast;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final Rect bounds = Offset.zero & size;
    final ui.FragmentShader? effect = shader;
    if (highContrast || effect == null) {
      // Plain paper while the shader loads, if it cannot compile, or in high
      // contrast. Rows carry their own selection, so nothing is lost.
      if (groundAlpha > 0) canvas.drawRect(bounds, Paint()..color = inks.ground.withValues(alpha: groundAlpha));
      return;
    }
    final Offset view = camera.value;
    effect
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, view.dx)
      ..setFloat(3, view.dy)
      ..setFloat(4, inks.dark ? 1 : 0);
    int slot = 5;
    for (final Color color in <Color>[inks.ground, inks.ink, inks.water]) {
      effect
        ..setFloat(slot++, color.r)
        ..setFloat(slot++, color.g)
        ..setFloat(slot++, color.b);
    }
    effect.setFloat(slot, groundAlpha);
    canvas.drawRect(bounds, Paint()..shader = effect);
  }

  @override
  bool shouldRepaint(_FrontierMapPainter oldDelegate) =>
      shader != oldDelegate.shader ||
      inks != oldDelegate.inks ||
      camera != oldDelegate.camera ||
      groundAlpha != oldDelegate.groundAlpha ||
      highContrast != oldDelegate.highContrast;
}

class _FrontierRoutePainter extends CustomPainter {
  _FrontierRoutePainter({required this.routes, required this.inks, required this.highContrast})
      : super(repaint: routes);

  final _FrontierRoutes routes;
  final FrontierInks inks;
  final bool highContrast;

  @override
  void paint(Canvas canvas, Size size) {
    final Rect? target = routes.target;
    final Rect? origin = routes.origin;
    if (target == null || origin == null) return;
    final Path trail = _trail(origin.center, target.center + routes.drift);
    if (!highContrast) {
      canvas.drawPath(
        trail,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4.5
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = inks.halo,
      );
    }
    final Paint dash = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = inks.accent;
    for (final ui.PathMetric metric in trail.computeMetrics()) {
      for (double at = 0; at < metric.length; at += 10) {
        canvas.drawPath(metric.extractPath(at, math.min(at + 6, metric.length)), dash);
      }
    }
  }

  /// Leaves the origin, eases across to the waypoint's column, then wanders
  /// down to it like a trail. The wander follows y, so a moving end does not
  /// make the whole trail wriggle.
  static Path _trail(Offset from, Offset to) {
    final Path path = Path()..moveTo(from.dx, from.dy);
    final double span = (to.dy - from.dy).abs();
    if (span < 1) return path..lineTo(to.dx, to.dy);
    final int steps = math.max(2, (span / 4).ceil());
    for (int i = 1; i <= steps; i++) {
      final double t = i / steps;
      final double y = ui.lerpDouble(from.dy, to.dy, t)!;
      final double across = Curves.easeInOut.transform((t * 4).clamp(0.0, 1.0).toDouble());
      final double wander = math.sin(y * 0.075) * 2.4 * math.sin(math.pi * t);
      path.lineTo(ui.lerpDouble(from.dx, to.dx, across)! + wander, y);
    }
    return path;
  }

  @override
  bool shouldRepaint(_FrontierRoutePainter oldDelegate) =>
      routes != oldDelegate.routes || inks != oldDelegate.inks || highContrast != oldDelegate.highContrast;
}

class _FrontierScope extends InheritedWidget {
  const _FrontierScope({required this.routes, required super.child});

  final _FrontierRoutes routes;

  static _FrontierRoutes? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_FrontierScope>()?.routes;

  @override
  bool updateShouldNotify(_FrontierScope oldWidget) => routes != oldWidget.routes;
}

/// Marks a result row's pin. The selected one becomes the waypoint. Outside a
/// [FrontierMap] with routes this is a plain pass-through.
class FrontierWaypoint extends SingleChildRenderObjectWidget {
  const FrontierWaypoint({super.key, required this.selected, this.seed = 0, required super.child});

  final bool selected;

  /// Picks the result's spot on the map; use something stable, like its title.
  final int seed;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderFrontierMark(_FrontierScope.of(context), isOrigin: false, selected: selected, seed: seed);

  @override
  void updateRenderObject(BuildContext context, covariant RenderObject renderObject) {
    (renderObject as _RenderFrontierMark)
      ..routes = _FrontierScope.of(context)
      ..selected = selected
      ..seed = seed;
  }
}

/// Where trails start: the "you are here" mark.
class FrontierOrigin extends SingleChildRenderObjectWidget {
  const FrontierOrigin({super.key, required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderFrontierMark(_FrontierScope.of(context), isOrigin: true, selected: false, seed: 0);

  @override
  void updateRenderObject(BuildContext context, covariant RenderObject renderObject) {
    (renderObject as _RenderFrontierMark).routes = _FrontierScope.of(context);
  }
}

class _RenderFrontierMark extends RenderProxyBox {
  _RenderFrontierMark(this._routes, {required this.isOrigin, required bool selected, required int seed})
      : _selected = selected,
        _seed = seed;

  final bool isOrigin;
  _FrontierRoutes? _routes;
  bool _selected;
  int _seed;

  set routes(_FrontierRoutes? value) {
    if (_routes == value) return;
    if (attached) _routes?.unregister(this);
    _routes = value;
    if (attached) _routes?.register(this);
  }

  bool get selected => _selected;

  set selected(bool value) {
    if (_selected == value) return;
    _selected = value;
    _routes?.queueGeometry();
  }

  int get seed => _seed;

  set seed(int value) {
    if (_seed == value) return;
    _seed = value;
    if (_selected) _routes?.queueGeometry();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _routes?.register(this);
  }

  @override
  void detach() {
    _routes?.unregister(this);
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (isOrigin || _selected) _routes?.queueGeometry();
    super.paint(context, offset);
  }
}

class _FrontierRoutes extends ChangeNotifier {
  _FrontierRoutes(this.sheetKey, this.onWaypoint);

  final GlobalKey sheetKey;
  final void Function(Offset drift, int seed) onWaypoint;
  final Set<_RenderFrontierMark> _waypoints = <_RenderFrontierMark>{};
  _RenderFrontierMark? _originMark;
  _RenderFrontierMark? _holder;
  int _holderSeed = 0;

  /// The selected row's pin and the origin, in sheet coordinates.
  Rect? target;
  Rect? origin;

  /// Offset of the drawn trail end from [target] while it travels.
  Offset drift = Offset.zero;

  bool _pending = false;
  bool _disposed = false;

  RenderBox? get _sheet {
    final RenderObject? render = sheetKey.currentContext?.findRenderObject();
    return render is RenderBox && render.attached && render.hasSize ? render : null;
  }

  void register(_RenderFrontierMark mark) {
    if (_disposed) return;
    if (mark.isOrigin) {
      _originMark = mark;
    } else {
      _waypoints.add(mark);
    }
    queueGeometry();
  }

  void unregister(_RenderFrontierMark mark) {
    if (mark.isOrigin) {
      if (_originMark == mark) _originMark = null;
    } else {
      _waypoints.remove(mark);
    }
    queueGeometry();
  }

  void queueGeometry() {
    if (_disposed || _pending) return;
    _pending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pending = false;
      if (!_disposed) _sync();
    });
  }

  /// Bounds in sheet coordinates, clipped by scroll views and other clips.
  Rect? _visibleBounds(RenderBox box) {
    final RenderBox? sheet = _sheet;
    if (sheet == null || !box.attached || !box.hasSize) return null;
    Rect bounds = MatrixUtils.transformRect(box.getTransformTo(sheet), Offset.zero & box.size);
    RenderObject child = box;
    RenderObject? ancestor = child.parent;
    while (ancestor != null && ancestor != sheet) {
      final Rect? clip = ancestor.describeApproximatePaintClip(child);
      if (clip != null) bounds = bounds.intersect(MatrixUtils.transformRect(ancestor.getTransformTo(sheet), clip));
      child = ancestor;
      ancestor = ancestor.parent;
    }
    bounds = bounds.intersect(Offset.zero & sheet.size);
    return bounds.isEmpty || !bounds.isFinite ? null : bounds;
  }

  void _sync() {
    final _RenderFrontierMark? originMark = _originMark;
    final Rect? start = originMark == null ? null : _visibleBounds(originMark);
    _RenderFrontierMark? selected;
    for (final _RenderFrontierMark mark in _waypoints) {
      if (mark.selected) selected = mark;
    }
    final Rect? bounds = selected == null ? null : _visibleBounds(selected);
    if (selected == null || bounds == null) {
      final bool changed = target != null || origin != start;
      target = null;
      origin = start;
      _holder = null;
      if (changed) notifyListeners();
      return;
    }
    final bool changedRow = selected != _holder || selected.seed != _holderSeed;
    if (!changedRow && bounds == target && start == origin) return;
    final Rect? previous = target;
    target = bounds;
    origin = start;
    _holder = selected;
    _holderSeed = selected.seed;
    if (changedRow) {
      onWaypoint(previous == null ? Offset.zero : previous.center + drift - bounds.center, selected.seed);
    }
    // Same row in a new place means the list scrolled. Follow it exactly.
    notifyListeners();
  }

  void present(Offset value) {
    if (_disposed) return;
    drift = value;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Waypoint pin for the selected row; a small hollow town mark otherwise.
class FrontierPin extends StatelessWidget {
  const FrontierPin({super.key, required this.inks, required this.selected});

  final FrontierInks inks;
  final bool selected;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: CustomPaint(
          size: const Size(14, 18),
          painter: _FrontierPinPainter(inks: inks, selected: selected),
        ),
      );
}

class _FrontierPinPainter extends CustomPainter {
  const _FrontierPinPainter({required this.inks, required this.selected});

  final FrontierInks inks;
  final bool selected;

  @override
  void paint(Canvas canvas, Size size) {
    final double cx = size.width / 2;
    if (!selected) {
      final Offset center = Offset(cx, size.height / 2);
      canvas.drawCircle(center, 3, Paint()..color = inks.paper);
      canvas.drawCircle(
        center,
        3,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = inks.ink.withValues(alpha: 0.5),
      );
      return;
    }
    const double radius = 5.5;
    final Offset head = Offset(cx, radius + 1);
    final Path pin = Path()
      ..moveTo(cx, size.height - 0.5)
      ..lineTo(cx - radius * 0.86, head.dy + radius * 0.5)
      ..arcTo(Rect.fromCircle(center: head, radius: radius), math.pi * 0.833, math.pi * 1.334, false)
      ..close();
    canvas.drawPath(pin, Paint()..color = inks.accent);
    canvas.drawPath(
      pin,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..strokeJoin = StrokeJoin.round
        ..color = Color.lerp(inks.accent, Colors.black, 0.45)!,
    );
    canvas.drawCircle(head, 2, Paint()..color = inks.paper);
  }

  @override
  bool shouldRepaint(_FrontierPinPainter oldDelegate) => inks != oldDelegate.inks || selected != oldDelegate.selected;
}

/// The map border. Square corners get the full neatline: an outer rule, a band
/// of alternating survey bars, and an inner rule. Any other corner shape gets
/// just its theme-shaped [border].
class FrontierNeatline extends StatelessWidget {
  const FrontierNeatline({super.key, required this.inks, this.outerRule = true, this.border});

  final FrontierInks inks;

  /// Off when the frame's decoration already draws the outer rule.
  final bool outerRule;
  final ShapeBorder? border;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: CustomPaint(
          painter: _FrontierNeatlinePainter(
            inks: inks,
            outerRule: outerRule,
            border: border,
            highContrast: MediaQuery.maybeHighContrastOf(context) ?? false,
          ),
          size: Size.infinite,
        ),
      );
}

class _FrontierNeatlinePainter extends CustomPainter {
  const _FrontierNeatlinePainter({
    required this.inks,
    required this.outerRule,
    required this.border,
    required this.highContrast,
  });

  final FrontierInks inks;
  final bool outerRule;
  final ShapeBorder? border;
  final bool highContrast;

  static const double _band = 2.5;
  static const double _bar = 14;

  void _frame(Canvas canvas, Size size, double inset, double width, Paint paint) {
    final double w = size.width;
    final double h = size.height;
    canvas.drawRect(Rect.fromLTRB(inset, inset, w - inset, inset + width), paint);
    canvas.drawRect(Rect.fromLTRB(inset, h - inset - width, w - inset, h - inset), paint);
    canvas.drawRect(Rect.fromLTRB(inset, inset + width, inset + width, h - inset - width), paint);
    canvas.drawRect(Rect.fromLTRB(w - inset - width, inset + width, w - inset, h - inset - width), paint);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    if (border != null) {
      border!.paint(canvas, Offset.zero & size);
      return;
    }
    final Paint ink = Paint()
      ..isAntiAlias = false
      ..color = inks.ink;
    double t = 1;
    if (outerRule) {
      _frame(canvas, size, 0, 1.5, ink);
      t = 2.5;
    }
    final double w = size.width;
    final double h = size.height;
    if (w < (t + _band) * 4 || h < (t + _band) * 4) return;

    // Survey bar band: bleached paper with alternating inked bars.
    _frame(canvas, size, t, _band, Paint()..color = highContrast ? inks.ground : inks.paper);
    final Paint bar = Paint()
      ..isAntiAlias = false
      ..color = inks.ink.withValues(alpha: highContrast ? 1 : 0.78);
    final double lo = t + _band;
    int i = 0;
    for (double x = lo; x < w - lo; x += _bar, i++) {
      if (i.isOdd) continue;
      final double right = math.min(x + _bar, w - lo);
      canvas.drawRect(Rect.fromLTRB(x, t, right, lo), bar);
      canvas.drawRect(Rect.fromLTRB(x, h - lo, right, h - t), bar);
    }
    i = 0;
    for (double y = lo; y < h - lo; y += _bar, i++) {
      if (i.isOdd) continue;
      final double bottom = math.min(y + _bar, h - lo);
      canvas.drawRect(Rect.fromLTRB(t, y, lo, bottom), bar);
      canvas.drawRect(Rect.fromLTRB(w - lo, y, w - t, bottom), bar);
    }
    for (final Offset corner in <Offset>[Offset(t, t), Offset(w - lo, t), Offset(t, h - lo), Offset(w - lo, h - lo)]) {
      canvas.drawRect(corner & const Size(_band, _band), ink);
    }

    _frame(canvas, size, lo + 1, 1, ink);
  }

  @override
  bool shouldRepaint(_FrontierNeatlinePainter oldDelegate) =>
      inks != oldDelegate.inks ||
      outerRule != oldDelegate.outerRule ||
      border != oldDelegate.border ||
      highContrast != oldDelegate.highContrast;
}

/// Dash-dot territory boundary, as drawn between regions on a map.
class FrontierBoundary extends StatelessWidget {
  const FrontierBoundary({super.key, required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 2,
        width: double.infinity,
        child: CustomPaint(painter: _FrontierBoundaryPainter(color)),
      );
}

class _FrontierBoundaryPainter extends CustomPainter {
  const _FrontierBoundaryPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint paint = Paint()..color = color;
    final double y = (size.height - 1.4) / 2;
    double x = 0;
    while (x < size.width) {
      canvas.drawRect(Rect.fromLTWH(x, y, math.min(9, size.width - x), 1.4), paint);
      x += 12;
      if (x + 1.6 <= size.width) canvas.drawRect(Rect.fromLTWH(x, (size.height - 1.6) / 2, 1.6, 1.6), paint);
      x += 4.6;
    }
  }

  @override
  bool shouldRepaint(_FrontierBoundaryPainter oldDelegate) => color != oldDelegate.color;
}

/// Dashed outline that follows any shape, for the selected territory. A null
/// [color] draws nothing; the widget stays in the tree, so toggling it keeps
/// the child's state.
class FrontierTerritory extends StatelessWidget {
  const FrontierTerritory({super.key, required this.shape, required this.color, required this.child});

  final ShapeBorder shape;
  final Color? color;
  final Widget child;

  @override
  Widget build(BuildContext context) => CustomPaint(
        foregroundPainter: color == null ? null : _FrontierTerritoryPainter(shape: shape, color: color!),
        child: child,
      );
}

class _FrontierTerritoryPainter extends CustomPainter {
  const _FrontierTerritoryPainter({required this.shape, required this.color});

  final ShapeBorder shape;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final Path outline = shape.getOuterPath((Offset.zero & size).deflate(0.75));
    final Paint paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3
      ..color = color;
    for (final ui.PathMetric metric in outline.computeMetrics()) {
      for (double at = 0; at < metric.length; at += 9) {
        canvas.drawPath(metric.extractPath(at, math.min(at + 5.5, metric.length)), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_FrontierTerritoryPainter oldDelegate) => shape != oldDelegate.shape || color != oldDelegate.color;
}

/// A small compass rose, north point in the accent.
class FrontierCompass extends StatelessWidget {
  const FrontierCompass({super.key, required this.inks, this.size = 18});

  final FrontierInks inks;
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: CustomPaint(size: Size.square(size), painter: _FrontierCompassPainter(inks)),
      );
}

class _FrontierCompassPainter extends CustomPainter {
  const _FrontierCompassPainter(this.inks);

  final FrontierInks inks;

  void _point(Canvas canvas, Offset center, double angle, double length, double width, Color left, Color right) {
    final Offset tip = center + Offset(math.cos(angle), math.sin(angle)) * length;
    final Offset side = Offset(math.cos(angle + math.pi / 2), math.sin(angle + math.pi / 2)) * width;
    canvas.drawPath(Path()..addPolygon(<Offset>[center, tip, center - side], true), Paint()..color = left);
    canvas.drawPath(Path()..addPolygon(<Offset>[center, tip, center + side], true), Paint()..color = right);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final Offset center = size.center(Offset.zero);
    final double radius = size.shortestSide / 2;
    canvas.drawCircle(
      center,
      radius * 0.58,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9
        ..color = inks.ink.withValues(alpha: 0.6),
    );
    for (int i = 0; i < 4; i++) {
      _point(canvas, center, math.pi / 4 + i * math.pi / 2, radius * 0.55, radius * 0.16, inks.ink, inks.paper);
    }
    for (int i = 0; i < 4; i++) {
      final bool north = i == 0;
      _point(canvas, center, -math.pi / 2 + i * math.pi / 2, radius, radius * 0.24, north ? inks.accent : inks.ink,
          inks.paper);
    }
  }

  @override
  bool shouldRepaint(_FrontierCompassPainter oldDelegate) => inks != oldDelegate.inks;
}

/// A short alternating scale bar, as printed in a map legend.
class FrontierScaleBar extends StatelessWidget {
  const FrontierScaleBar({super.key, required this.inks});

  final FrontierInks inks;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: CustomPaint(size: const Size(44, 5), painter: _FrontierScaleBarPainter(inks)),
      );
}

class _FrontierScaleBarPainter extends CustomPainter {
  const _FrontierScaleBarPainter(this.inks);

  final FrontierInks inks;

  @override
  void paint(Canvas canvas, Size size) {
    final double segment = size.width / 4;
    for (int i = 0; i < 4; i++) {
      canvas.drawRect(
        Rect.fromLTWH(i * segment, 0, segment, size.height),
        Paint()..color = i.isEven ? inks.ink : inks.paper,
      );
    }
    canvas.drawRect(
      (Offset.zero & size).deflate(0.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = inks.ink,
    );
  }

  @override
  bool shouldRepaint(_FrontierScaleBarPainter oldDelegate) => inks != oldDelegate.inks;
}

/// Two parallel rules, the heavier one on top, as under a map title.
class FrontierDoubleRule extends StatelessWidget {
  const FrontierDoubleRule({super.key, required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          ColoredBox(color: color, child: const SizedBox(height: 1.5)),
          const SizedBox(height: 2),
          ColoredBox(color: color.withValues(alpha: color.a * 0.7), child: const SizedBox(height: 1)),
        ],
      );
}
