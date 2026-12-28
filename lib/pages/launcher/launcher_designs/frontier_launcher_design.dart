part of '../launcher_design_builder.dart';

BoxDecoration _frontierOuterDecoration(Color surface) => BoxDecoration(
      color: surface,
      borderRadius: BorderRadius.zero,
      border: Border.all(color: FrontierTokens.inks.ink, width: 1.5),
    );

/// The query is the map title, underlined by a double rule. The compass
/// medallion holds the drag handle and is where trails start.
class _FrontierSearchBar extends StatelessWidget {
  const _FrontierSearchBar(this.content);

  final _LauncherSearchBarContent content;

  @override
  Widget build(BuildContext context) {
    final FrontierInks inks = FrontierTokens.inks;
    final bool highContrast = MediaQuery.highContrastOf(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 13, 16, 6),
      child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
        Row(children: <Widget>[
          FrontierOrigin(
            child: Container(
              width: 32,
              height: 32,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: inks.ground,
                shape: BoxShape.circle,
                border: Border.all(color: inks.ink.withValues(alpha: highContrast ? 1 : 0.7), width: 1.5),
              ),
              child: content.dragHandle,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(child: _LauncherSearchField(content)),
          const SizedBox(width: 8),
          // Reserved so the query does not reflow when a search starts.
          SizedBox.square(dimension: 18, child: content.isSearching ? const _FrontierSurvey() : null),
        ]),
        const SizedBox(height: 7),
        FrontierDoubleRule(color: inks.ink.withValues(alpha: highContrast ? 1 : 0.55)),
      ]),
    );
  }
}

/// A dashed survey ring turning while a search runs.
class _FrontierSurvey extends StatefulWidget {
  const _FrontierSurvey();

  @override
  State<_FrontierSurvey> createState() => _FrontierSurveyState();
}

class _FrontierSurveyState extends State<_FrontierSurvey> with SingleTickerProviderStateMixin {
  late final AnimationController _turn = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncRepeatingAnimation(_turn, context);
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: CustomPaint(
          painter: _FrontierSurveyPainter(turn: _turn, ring: FrontierTokens.inks.ink, mark: FrontierTokens.accent),
        ),
      );
}

class _FrontierSurveyPainter extends CustomPainter {
  _FrontierSurveyPainter({required this.turn, required this.ring, required this.mark}) : super(repaint: turn);

  final Animation<double> turn;
  final Color ring;
  final Color mark;

  @override
  void paint(Canvas canvas, Size size) {
    final Offset center = size.center(Offset.zero);
    final double radius = size.shortestSide * 0.42;
    final Paint dash = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = ring;
    const int dashes = 8;
    for (int i = 0; i < dashes; i++) {
      final double start = turn.value * math.pi * 2 + i * math.pi * 2 / dashes;
      canvas.drawArc(Rect.fromCircle(center: center, radius: radius), start, math.pi / dashes, false, dash);
    }
    canvas.drawCircle(center, 2, Paint()..color = mark);
  }

  @override
  bool shouldRepaint(_FrontierSurveyPainter oldDelegate) =>
      turn != oldDelegate.turn || ring != oldDelegate.ring || mark != oldDelegate.mark;
}

/// A survey sheet: the selected result is the waypoint, a dashed trail runs to
/// it from the compass, and the map pans to that result's spot. A legend at
/// the foot carries the count, a scale bar, the date and time, and the keys.
class FrontierLauncherFrame extends StatelessWidget {
  const FrontierLauncherFrame({
    super.key,
    required this.searchChild,
    required this.resultCount,
    required this.child,
  });

  final Widget searchChild;
  final int resultCount;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final FrontierInks inks = FrontierTokens.inks;
    // The decoration draws the outer rule with the theme's corners. The survey
    // bar band only fits a square sheet.
    final bool square = Design.borderRadius < 0.5;
    return LauncherSurface(
      decoration: _frontierOuterDecoration(inks.ground),
      child: FrontierMap(
        inks: inks,
        paintGround: false,
        routes: true,
        child: Stack(children: <Widget>[
          Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
            searchChild,
            Flexible(fit: FlexFit.loose, child: child),
            _FrontierLegend(inks: inks, resultCount: resultCount),
          ]),
          if (square) Positioned.fill(child: FrontierNeatline(inks: inks, outerRule: false)),
        ]),
      ),
    );
  }
}

class _FrontierLegend extends StatelessWidget {
  const _FrontierLegend({required this.inks, required this.resultCount});

  final FrontierInks inks;
  final int resultCount;

  @override
  Widget build(BuildContext context) {
    final bool highContrast = MediaQuery.highContrastOf(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 9),
      decoration: BoxDecoration(
        color: highContrast ? null : inks.ledge,
        border: Border(top: BorderSide(color: inks.ink.withValues(alpha: highContrast ? 1 : 0.5))),
      ),
      child: Row(children: <Widget>[
        Text(
          Globals.isLauncherPluginActive ? 'PLUGIN' : '$resultCount ${resultCount == 1 ? 'RESULT' : 'RESULTS'}',
          style: FrontierTokens.label(color: inks.text, spacing: 1.8),
        ),
        const SizedBox(width: 12),
        FrontierScaleBar(inks: inks),
        // In italic beside the scale bar, like the survey date on a map.
        DateTimeWidget(
          padding: const EdgeInsets.only(left: 12),
          style: FrontierTokens.font(size: 11, color: inks.dim, weight: FontWeight.w400, italic: true)
              .copyWith(fontFeatures: const <FontFeature>[FontFeature.tabularFigures()]),
        ),
        const SizedBox(width: 16),
        // Hints are listed by priority. Ones that do not fit wrap to a second
        // line, which the fixed height clips away.
        Expanded(
          child: SizedBox(
            height: 20,
            child: Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 14,
              runSpacing: 20,
              clipBehavior: Clip.hardEdge,
              children: <Widget>[
                _hint(Icon(Icons.keyboard_return_rounded, size: 11, color: inks.text), 'OPEN'),
                _hint(Text('TAB', style: FrontierTokens.font(size: 9, weight: FontWeight.w700)), 'ACTIONS'),
                _hint(Icon(Icons.swap_vert_rounded, size: 12, color: inks.text), 'NAVIGATE'),
              ],
            ),
          ),
        ),
      ]),
    );
  }

  /// Key cap and caption, as in a map's control legend.
  Widget _hint(Widget key, String label) => Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
        Container(
          constraints: const BoxConstraints(minWidth: 18, minHeight: 16),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          decoration: BoxDecoration(
            color: inks.keyFill,
            borderRadius: BorderRadius.circular(2),
            border: Border.all(color: inks.ink.withValues(alpha: 0.6)),
          ).withLauncherCorners(),
          child: key,
        ),
        const SizedBox(width: 6),
        Text(label, style: FrontierTokens.label(size: 10, spacing: 1.6)),
      ]);
}
