part of '../launcher_design_builder.dart';

BoxDecoration _explorerOuterDecoration(Color surface) => BoxDecoration(
      color: surface,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: ExplorerTokens.inks.edge),
    );

/// The address bar: a capsule on the frame, with a path separator between the
/// glyph and the query.
class _ExplorerSearchBar extends StatelessWidget {
  const _ExplorerSearchBar(this.content);

  final _LauncherSearchBarContent content;

  @override
  Widget build(BuildContext context) {
    final ExplorerInks inks = ExplorerTokens.inks;
    return Padding(
      padding: const EdgeInsets.all(8),
      child: ExplorerPanel(
        inks: inks,
        shape: (BorderSide side) => LauncherCorners.shape(
          BorderRadius.circular(ExplorerRadii.addressBar(Design.borderRadius)),
          side: side,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 2, 12, 2),
          child: Row(children: <Widget>[
            content.dragHandle,
            const SizedBox(width: 6),
            ExcludeSemantics(child: Icon(Icons.chevron_right_rounded, size: 16, color: inks.faint)),
            const SizedBox(width: 6),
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

/// A file manager window: the address bar on a dark frame, and one raised
/// panel holding the results as a details list with a status strip at its
/// foot.
class ExplorerLauncherFrame extends StatelessWidget {
  const ExplorerLauncherFrame({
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
    final ExplorerInks inks = ExplorerTokens.inks;
    return LauncherSurface(
      decoration: _explorerOuterDecoration(inks.ground),
      child: Stack(
        fit: StackFit.passthrough,
        children: <Widget>[
          if (Design.hasBackdrop) const StableBackdrop(),
          Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
            searchChild,
            Flexible(
              fit: FlexFit.loose,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                child: ExplorerPanel(
                  inks: inks,
                  shape: (BorderSide side) => LauncherCorners.shape(
                    BorderRadius.circular(ExplorerRadii.panel(Design.borderRadius)),
                    side: side,
                  ),
                  child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
                    Flexible(fit: FlexFit.loose, child: child),
                    ExplorerRule(inks: inks),
                    _ExplorerStatusStrip(inks: inks, resultCount: resultCount),
                  ]),
                ),
              ),
            ),
          ]),
        ],
      ),
    );
  }
}

/// "80 items" and the date and time, with the launcher's keys on the right.
class _ExplorerStatusStrip extends StatelessWidget {
  const _ExplorerStatusStrip({required this.inks, required this.resultCount});

  final ExplorerInks inks;
  final int resultCount;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 14, 7),
        child: Row(children: <Widget>[
          Text(
            Globals.isLauncherPluginActive ? 'Plugin' : '$resultCount ${resultCount == 1 ? 'item' : 'items'}',
            maxLines: 1,
            style: launcherTextStyle(explorerTextStyle(size: 11.5, color: inks.dim, tabular: true)),
          ),
          // Another status bar item, set like the count.
          DateTimeWidget(
            padding: const EdgeInsets.only(left: 16),
            style: launcherTextStyle(explorerTextStyle(size: 11.5, color: inks.dim, tabular: true)),
          ),
          const SizedBox(width: 14),
          // Hints are listed by priority. Ones that do not fit wrap to a
          // second line, which the fixed height clips away.
          Expanded(
            child: SizedBox(
              height: 16,
              child: Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 14,
                runSpacing: 18,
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
        Text(key, style: ExplorerTokens.font(size: 11, color: inks.dim)),
        const SizedBox(width: 5),
        Text(label, style: ExplorerTokens.font(size: 11, color: inks.faint)),
      ]);
}
