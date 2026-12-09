import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:window_manager/window_manager.dart';

import '../../../models/settings.dart';
import '../../../models/util/theme_colors.dart';
import '../../quickmenu_designs/design_backdrop_stable.dart';

/// Outline thickness of Sprite panels, and the size of their notched corners.
const double spriteOutline = 3;

/// Logical size of one sprite pixel, snapped to whole device pixels so the
/// grid stays crisp at fractional display scales.
double spriteCell(BuildContext context, {double logical = 3}) {
  final double ratio = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1;
  final double physical = (logical * ratio).roundToDouble().clamp(1.0, 32.0);
  return physical / ratio;
}

/// Small caps label voice (Silkscreen), for tags, headers, and key caps.
TextStyle spriteLabelStyle({double size = 8, required Color color, double spacing = 0.8}) =>
    GoogleFonts.silkscreen(fontSize: size, color: color, letterSpacing: spacing, height: 1.1);

/// The Sprite palette, derived from a ground, text, and accent color. Light
/// grounds use the text color as the outline ink; dark grounds sink the ground
/// toward black, so the outline is always the darkest tone, as in pixel art.
@immutable
class SpriteInks {
  const SpriteInks._({
    required this.dark,
    required this.ground,
    required this.text,
    required this.accent,
    required this.ink,
    required this.onInk,
    required this.lift,
    required this.shade,
    required this.drop,
    required this.well,
    required this.shelf,
    required this.selection,
    required this.accentLight,
    required this.accentShade,
    required this.onAccent,
    required this.spark,
    required this.dim,
    required this.rule,
  });

  factory SpriteInks.resolve({required Color ground, required Color text, required Color accent}) {
    final Color opaque = ground.withValues(alpha: 1);
    final bool dark = ThemeData.estimateBrightnessForColor(opaque) == Brightness.dark;
    final Color ink = dark ? Color.lerp(opaque, Colors.black, 0.62)! : Color.lerp(text, opaque, 0.06)!;
    final bool accentIsDark = ThemeData.estimateBrightnessForColor(accent) == Brightness.dark;
    return SpriteInks._(
      dark: dark,
      ground: ground,
      text: text,
      accent: accent,
      ink: ink,
      onInk: dark ? text : Color.lerp(opaque, Colors.white, 0.86)!,
      lift: Color.lerp(opaque, Colors.white, dark ? 0.12 : 0.30)!,
      shade: Color.lerp(opaque, ink, dark ? 0.55 : 0.20)!,
      drop: Color.lerp(opaque, ink, dark ? 0.85 : 0.32)!,
      well: dark ? Color.lerp(opaque, ink, 0.42)! : Color.lerp(opaque, Colors.white, 0.58)!,
      shelf: Color.lerp(opaque, ink, dark ? 0.30 : 0.10)!.withValues(alpha: dark ? 0.55 : 0.45),
      // The selected item is raised: a lighter card, tinted by the accent.
      selection: dark
          ? Color.alphaBlend(accent.withValues(alpha: 0.18), Color.lerp(opaque, Colors.white, 0.13)!)
          : Color.alphaBlend(accent.withValues(alpha: 0.12), Color.lerp(opaque, Colors.white, 0.62)!),
      accentLight: Color.lerp(accent, Colors.white, 0.40)!,
      accentShade: Color.lerp(accent, Colors.black, 0.32)!,
      onAccent: accentIsDark ? Colors.white : ink,
      spark: dark ? Color.lerp(text, accent, 0.35)! : Color.lerp(Colors.white, accent, 0.06)!,
      dim: Color.alphaBlend(text.withValues(alpha: dark ? 0.64 : 0.68), opaque),
      rule: text.withValues(alpha: dark ? 0.26 : 0.30),
    );
  }

  final bool dark;
  final Color ground;
  final Color text;
  final Color accent;

  /// Outlines and the darkest sprite tone.
  final Color ink;
  final Color onInk;

  /// Lit tone for checker tiles, dithered rim light, and the top-left bevel.
  final Color lift;

  /// Dithered rim shade and the bottom-right bevel.
  final Color shade;

  /// Hard, unblurred drop shadows.
  final Color drop;

  /// Inset boxes, such as the query field and key caps.
  final Color well;

