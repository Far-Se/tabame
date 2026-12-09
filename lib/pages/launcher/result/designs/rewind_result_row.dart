part of '../result_row.dart';

extension _RewindResultRow on LauncherResultRow {
  Widget _buildRewind(BuildContext context) {
    final RewindInks inks = RewindTokens.inks;
    final bool highContrast = MediaQuery.highContrastOf(context);
    // The selected title glows a little, with the red and blue guns a hair
    // out of convergence, as on a tube set.
    final TextStyle titleStyle = RewindTokens.font(
      size: Design.baseFontSize + 2,
      color: inks.text,
      weight: isSelected ? FontWeight.w600 : FontWeight.w500,
    ).copyWith(shadows: isSelected && !highContrast ? inks.fringe(offset: 0.7) : null);
    final TextStyle subtitleStyle = RewindTokens.font(
      size: Design.baseFontSize,
      color: inks.dim,
      weight: FontWeight.w400,
    );
    return _interactive(
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: Container(
          constraints: const BoxConstraints(minHeight: 42),
          padding: const EdgeInsets.fromLTRB(6, 5, 10, 5),
          decoration: BoxDecoration(
            color: isSelected ? inks.selection : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isSelected ? (highContrast ? inks.text : inks.accent.withValues(alpha: 0.45)) : Colors.transparent,
            ),
          ).withLauncherCorners(),
          child: Row(children: <Widget>[
            // Sunset stripes mark the selection. The slot is always reserved
            // so titles never shift.
            SizedBox(
              width: 8,
              height: 20,
              child: isSelected ? RewindStripes(colors: inks.stripes, band: 2, vertical: true) : null,
            ),
            const SizedBox(width: 8),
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
              child: isSelected ? Center(child: RewindPlayMark(color: inks.accent, size: 8)) : null,
            ),
          ]),
        ),
      ),
    );
  }
}
