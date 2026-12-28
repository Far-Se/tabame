part of '../launcher_design_builder.dart';

BoxDecoration _agendaOuterDecoration(Color surface) => BoxDecoration(
      color: surface,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: AgendaTokens.inks.border),
    );

/// The query sits in a rounded, input-like field, as in "Add an event".
class _AgendaSearchBar extends StatelessWidget {
  const _AgendaSearchBar(this.content);

  final _LauncherSearchBarContent content;

  @override
  Widget build(BuildContext context) {
    final AgendaInks inks = AgendaTokens.inks;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 4),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: inks.field,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: inks.fieldBorder),
        ).withLauncherCorners(),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 5, 12, 5),
          child: Row(children: <Widget>[
            content.dragHandle,
            const SizedBox(width: 10),
            Expanded(child: _LauncherSearchField(content)),
            const SizedBox(width: 8),
            // Reserved so the query does not reflow when a search starts.
            SizedBox.square(
              dimension: 16,
              child: content.isSearching ? CircularProgressIndicator(strokeWidth: 2, color: inks.accent) : null,
            ),
          ]),
        ),
      ),
    );
  }
}

/// A calendar widget: the desktop wallpaper with the clock and the week, then
/// frosted glass with the query field and result cards, and the date and time
/// at the foot.
class AgendaLauncherFrame extends StatelessWidget {
  const AgendaLauncherFrame({super.key, required this.searchChild, required this.child});

  final Widget searchChild;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final AgendaInks inks = AgendaTokens.inks;
    return LauncherSurface(
      decoration: _agendaOuterDecoration(inks.ground),
      child: AgendaGlass(
        inks: inks,
        groundAlpha: Design.glassEnabled ? Design.glassOpacity : 1,
        child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
          DragToMoveArea(
            child: AgendaHeader(
              inks: inks,
              height: 46,
              clockSize: 24,
              inline: true,
              week: AgendaWeekPlacement.inPicture,
            ),
          ),
          searchChild,
          Flexible(fit: FlexFit.loose, child: child),
          // On its own strip under the cards, so results never scroll beneath
          // it. The padding belongs to the widget, so the strip collapses when
          // the widget hides in a narrow window.
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: DateTimeWidget(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
              style: launcherTextStyle(agendaTextStyle(size: 11.5, color: inks.dim, tabular: true)),
            ),
          ),
        ]),
      ),
    );
  }
}
