import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../../models/classes/boxes/quick_menu_box.dart';
import '../../../models/globals.dart';
import '../../../models/settings.dart';
import '../../../models/util/theme_colors.dart';
import '../../../models/win32/win_utils.dart';
import '../../quickmenu_designs/design_backdrop_stable.dart';

Future<ui.FragmentProgram>? _agendaProgram;

Future<ui.FragmentProgram> _loadAgendaProgram() =>
    _agendaProgram ??= ui.FragmentProgram.fromAsset('resources/shaders/agenda.frag');

/// Inter, the clean widget voice. [tabular] keeps clock digits from shifting.
TextStyle agendaTextStyle({
  double size = 14,
  required Color color,
  FontWeight weight = FontWeight.w400,
  double spacing = 0,
  bool tabular = false,
  List<Shadow>? shadows,
}) =>
    GoogleFonts.inter(
      fontSize: size,
      color: color,
      fontWeight: weight,
      letterSpacing: spacing,
      height: 1.25,
      shadows: shadows,
      fontFeatures: tabular ? const <ui.FontFeature>[ui.FontFeature.tabularFigures()] : null,
    );

/// The Agenda palette: frosted glass washed from green-teal to slate, cards
/// a shade lighter, the accent glowing on the selected card, and a warm
/// counterpart (the accent turned 210 degrees) for the clock's seconds.
@immutable
class AgendaInks {
  const AgendaInks._({
    required this.dark,
    required this.ground,
    required this.text,
    required this.accent,
    required this.top,
    required this.bottom,
    required this.warm,
    required this.dim,
    required this.card,
    required this.cardBorder,
    required this.glow,
    required this.accentText,
    required this.today,
    required this.field,
    required this.fieldBorder,
    required this.hint,
    required this.border,
  });

  factory AgendaInks.resolve({required Color ground, required Color text, required Color accent}) {
    final Color opaque = ground.withValues(alpha: 1);
    final bool dark = ThemeData.estimateBrightnessForColor(opaque) == Brightness.dark;
    final HSLColor hue = HSLColor.fromColor(accent);
    final HSLColor base = HSLColor.fromColor(opaque);
    final Color greenTeal = hue.withHue((hue.hue - 18) % 360).withSaturation(0.45).withLightness(0.32).toColor();
    return AgendaInks._(
      dark: dark,
      ground: ground,
      text: text,
      accent: accent,
      top: dark ? Color.lerp(opaque, greenTeal, 0.55)! : Color.lerp(opaque, accent, 0.10)!,
      bottom: dark
          ? base.withHue((base.hue + 28) % 360).withLightness((base.lightness * 0.92).clamp(0.0, 1.0)).toColor()
          : Color.lerp(opaque, Colors.white, 0.35)!,
      warm: hue
          .withHue((hue.hue + 210) % 360)
          .withSaturation(hue.saturation < 0.75 ? 0.75 : hue.saturation)
          .withLightness(dark ? 0.60 : 0.50)
          .toColor(),
      dim: Color.alphaBlend(text.withValues(alpha: dark ? 0.62 : 0.66), opaque),
      card: dark ? Colors.white.withValues(alpha: 0.07) : Colors.white.withValues(alpha: 0.55),
      cardBorder: dark ? Colors.white.withValues(alpha: 0.06) : text.withValues(alpha: 0.08),
      glow: accent.withValues(alpha: dark ? 0.50 : 0.30),
      accentText: dark
          ? Color.lerp(accent, Colors.white, 0.35)!
          : hue.withLightness((hue.lightness * 0.75).clamp(0.0, 1.0)).toColor(),
      today: dark ? Color.lerp(accent, Colors.black, 0.55)! : Color.lerp(accent, Colors.white, 0.70)!,
      field: dark ? Colors.black.withValues(alpha: 0.22) : Colors.white.withValues(alpha: 0.70),
      fieldBorder: dark ? Colors.white.withValues(alpha: 0.10) : text.withValues(alpha: 0.12),
      hint: dark
          ? Color.lerp(accent, Colors.white, 0.25)!.withValues(alpha: 0.85)
          : hue.withLightness((hue.lightness * 0.8).clamp(0.0, 1.0)).toColor(),
      border: text.withValues(alpha: dark ? 0.10 : 0.12),
    );
  }

  final bool dark;
  final Color ground;
  final Color text;
  final Color accent;

  /// Glass wash, top to bottom.
  final Color top;
  final Color bottom;

  /// The clock's seconds.
  final Color warm;
  final Color dim;
  final Color card;
  final Color cardBorder;

  /// Accent light on the leading part of the selected card.
  final Color glow;

  /// Accent for text on cards, like the times of the next events.
  final Color accentText;

  /// Circle behind today in the week strip.
  final Color today;

  /// Input fields and the QuickMenu's status tray.
  final Color field;
  final Color fieldBorder;
  final Color hint;

