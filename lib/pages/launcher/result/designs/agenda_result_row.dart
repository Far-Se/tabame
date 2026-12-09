part of '../result_row.dart';

extension _AgendaResultRow on LauncherResultRow {
  Widget _buildAgenda(BuildContext context) {
    final AgendaInks inks = AgendaTokens.inks;
    final bool highContrast = MediaQuery.highContrastOf(context);
    final TextStyle titleStyle = AgendaTokens.font(
      size: Design.baseFontSize + 2,
      color: inks.text,
      weight: isSelected ? FontWeight.w600 : FontWeight.w500,
    );
    // Like the times on the next events, the selected card's second line
    // takes the accent.
    final TextStyle subtitleStyle = AgendaTokens.font(
      size: Design.baseFontSize,
      color: isSelected ? inks.accentText : inks.dim,
    );
    return _interactive(
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        // Every result is a frosted card; the selected one glows from its
        // leading edge.
        child: Container(
          constraints: const BoxConstraints(minHeight: 46),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            gradient: highContrast ? null : inks.cardFill(selected: isSelected),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isSelected
                  ? (highContrast ? inks.text : inks.accent.withValues(alpha: 0.4))
                  : (highContrast ? Colors.transparent : inks.cardBorder),
              width: highContrast && isSelected ? 2 : 1,
            ),
          ).withLauncherCorners(),
          child: Row(children: <Widget>[
            SizedBox(width: 26, height: 26, child: Center(child: icon)),
            const SizedBox(width: 12),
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
              child: isSelected ? Icon(Icons.keyboard_return_rounded, size: 14, color: inks.accentText) : null,
            ),
          ]),
        ),
      ),
    );
  }
}
