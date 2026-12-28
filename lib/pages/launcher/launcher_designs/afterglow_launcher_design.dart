part of '../launcher_design_builder.dart';

BoxDecoration _afterglowOuterDecoration(Color surface) => BoxDecoration(
      color: surface,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: AfterglowTokens.inks.edge),
    );

/// The one glowing bar: the accent runs along its edge and spills below it.
class _AfterglowSearchBar extends StatelessWidget {
  const _AfterglowSearchBar(this.content);

  final _LauncherSearchBarContent content;

  @override
  Widget build(BuildContext context) {
    final AfterglowInks inks = AfterglowTokens.inks;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
      child: AfterglowPanel(
        inks: inks,
        glows: true,
        shape: LauncherCorners.shape(BorderRadius.circular(AfterglowRadii.panel(Design.borderRadius))),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 5, 14, 5),
          child: Row(children: <Widget>[
            content.dragHandle,
            const SizedBox(width: 12),
            Expanded(child: _LauncherSearchField(content)),
            const SizedBox(width: 8),
            // Reserved so the query does not reflow when a search starts.
            SizedBox.square(
              dimension: 14,
              child: content.isSearching ? CircularProgressIndicator(strokeWidth: 1.6, color: inks.accent) : null,
            ),
          ]),
        ),
      ),
    );
  }
}

/// Black glass in a dark room: warm light from the top right corner, the
/// glowing search bar, then the results straight on the ground.
class AfterglowLauncherFrame extends StatelessWidget {
  const AfterglowLauncherFrame({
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
    final AfterglowInks inks = AfterglowTokens.inks;
    final bool highContrast = MediaQuery.maybeHighContrastOf(context) ?? false;
    return LauncherSurface(
      decoration: _afterglowOuterDecoration(inks.ground),
      child: Stack(
        fit: StackFit.passthrough,
        children: <Widget>[
          if (Design.hasBackdrop) const StableBackdrop(),
          if (!highContrast)
            Positioned.fill(
              child: IgnorePointer(child: RepaintBoundary(child: CustomPaint(painter: AfterglowLight(inks)))),
            ),
          Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
            searchChild,
            Flexible(fit: FlexFit.loose, child: child),
            _AfterglowFooter(inks: inks, resultCount: resultCount),
          ]),
        ],
      ),
    );
  }
}

/// The result count and the date and time, with the launcher's keys on the
/// right.
class _AfterglowFooter extends StatelessWidget {
  const _AfterglowFooter({required this.inks, required this.resultCount});

  final AfterglowInks inks;
  final int resultCount;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 6, 14, 12),
        child: Row(children: <Widget>[
          Text(
            Globals.isLauncherPluginActive ? 'Plugin' : '$resultCount ${resultCount == 1 ? 'result' : 'results'}',
            maxLines: 1,
            style: launcherTextStyle(afterglowTextStyle(size: 11.5, color: inks.dim, tabular: true)),
          ),
          DateTimeWidget(
            padding: const EdgeInsets.only(left: 14),
            style: launcherTextStyle(afterglowTextStyle(size: 11.5, color: inks.dim, tabular: true)),
          ),
          const SizedBox(width: 14),
          // Hints are listed by priority. Ones that do not fit wrap to a
          // second line, which the fixed height clips away.
          Expanded(
            child: SizedBox(
              height: 20,
              child: Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 20,
                clipBehavior: Clip.hardEdge,
                children: <Widget>[
                  _hint('↵', 'Open'),
                  _hint('Tab', 'Actions'),
                  _hint('↑↓', 'Navigate'),
                ],
              ),
            ),
          ),
        ]),
      );

  Widget _hint(String key, String label) => Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
        Container(
          height: 20,
          constraints: const BoxConstraints(minWidth: 22),
          padding: const EdgeInsets.symmetric(horizontal: 6),
          alignment: Alignment.center,
          decoration: ShapeDecoration(
            color: inks.well,
            shape: LauncherCorners.shape(BorderRadius.circular(6), side: BorderSide(color: inks.edge)),
          ),
          child: Text(key, style: AfterglowTokens.font(size: 10, color: inks.dim)),
        ),
        const SizedBox(width: 6),
        Text(label, style: AfterglowTokens.font(size: 11, color: inks.faint)),
      ]);
}