  /// Panel outline.
  final Color border;

  /// Card fill with the selection's leading glow, as one gradient.
  LinearGradient cardFill({required bool selected}) => LinearGradient(
        colors: <Color>[selected ? Color.alphaBlend(glow, card) : card, card],
        stops: const <double>[0, 0.55],
      );

  @override
  bool operator ==(Object other) =>
      other is AgendaInks && other.ground == ground && other.text == text && other.accent == accent;

  @override
  int get hashCode => Object.hash(ground, text, accent);
}

/// Frosted glass: the green-teal to slate wash with acrylic grain, painted
/// once by a shader. It does not animate. High contrast keeps the plain
/// ground.
class AgendaGlass extends StatefulWidget {
  const AgendaGlass({
    super.key,
    required this.inks,
    required this.child,
    this.groundAlpha = 1,
    this.includeBackdrop = false,
    this.followPanelOpacity = false,
  });

  final AgendaInks inks;
  final Widget child;
  final double groundAlpha;
  final bool includeBackdrop;

  /// Apply the QuickMenu theme's panel opacity gradient to the glass.
  final bool followPanelOpacity;

  @override
  State<AgendaGlass> createState() => _AgendaGlassState();
}

class _AgendaGlassState extends State<AgendaGlass> {
  ui.FragmentShader? _shader;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final ui.FragmentShader shader = (await _loadAgendaProgram()).fragmentShader();
      if (!mounted) {
        shader.dispose();
        return;
      }
      setState(() => _shader = shader);
    } catch (error) {
      _agendaProgram = null;
      debugPrint('Agenda shader unavailable: $error');
    }
  }

  @override
  void dispose() {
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
    Widget glass = CustomPaint(
      painter: _AgendaPainter(
        shader: _shader,
        mode: 0,
        inks: widget.inks,
        groundAlpha: highContrast ? 1 : widget.groundAlpha.clamp(0.0, 1.0).toDouble(),
        highContrast: highContrast,
      ),
      size: Size.infinite,
    );
    final List<double> points = Design.panelOpacityPoints;
    if (widget.followPanelOpacity && !highContrast && points.length >= 4 && _panelFades(points)) {
      glass = ShaderMask(blendMode: BlendMode.dstIn, shaderCallback: _opacityShader, child: glass);
    }
    // Passthrough keeps a parent's minimum height on the child, so outlines
    // drawn by the child cover the same area as the glass.
    return Stack(
      fit: StackFit.passthrough,
      children: <Widget>[
        if (widget.includeBackdrop) const StableBackdrop(),
        Positioned.fill(child: IgnorePointer(child: RepaintBoundary(child: glass))),
        widget.child,
      ],
    );
  }
}

class _AgendaPainter extends CustomPainter {
  const _AgendaPainter({
    required this.shader,
    required this.mode,
    required this.inks,
    required this.groundAlpha,
    required this.highContrast,
  });

  final ui.FragmentShader? shader;

  /// 0 paints the glass, 1 the fallback header picture.
  final int mode;
  final AgendaInks inks;
  final double groundAlpha;
  final bool highContrast;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final Rect bounds = Offset.zero & size;
    final ui.FragmentShader? effect = shader;
    if (highContrast || effect == null) {
      final Paint paint = Paint();
      if (mode == 0) {
        paint.color = inks.ground.withValues(alpha: groundAlpha);
      } else {
        paint.shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[inks.warm, Color.lerp(inks.warm, Colors.black, 0.55)!],
        ).createShader(bounds);
      }
      canvas.drawRect(bounds, paint);
      return;
    }
    effect
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, mode.toDouble())
      ..setFloat(3, inks.dark ? 1 : 0);
    int slot = 4;
    for (final Color color in <Color>[inks.top, inks.bottom, inks.accent, inks.warm]) {
      effect
        ..setFloat(slot++, color.r)
        ..setFloat(slot++, color.g)
        ..setFloat(slot++, color.b);
    }
    effect.setFloat(slot, groundAlpha);
    canvas.drawRect(bounds, Paint()..shader = effect);
  }

  @override
  bool shouldRepaint(_AgendaPainter oldDelegate) =>
      shader != oldDelegate.shader ||
      mode != oldDelegate.mode ||
      inks != oldDelegate.inks ||
      groundAlpha != oldDelegate.groundAlpha ||
      highContrast != oldDelegate.highContrast;
}

/// Where the week strip goes in an [AgendaHeader].
enum AgendaWeekPlacement { none, below, inPicture }

/// The hero: the desktop wallpaper (or a warm autumn picture when there is
/// none) with a large clock, its seconds in the warm color, and the date. The
/// week strip, Monday first, sits under the picture or in a frosted pill on
/// it. The clock ticks once a second while the QuickMenu window is shown.
class AgendaHeader extends StatefulWidget {
  const AgendaHeader({
    super.key,
    required this.inks,
    this.height = 60,
    this.clockSize = 28,
    this.inline = false,
    this.week = AgendaWeekPlacement.below,
  });

