part of '../launcher_design_builder.dart';

BoxDecoration _folioOuterDecoration(Color surface) => BoxDecoration(
      color: surface,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: FolioTokens.inks.edge),
    );

/// The sidebar's search field: the query on one soft rounded fill.
class _FolioSearchBar extends StatelessWidget {
  const _FolioSearchBar(this.content);

  final _LauncherSearchBarContent content;

  @override
  Widget build(BuildContext context) {
    final FolioInks inks = FolioTokens.inks;
    final bool highContrast = MediaQuery.highContrastOf(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: highContrast ? Colors.transparent : inks.fill,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: highContrast ? inks.text : inks.fillEdge),
        ).withLauncherCorners(),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 3, 10, 3),
          child: Row(children: <Widget>[
            content.dragHandle,
            const SizedBox(width: 9),
            Expanded(child: _LauncherSearchField(content)),
            const SizedBox(width: 8),
            // Reserved so the query does not reflow when a search starts.
            SizedBox.square(
              dimension: 14,
              child: content.isSearching ? CircularProgressIndicator(strokeWidth: 1.6, color: inks.accentText) : null,
            ),
          ]),
        ),
      ),
    );
  }
}

/// A browser sidebar's "Search tabs" popover over a dot-matrix page: frosted
/// glass with the dot field rising from the lower right, the query in a soft
/// field, tab-like rows, and at the foot a status pill with the result count,
/// then the date and time.
class FolioLauncherFrame extends StatelessWidget {
  const FolioLauncherFrame({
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
    final FolioInks inks = FolioTokens.inks;
    return LauncherSurface(
      decoration: _folioOuterDecoration(inks.ground),
      // The outer decoration fills the ground; the glass adds lift and dots.
      child: FolioGlass(
        inks: inks,
        paintGround: false,
        halftoneReach: 0.55,
        child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
          searchChild,
          Flexible(fit: FlexFit.loose, child: child),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 2, 12, 9),
            child: Row(children: <Widget>[
              _FolioStatusPill(
                inks: inks,
                label: Globals.isLauncherPluginActive
                    ? 'Plugin'
                    : '$resultCount ${resultCount == 1 ? 'result' : 'results'}',
              ),
              DateTimeWidget(
                padding: const EdgeInsets.only(left: 10),
                style: launcherTextStyle(folioTextStyle(size: 11.5, color: inks.dim, tabular: true)),
              ),
              const SizedBox(width: 14),
              // Hints are listed by priority. Ones that do not fit wrap to a
              // second line, which the fixed height clips away.
              Expanded(
                child: SizedBox(
                  height: 18,
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 14,
                    runSpacing: 18,
                    clipBehavior: Clip.hardEdge,
                    children: <Widget>[
                      _hint(inks, '↵', 'Open'),
                      _hint(inks, 'Tab', 'Actions'),
                      _hint(inks, '↑↓', 'Navigate'),
                    ],
                  ),
                ),
              ),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _hint(FolioInks inks, String key, String label) => Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
        Text(key, style: FolioTokens.font(size: 11, color: inks.dim, weight: FontWeight.w600)),
        const SizedBox(width: 5),
        Text(label, style: FolioTokens.font(size: 11, color: inks.faint)),
      ]);
}

/// The sidebar's status pill, like "1 needs you", holding the result count.
class _FolioStatusPill extends StatelessWidget {
  const _FolioStatusPill({required this.inks, required this.label});

  final FolioInks inks;
  final String label;

  @override
  Widget build(BuildContext context) {
    final bool highContrast = MediaQuery.highContrastOf(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: highContrast ? Colors.transparent : inks.fill,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: highContrast ? inks.text : inks.fillEdge),
      ).withLauncherCorners(),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 3, 10, 3),
        child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
          ExcludeSemantics(
            child: SizedBox.square(
              dimension: 6,
              child: DecoratedBox(decoration: BoxDecoration(color: inks.accent, shape: BoxShape.circle)),
            ),
          ),
          const SizedBox(width: 7),
          Text(
            label,
            maxLines: 1,
            style: launcherTextStyle(
              folioTextStyle(size: 11.5, color: inks.dim, weight: FontWeight.w500, tabular: true),
            ),
          ),
        ]),
      ),
    );
  }
}