  /// Translucent ledge under footers and the QuickMenu status area.
  final Color shelf;
  final Color selection;
  final Color accentLight;
  final Color accentShade;
  final Color onAccent;
  final Color spark;
  final Color dim;

  /// Dotted dividers.
  final Color rule;

  @override
  bool operator ==(Object other) =>
      other is SpriteInks && other.ground == ground && other.text == text && other.accent == accent;

  @override
  int get hashCode => Object.hash(ground, text, accent);
}

/// Pixel-art field: checkerboard ground, Bayer-dithered rim light and shade, a
/// dithered pool of light under the pointer, and a few stars that twinkle in
/// the rim at sprite frame rate (about six frames a second, not 60).
///
/// With [paintGround] off the field is translucent marks only, for frames
/// whose decoration already fills the ground. Motion stops when the window
/// is blurred or hidden, and under reduced motion or high contrast.
class SpriteSurface extends StatefulWidget {
  const SpriteSurface({
    super.key,
    required this.inks,
    required this.child,
    this.paintGround = true,
    this.surfaceOpacity = 1,
    this.includeBackdrop = false,
    this.followPanelOpacity = false,
  });

  final SpriteInks inks;
  final Widget child;
  final bool paintGround;
  final double surfaceOpacity;
  final bool includeBackdrop;

  /// Apply the QuickMenu theme's panel opacity gradient to the field.
  final bool followPanelOpacity;

  @override
  State<SpriteSurface> createState() => _SpriteSurfaceState();
}

class _SpriteSurfaceState extends State<SpriteSurface>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver, WindowListener {
  static Future<ui.FragmentProgram>? _program;
  ui.FragmentShader? _shader;
  final ValueNotifier<Offset?> _pointer = ValueNotifier<Offset?>(null);
  final ValueNotifier<int> _frame = ValueNotifier<int>(0);
  late final AnimationController _glow = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
  );
  Timer? _twinkle;
  double _cell = 3;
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
          await (_program ??= ui.FragmentProgram.fromAsset('resources/shaders/sprite.frag'));
      final ui.FragmentShader shader = program.fragmentShader();
      if (!mounted) {
        shader.dispose();
        return;
      }
      setState(() => _shader = shader);
    } catch (error) {
      _program = null;
      debugPrint('Sprite shader unavailable: $error');
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _cell = spriteCell(context);
    _motion = !(MediaQuery.maybeDisableAnimationsOf(context) ?? false) &&
        !(MediaQuery.maybeHighContrastOf(context) ?? false) &&
        TickerMode.valuesOf(context).enabled;
    _sync();
  }

  void _sync() {
    if (_motionAllowed) {
      _twinkle ??= Timer.periodic(const Duration(milliseconds: 160), (Timer timer) {
        // 1800 is a multiple of the shader's 18-frame star cycle.
        _frame.value = (_frame.value + 1) % 1800;
      });
      return;
    }
    _twinkle?.cancel();
    _twinkle = null;
    _glow.value = 0;
    _pointer.value = null;
  }

  void _hover(PointerEvent event) {
    if (!_motionAllowed) return;
    // Two-cell steps, so the pool moves like a sprite rather than gliding.
    final double step = _cell * 2;
    _pointer.value = Offset(
      (event.localPosition.dx / step).floorToDouble() * step + _cell,
      (event.localPosition.dy / step).floorToDouble() * step + _cell,
    );
    if (_glow.status != AnimationStatus.forward && _glow.value < 1) _glow.forward();
  }

  void _exit(PointerEvent event) {
    if (_glow.value > 0) _glow.reverse();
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
    _twinkle?.cancel();
    windowManager.removeListener(this);
    WidgetsBinding.instance.removeObserver(this);
    _glow.dispose();
    _pointer.dispose();
    _frame.dispose();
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
    Widget field = CustomPaint(
      painter: _SpritePainter(
        shader: _shader,
        inks: widget.inks,
        cell: _cell,
        pointer: _pointer,
        glow: _glow,
        frame: _frame,
        twinkle: _motion,
        groundAlpha: widget.paintGround ? opacity : 0,
        highContrast: highContrast,
      ),
      size: Size.infinite,
    );
    final List<double> points = Design.panelOpacityPoints;
    if (widget.followPanelOpacity && !highContrast && points.length >= 4 && _panelFades(points)) {
      field = ShaderMask(blendMode: BlendMode.dstIn, shaderCallback: _opacityShader, child: field);
    }

    return MouseRegion(
      hitTestBehavior: HitTestBehavior.translucent,
      onHover: _hover,
      onExit: _exit,
      // Passthrough keeps a parent's minimum height on the child, so frames
      // drawn by the child cover the same area as the field.
      child: Stack(
        fit: StackFit.passthrough,
        children: <Widget>[
          if (widget.includeBackdrop) const StableBackdrop(),
          Positioned.fill(child: IgnorePointer(child: RepaintBoundary(child: field))),
          RepaintBoundary(child: widget.child),
        ],
      ),
    );
  }
}