  final AgendaInks inks;

  /// Height of the picture.
  final double height;
  final double clockSize;

  /// The date sits beside the clock instead of under it, for short headers.
  final bool inline;
  final AgendaWeekPlacement week;

  @override
  State<AgendaHeader> createState() => _AgendaHeaderState();
}

class _AgendaHeaderState extends State<AgendaHeader> with QuickMenuTriggers {
  static final DateFormat _date = DateFormat('EEEE, MMMM d');
  static final DateFormat _time = DateFormat('HH:mm');
  static final DateFormat _seconds = DateFormat(':ss');

  DateTime _now = DateTime.now();
  Timer? _timer;
  String _wallpaper = '';
  int _wallpaperStamp = 0;
  ui.FragmentShader? _fallback;

  @override
  void initState() {
    super.initState();
    QuickMenuFunctions.addListener(this);
    _readWallpaper();
    if (QuickMenuFunctions.isQuickMenuVisible) _start();
    _loadFallback();
  }

  Future<void> _loadFallback() async {
    try {
      final ui.FragmentShader shader = (await _loadAgendaProgram()).fragmentShader();
      if (!mounted) {
        shader.dispose();
        return;
      }
      setState(() => _fallback = shader);
    } catch (error) {
      debugPrint('Agenda header shader unavailable: $error');
    }
  }

  /// The desktop wallpaper, re-read each time the QuickMenu opens. A file
  /// changed in place is evicted from the image cache so the new picture shows.
  void _readWallpaper() {
    String path = '';
    int stamp = 0;
    if (Platform.isWindows) {
      try {
        path = WinUtils.getDesktopWallpaperPath();
        final File file = File(path);
        if (path.isEmpty || !file.existsSync()) {
          path = '';
        } else {
          stamp = file.lastModifiedSync().millisecondsSinceEpoch;
        }
      } catch (_) {
        path = '';
      }
    }
    //TODO: Implement multiplatform
    if (path.isNotEmpty && path == _wallpaper && stamp != _wallpaperStamp) {
      _picture(path).evict();
    }
    _wallpaper = path;
    _wallpaperStamp = stamp;
  }

  static ImageProvider<Object> _picture(String path) =>
      ResizeImage(FileImage(File(path)), width: 960, policy: ResizeImagePolicy.fit);

  @override
  void dispose() {
    _stop();
    QuickMenuFunctions.removeListener(this);
    _fallback?.dispose();
    super.dispose();
  }

  @override
  Future<void> onQuickMenuToggled(bool visible, QuickMenuPage type) async {
    if (!visible) {
      _stop();
      return;
    }
    _readWallpaper();
    if (mounted) setState(() => _now = DateTime.now());
    _start();
  }

  /// Ticks on the second boundary, so the seconds change with the system clock.
  void _start() {
    if (_timer != null) return;
    final DateTime now = DateTime.now();
    _timer = Timer(Duration(milliseconds: 1000 - now.millisecond), () {
      if (!mounted) return;
      setState(() => _now = DateTime.now());
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() => _now = DateTime.now());
      });
    });
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
  }

  Widget _buildPicture() {
    final Widget fallback = CustomPaint(
      painter: _AgendaPainter(
        shader: _fallback,
        mode: 1,
        inks: widget.inks,
        groundAlpha: 1,
        highContrast: MediaQuery.maybeHighContrastOf(context) ?? false,
      ),
      size: Size.infinite,
    );
    if (_wallpaper.isEmpty) return fallback;
    return Image(
      image: _picture(_wallpaper),
      fit: BoxFit.cover,
      gaplessPlayback: true,
      filterQuality: FilterQuality.medium,
      errorBuilder: (BuildContext context, Object error, StackTrace? stackTrace) => fallback,
    );
  }

  @override
  Widget build(BuildContext context) {
    final AgendaInks inks = widget.inks;
    final List<Shadow> lift = <Shadow>[Shadow(color: Colors.black.withValues(alpha: 0.35), blurRadius: 10)];
    final Widget time = Text.rich(
      TextSpan(children: <InlineSpan>[
        TextSpan(text: _time.format(_now)),
        TextSpan(
          text: _seconds.format(_now),
          style: TextStyle(color: inks.warm, fontSize: widget.clockSize * 0.62),
        ),
      ]),
      maxLines: 1,
      style: agendaTextStyle(
        size: widget.clockSize,
        color: Colors.white,
        weight: FontWeight.w300,
        spacing: -0.5,
        tabular: true,
        shadows: lift,
      ).copyWith(height: 1.0),
    );
    final Widget date = Text(
      _date.format(_now),
      maxLines: 1,
      style: agendaTextStyle(
        size: (widget.clockSize * 0.34).clamp(11.0, 14.0),
        color: Colors.white.withValues(alpha: 0.92),
        shadows: lift,
      ),
    );
    // Scales down rather than overflowing the short picture, for example
    // with enlarged text.
    final Widget clock = FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.bottomLeft,
      child: widget.inline
          ? Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: <Widget>[time, const SizedBox(width: 10), date],
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[time, const SizedBox(height: 3), date],
            ),
    );

    final Widget picture = SizedBox(
      height: widget.height,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          ExcludeSemantics(child: _buildPicture()),
          // Shade under the clock so it reads over any wallpaper.
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.bottomLeft,
                end: Alignment.topRight,
                colors: <Color>[
                  Colors.black.withValues(alpha: 0.50),
                  Colors.black.withValues(alpha: 0.16),
                  Colors.transparent,
                ],
                stops: const <double>[0, 0.55, 1],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 10, 7),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                Expanded(child: Align(alignment: Alignment.bottomLeft, child: clock)),
                if (widget.week == AgendaWeekPlacement.inPicture) _AgendaWeekPill(inks: inks, now: _now),
              ],
            ),
          ),
        ],
      ),
    );

    if (widget.week != AgendaWeekPlacement.below) return picture;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        picture,
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 2),
          child: AgendaWeek(inks: inks, now: _now),
        ),
      ],
    );
  }
}

