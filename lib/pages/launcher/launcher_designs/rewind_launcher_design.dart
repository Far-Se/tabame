part of '../launcher_design_builder.dart';

BoxDecoration _rewindOuterDecoration(Color surface) => BoxDecoration(
      color: surface,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: RewindTokens.inks.border),
    );

/// The query sits on the screen like an on-screen display, underlined by
/// sunset stripes that fade off to the right.
class _RewindSearchBar extends StatelessWidget {
  const _RewindSearchBar(this.content);

  final _LauncherSearchBarContent content;

  @override
  Widget build(BuildContext context) {
    final RewindInks inks = RewindTokens.inks;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 2),
      child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
        Row(children: <Widget>[
          Container(
            width: 32,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: inks.selection,
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: inks.accent.withValues(alpha: 0.4)),
            ).withLauncherCorners(),
            child: content.dragHandle,
          ),
          const SizedBox(width: 12),
          Expanded(child: _LauncherSearchField(content)),
          const SizedBox(width: 8),
          // Reserved so the query does not reflow when a search starts.
          SizedBox.square(dimension: 20, child: content.isSearching ? RewindReel(inks: inks) : null),
        ]),
        const SizedBox(height: 10),
        RewindStripes(colors: inks.stripes, band: 1.5, fade: true),
      ]),
    );
  }
}

/// A late-night CRT: the dusk screen sits behind the results and the glass
/// over everything, with a darker glass legend at the foot.
class RewindLauncherFrame extends StatelessWidget {
  const RewindLauncherFrame({super.key, required this.child, required this.resultCount});

  final Widget child;
  final int resultCount;

  @override
  Widget build(BuildContext context) {
    final RewindInks inks = RewindTokens.inks;
    return LauncherSurface(
      decoration: _rewindOuterDecoration(inks.ground),
      child: RewindScreen(
        inks: inks,
        paintGround: false,
        radius: Design.borderRadius,
        child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
          Flexible(fit: FlexFit.loose, child: child),
          _RewindLegend(inks: inks, resultCount: resultCount),
        ]),
      ),
    );
  }
}

class _RewindLegend extends StatelessWidget {
  const _RewindLegend({required this.inks, required this.resultCount});

  final RewindInks inks;
  final int resultCount;

  @override
  Widget build(BuildContext context) {
    final bool highContrast = MediaQuery.highContrastOf(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 7, 14, 9),
      decoration: BoxDecoration(
        color: highContrast ? null : inks.ledge,
        border: Border(top: BorderSide(color: highContrast ? inks.text : inks.border)),
      ),
      child: Row(children: <Widget>[
        SizedBox(width: 14, height: 8, child: RewindStripes(colors: inks.stripes, band: 2)),
        const SizedBox(width: 8),
        Text(
          Globals.isLauncherPluginActive ? 'PLUGIN' : '$resultCount ${resultCount == 1 ? 'RESULT' : 'RESULTS'}',
          style: RewindTokens.label(color: inks.text),
        ),
        // The labels' display face is only set in capitals, so the time, in
        // mixed case, uses the body font.
        DateTimeWidget(
          padding: const EdgeInsets.only(left: 14),
          style: RewindTokens.font(size: 11, color: inks.dim, spacing: 0.5)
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
                _hint(Icon(Icons.keyboard_return_rounded, size: 12, color: inks.text), 'OPEN'),
                _hint(Text('TAB', style: RewindTokens.font(size: 10, weight: FontWeight.w700)), 'ACTIONS'),
                _hint(Icon(Icons.swap_vert_rounded, size: 13, color: inks.text), 'MOVE'),
              ],
            ),
          ),
        ),
      ]),
    );
  }

  Widget _hint(Widget key, String label) => Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
        Container(
          constraints: const BoxConstraints(minWidth: 20, minHeight: 17),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 5),
          decoration: BoxDecoration(
            color: inks.keyFill,
            borderRadius: BorderRadius.circular(5),
            border: Border.all(color: inks.border),
          ).withLauncherCorners(),
          child: key,
        ),
        const SizedBox(width: 6),
        Text(label, style: RewindTokens.label(size: 11)),
      ]);
}