class _SpritePainter extends CustomPainter {
  _SpritePainter({
    required this.shader,
    required this.inks,
    required this.cell,
    required this.pointer,
    required this.glow,
    required this.frame,
    required this.twinkle,
    required this.groundAlpha,
    required this.highContrast,
  }) : super(repaint: Listenable.merge(<Listenable>[pointer, glow, frame]));

  final ui.FragmentShader? shader;
  final SpriteInks inks;
  final double cell;
  final ValueNotifier<Offset?> pointer;
  final Animation<double> glow;
  final ValueNotifier<int> frame;
  final bool twinkle;
  final double groundAlpha;
  final bool highContrast;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final Rect bounds = Offset.zero & size;
    if (highContrast) {
      if (groundAlpha > 0) canvas.drawRect(bounds, Paint()..color = inks.ground.withValues(alpha: groundAlpha));
      return;
    }
    final ui.FragmentShader? effect = shader;
    if (effect == null) {
      _paintFallback(canvas, size);
      return;
    }
    final Offset? spot = pointer.value;
    effect
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, cell)
      ..setFloat(3, spot?.dx ?? -10000)
      ..setFloat(4, spot?.dy ?? -10000)
      ..setFloat(5, spot == null ? 0 : glow.value)
      ..setFloat(6, frame.value.toDouble())
      ..setFloat(7, twinkle ? 1 : 0)
      ..setFloat(8, inks.dark ? 1 : 0);
    int slot = 9;
    for (final Color color in <Color>[inks.ground, inks.lift, inks.shade, inks.spark]) {
      effect
        ..setFloat(slot++, color.r)
        ..setFloat(slot++, color.g)
        ..setFloat(slot++, color.b);
    }
    effect.setFloat(slot, groundAlpha);
    canvas.drawRect(bounds, Paint()..shader = effect);
  }

  /// Static checkerboard while the shader loads or if it cannot compile.
  void _paintFallback(Canvas canvas, Size size) {
    if (groundAlpha > 0) {
      canvas.drawRect(Offset.zero & size, Paint()..color = inks.ground.withValues(alpha: groundAlpha));
    }
    final double tile = cell * 6;
    final Path lifted = Path();
    for (int row = 0; row * tile < size.height; row++) {
      for (int column = row.isOdd ? 0 : 1; column * tile < size.width; column += 2) {
        lifted.addRect(Rect.fromLTWH(column * tile, row * tile, tile, tile));
      }
    }
    canvas.drawPath(
      lifted,
      Paint()
        ..isAntiAlias = false
        ..color = inks.lift.withValues(alpha: inks.dark ? 0.34 : 0.22),
    );
  }

  @override
  bool shouldRepaint(_SpritePainter oldDelegate) =>
      shader != oldDelegate.shader ||
      inks != oldDelegate.inks ||
      cell != oldDelegate.cell ||
      pointer != oldDelegate.pointer ||
      glow != oldDelegate.glow ||
      frame != oldDelegate.frame ||
      twinkle != oldDelegate.twinkle ||
      groundAlpha != oldDelegate.groundAlpha ||
      highContrast != oldDelegate.highContrast;
}

/// Cuts one outline-sized square from each corner: the stepped corner of a
/// pixel-art box. Pair it with [SpriteFrame.notch] to close the outline.
class SpriteNotchClipper extends CustomClipper<Path> {
  const SpriteNotchClipper([this.notch = spriteOutline]);

