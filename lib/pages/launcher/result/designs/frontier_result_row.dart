part of '../result_row.dart';

extension _FrontierResultRow on LauncherResultRow {
  Widget _buildFrontier(BuildContext context) {
    final FrontierInks inks = FrontierTokens.inks;
    final bool highContrast = MediaQuery.highContrastOf(context);
    final TextDirection direction = Directionality.of(context);
    final TextStyle titleStyle = FrontierTokens.font(
      size: Design.baseFontSize + 2,
      color: inks.text,
      weight: isSelected ? FontWeight.w600 : FontWeight.w500,
    );
    // Secondary lines are set in italic, like water and feature names.
    final TextStyle subtitleStyle = FrontierTokens.font(
      size: Design.baseFontSize,
      color: inks.dim,
      weight: FontWeight.w400,
      italic: true,
    );
    final Widget plate = Container(
      constraints: const BoxConstraints(minHeight: 42),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: isSelected ? inks.selection : Colors.transparent,
        borderRadius: BorderRadius.zero,
      ).withLauncherCorners(textDirection: direction),
      child: Row(children: <Widget>[
        SizedBox(width: 26, height: 26, child: Center(child: icon)),
        const SizedBox(width: 10),
        Expanded(
          child: content ??
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  _titleText(titleStyle),
                  if ((subtitle ?? '').isNotEmpty) ...<Widget>[
                    const SizedBox(height: 1),
                    _subtitleText(subtitleStyle),
                  ],
                ],
              ),
        ),
        if (badge != null) Padding(padding: const EdgeInsets.only(left: 8), child: badge),
        const SizedBox(width: 8),
        SizedBox(
          width: 16,
          child: isSelected ? Icon(Icons.keyboard_return_rounded, size: 14, color: inks.accent) : null,
        ),
      ]),
    );
    return _interactive(
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: Row(children: <Widget>[
          // Every result is a town mark on the trail; the selected one is the
          // waypoint the trail from the compass leads to. The slot is always
          // reserved, so titles never shift.
          SizedBox(
            width: 18,
            child: Center(
              child: FrontierWaypoint(
                selected: isSelected,
                seed: Object.hash(title, subtitle),
                child: FrontierPin(inks: inks, selected: isSelected),
              ),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: FrontierTerritory(
              shape: LauncherCorners.shape(LauncherCorners.radius(BorderRadius.zero, direction)),
              color: !isSelected
                  ? null
                  : highContrast
                      ? inks.text
                      : inks.accent.withValues(alpha: 0.75),
              child: plate,
            ),
          ),
        ]),
      ),
    );
  }
}