/// The current week, Monday first, with today circled.
class AgendaWeek extends StatelessWidget {
  const AgendaWeek({super.key, required this.inks, required this.now, this.compact = false});

  static final DateFormat _letter = DateFormat('EEEEE');

  final AgendaInks inks;
  final DateTime now;

  /// Numbers only, for the pill on the picture.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final DateTime today = DateTime(now.year, now.month, now.day);
    final DateTime monday = today.subtract(Duration(days: today.weekday - DateTime.monday));
    final double circle = compact ? 22 : 30;
    return Row(
      mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
      children: <Widget>[
        for (int i = 0; i < 7; i++) _day(DateTime(monday.year, monday.month, monday.day + i), today, circle),
      ],
    );
  }

  Widget _day(DateTime day, DateTime today, double circle) {
    final bool isToday = day == today;
    final Color textColor = compact ? Colors.white : inks.text;
    final Widget label = Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (!compact)
          Text(
            _letter.format(day),
            style: agendaTextStyle(
              size: 10,
              color: isToday ? textColor : inks.dim,
              weight: isToday ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        Text(
          '${day.day}',
          style: agendaTextStyle(
            size: compact ? 11 : 13,
            color: compact && !isToday ? textColor.withValues(alpha: 0.85) : textColor,
            weight: isToday ? FontWeight.w700 : FontWeight.w500,
            tabular: true,
          ),
        ),
      ],
    );
    final Widget cell = SizedBox(
      width: circle,
      height: circle,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: isToday ? (compact ? inks.accent.withValues(alpha: 0.85) : inks.today) : Colors.transparent,
        ),
        // Letter and number fit the circle; enlarged text scales down.
        child: Center(child: FittedBox(fit: BoxFit.scaleDown, child: label)),
      ),
    );
    return compact
        ? Padding(padding: const EdgeInsets.symmetric(horizontal: 1), child: cell)
        : Expanded(child: Center(child: cell));
  }
}

/// The week on a frosted pill, for headers too short for a strip below.
/// Hidden when the picture is narrow.
class _AgendaWeekPill extends StatelessWidget {
  const _AgendaWeekPill({required this.inks, required this.now});

  final AgendaInks inks;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final double width = MediaQuery.maybeSizeOf(context)?.width ?? 0;
    if (width < 520) return const SizedBox.shrink();
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.28),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: AgendaWeek(inks: inks, now: now, compact: true),
      ),
    );
  }
}

/// A frosted card, for grouping shared QuickMenu bars like the event cards.
class AgendaCard extends StatelessWidget {
  const AgendaCard({super.key, required this.inks, required this.child, this.field = false, this.radius = 12});

  final AgendaInks inks;
  final Widget child;

  /// Darker, input-like fill for the tray at the foot.
  final bool field;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final bool highContrast = MediaQuery.maybeHighContrastOf(context) ?? false;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: highContrast ? Colors.transparent : (field ? inks.field : inks.card),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: highContrast ? inks.text : (field ? inks.fieldBorder : inks.cardBorder)),
      ),
      child: ClipRRect(borderRadius: BorderRadius.circular(radius), child: child),
    );
  }
}

/// Sentence case for section labels that arrive in capitals.
String agendaSentenceCase(String label) {
  if (label.isEmpty || label != label.toUpperCase() || label == label.toLowerCase()) return label;
  return label[0] + label.substring(1).toLowerCase();
}