  final double notch;

  @override
  Path getClip(Size size) {
    final double n = notch;
    final double w = size.width;
    final double h = size.height;
    return Path()
      ..moveTo(n, 0)
      ..lineTo(w - n, 0)
      ..lineTo(w - n, n)
      ..lineTo(w, n)
      ..lineTo(w, h - n)
      ..lineTo(w - n, h - n)
      ..lineTo(w - n, h)
      ..lineTo(n, h)
      ..lineTo(n, h - n)
      ..lineTo(0, h - n)
      ..lineTo(0, n)
      ..lineTo(n, n)
      ..close();
  }

  @override
  bool shouldReclip(SpriteNotchClipper oldClipper) => oldClipper.notch != notch;
}

/// Outline, bevel, and notched-corner pixels of a Sprite panel. Each part is
/// optional so a frame can paint its bevel under the content and its outline
/// over it. Never takes pointer events.
class SpriteFrame extends StatelessWidget {
  const SpriteFrame({
    super.key,
    required this.inks,
    this.outline = 0,
    this.notch = 0,
    this.bevel = 0,
    this.border,
  });

  final SpriteInks inks;

  /// Thickness of a square outline. Ignored when [border] is set.
  final double outline;

  /// Size of the ink pixel that closes each notched corner, painted just
  /// inside the outline. Zero for square or theme-shaped corners.
  final double notch;

  /// Width of the top-left light and bottom-right shade bands.
  final double bevel;

  /// Theme-shaped outline for rounded, squircle, or bevelled corners.
  final ShapeBorder? border;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: CustomPaint(
          painter: _SpriteFramePainter(
            inks: inks,
            outline: outline,
            notch: notch,
            bevel: bevel,
            border: border,
            highContrast: MediaQuery.maybeHighContrastOf(context) ?? false,
          ),
          size: Size.infinite,
        ),
      );
}

class _SpriteFramePainter extends CustomPainter {
  const _SpriteFramePainter({
    required this.inks,
    required this.outline,
    required this.notch,
    required this.bevel,
    required this.border,
    required this.highContrast,
  });

  final SpriteInks inks;
  final double outline;
  final double notch;
  final double bevel;
  final ShapeBorder? border;
  final bool highContrast;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final Paint paint = Paint()..isAntiAlias = false;
    final double o = border == null ? outline : 0;
    final Rect inner = Rect.fromLTRB(o, o, size.width - o, size.height - o);

    if (bevel > 0 && !highContrast && inner.width > bevel * 3 && inner.height > bevel * 3) {
      final double b = bevel;
      paint.color = inks.lift.withValues(alpha: inks.dark ? 0.85 : 0.9);
      canvas.drawRect(Rect.fromLTRB(inner.left, inner.top, inner.right - b, inner.top + b), paint);
      canvas.drawRect(Rect.fromLTRB(inner.left, inner.top + b, inner.left + b, inner.bottom - b), paint);
      paint.color = inks.shade.withValues(alpha: 0.9);
      canvas.drawRect(Rect.fromLTRB(inner.left + b, inner.bottom - b, inner.right, inner.bottom), paint);
      canvas.drawRect(Rect.fromLTRB(inner.right - b, inner.top + b, inner.right, inner.bottom - b), paint);
    }

    if (border != null) {
      border!.paint(canvas, Offset.zero & size);
      return;
    }

    paint.color = inks.ink;
    if (o > 0) {
      // Bands stop short of the corners; the notch clip removes the rest.
      final double n = notch > 0 ? o : 0;
      canvas.drawRect(Rect.fromLTRB(n, 0, size.width - n, o), paint);
      canvas.drawRect(Rect.fromLTRB(n, size.height - o, size.width - n, size.height), paint);
      canvas.drawRect(Rect.fromLTRB(0, n, o, size.height - n), paint);
      canvas.drawRect(Rect.fromLTRB(size.width - o, n, size.width, size.height - n), paint);
    }
    if (notch > 0) {
      final double n = notch;
      canvas.drawRect(Rect.fromLTWH(inner.left, inner.top, n, n), paint);
      canvas.drawRect(Rect.fromLTWH(inner.right - n, inner.top, n, n), paint);
      canvas.drawRect(Rect.fromLTWH(inner.left, inner.bottom - n, n, n), paint);
      canvas.drawRect(Rect.fromLTWH(inner.right - n, inner.bottom - n, n, n), paint);
    }
  }

  @override
  bool shouldRepaint(_SpriteFramePainter oldDelegate) =>
      inks != oldDelegate.inks ||
      outline != oldDelegate.outline ||
      notch != oldDelegate.notch ||
      bevel != oldDelegate.bevel ||
      border != oldDelegate.border ||
      highContrast != oldDelegate.highContrast;
}

/// Bitmaps for [SpriteGlyph]. `o` is the outline ink, `a` the accent, `l` and
/// `s` its light and shade, `x` a single foreground color; `.` is empty.
abstract final class SpriteGlyphs {
  /// RPG menu cursor.
  static const List<String> cursor = <String>[
    'oo...',
    'oao..',
    'oaao.',
    'oaaao',
    'oaao.',
    'oao..',
    'oo...',
  ];

  /// A coin turning on its edge, four frames.
  static const List<List<String>> coin = <List<String>>[
    <String>[
      '..ooo..',
      '.olaao.',
      'olaaaso',
      'olaaaso',
      'olaaaso',
      'olaaaso',
      '.oasso.',
      '..ooo..',
    ],
    <String>[
      '..ooo..',
      '.olaso.',
      '.olaso.',
      '.olaso.',
      '.olaso.',
      '.olaso.',
      '.olaso.',
      '..ooo..',
    ],
    <String>[
      '...o...',
      '..oao..',
      '..oao..',
      '..oao..',
      '..oao..',
      '..oao..',
      '..oao..',
      '...o...',
    ],
    <String>[
      '..ooo..',
      '.osalo.',
      '.osalo.',
      '.osalo.',
      '.osalo.',
      '.osalo.',
      '.osalo.',
      '..ooo..',
    ],
  ];

  static const List<String> enter = <String>[
    '......x',
    '......x',
    '..x...x',
    '.xxxxxx',
    '..x....',
  ];

  static const List<String> upDown = <String>[
    '.x...x.',
    'xxx..x.',
    '.x...x.',
    '.x..xxx',
    '.x...x.',
  ];
}

/// Paints a small bitmap on the pixel grid without anti-aliasing.
class SpriteGlyph extends StatelessWidget {
  const SpriteGlyph(this.rows, {super.key, required this.colors, this.pixel = 2});

  final List<String> rows;
  final Map<String, Color> colors;
  final double pixel;

  @override
  Widget build(BuildContext context) {
    final double cell = spriteCell(context, logical: pixel);
    return ExcludeSemantics(
      child: CustomPaint(
        size: Size(rows.first.length * cell, rows.length * cell),
        painter: _SpriteGlyphPainter(rows: rows, colors: colors, cell: cell),
      ),
    );
  }
}

class _SpriteGlyphPainter extends CustomPainter {
  const _SpriteGlyphPainter({required this.rows, required this.colors, required this.cell});

  final List<String> rows;
  final Map<String, Color> colors;
  final double cell;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint paint = Paint()..isAntiAlias = false;
    for (int y = 0; y < rows.length; y++) {
      final String row = rows[y];
      for (int x = 0; x < row.length; x++) {
        final Color? color = colors[row[x]];
        if (color == null) continue;
        paint.color = color;
        canvas.drawRect(Rect.fromLTWH(x * cell, y * cell, cell, cell), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_SpriteGlyphPainter oldDelegate) =>
      !identical(rows, oldDelegate.rows) || !mapEquals(colors, oldDelegate.colors) || cell != oldDelegate.cell;
}

/// Steps through [frames] at a sprite frame rate on a plain timer, so only
/// this small widget rebuilds. Rests on frame 0 under reduced motion, in a
/// disabled ticker scope, or while the window is blurred or hidden.
class SpriteTicker extends StatefulWidget {
  const SpriteTicker({super.key, required this.frames, required this.interval, required this.builder});

  final int frames;
  final Duration interval;
  final Widget Function(BuildContext context, int frame) builder;

  @override
  State<SpriteTicker> createState() => _SpriteTickerState();
}

class _SpriteTickerState extends State<SpriteTicker> with WidgetsBindingObserver, WindowListener {
  Timer? _timer;
  int _frame = 0;
  bool _motion = false;
  bool _focused = true;
  bool _resumed = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    windowManager.addListener(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motion = !(MediaQuery.maybeDisableAnimationsOf(context) ?? false) && TickerMode.valuesOf(context).enabled;
    // A build follows, so the rest frame needs no extra setState here.
    _sync(rebuild: false);
  }

  @override
  void didUpdateWidget(SpriteTicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.interval != widget.interval) {
      _timer?.cancel();
      _timer = null;
      _sync(rebuild: false);
    }
  }

  void _sync({bool rebuild = true}) {
    if (_motion && _focused && _resumed && widget.frames > 1) {
      _timer ??= Timer.periodic(widget.interval, (Timer timer) {
        if (mounted) setState(() => _frame = (_frame + 1) % widget.frames);
      });
      return;
    }
    _timer?.cancel();
    _timer = null;
    if (_frame == 0) return;
    if (rebuild && mounted) {
      setState(() => _frame = 0);
    } else {
      _frame = 0;
    }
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
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _resumed = state == AppLifecycleState.resumed;
    _sync();
  }

  @override
  void dispose() {
    _timer?.cancel();
    windowManager.removeListener(this);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, widget.frames > 0 ? _frame % widget.frames : 0);
}

/// Coin spinner shown while a search runs.
class SpriteCoin extends StatelessWidget {
  const SpriteCoin({super.key, required this.inks, this.pixel = 2});

  final SpriteInks inks;
  final double pixel;

  @override
  Widget build(BuildContext context) {
    final Map<String, Color> colors = <String, Color>{
      'o': inks.ink,
      'a': inks.accent,
      'l': inks.accentLight,
      's': inks.accentShade,
    };
    return SpriteTicker(
      frames: SpriteGlyphs.coin.length,
      interval: const Duration(milliseconds: 130),
      builder: (BuildContext context, int frame) => SpriteGlyph(SpriteGlyphs.coin[frame], colors: colors, pixel: pixel),
    );
  }
}

/// Menu cursor that bobs one sprite pixel, like a selection hand in an RPG.
class SpriteMenuCursor extends StatelessWidget {
  const SpriteMenuCursor({super.key, required this.inks, this.pixel = 2});

  final SpriteInks inks;
  final double pixel;

  @override
  Widget build(BuildContext context) {
    final Map<String, Color> colors = <String, Color>{'o': inks.ink, 'a': inks.accent};
    return SpriteTicker(
      frames: 2,
      interval: const Duration(milliseconds: 420),
      builder: (BuildContext context, int frame) => Transform.translate(
        offset: Offset(frame * pixel, 0),
        child: SpriteGlyph(SpriteGlyphs.cursor, colors: colors, pixel: pixel),
      ),
    );
  }
}

/// A dotted rule on the pixel grid.
class SpriteDivider extends StatelessWidget {
  const SpriteDivider({super.key, required this.color, this.pixel = 2});

  final Color color;
  final double pixel;

  @override
  Widget build(BuildContext context) {
    final double cell = spriteCell(context, logical: pixel);
    return SizedBox(
      height: cell,
      width: double.infinity,
      child: CustomPaint(painter: _SpriteDividerPainter(color: color, cell: cell)),
    );
  }
}

class _SpriteDividerPainter extends CustomPainter {
  const _SpriteDividerPainter({required this.color, required this.cell});

  final Color color;
  final double cell;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint paint = Paint()
      ..isAntiAlias = false
      ..color = color;
    for (double x = 0; x + cell <= size.width; x += cell * 2) {
      canvas.drawRect(Rect.fromLTWH(x, 0, cell, size.height), paint);
    }
  }

  @override
  bool shouldRepaint(_SpriteDividerPainter oldDelegate) => color != oldDelegate.color || cell != oldDelegate.cell;
}

/// An ink label tag, the kind pinned to the corner of a game screen.
class SpriteTag extends StatelessWidget {
  const SpriteTag({super.key, required this.label, required this.fill, required this.style});

  final String label;
  final Color fill;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(color: fill),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(5, 3, 4, 3),
          child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false, style: style),
        ),
      );
}
