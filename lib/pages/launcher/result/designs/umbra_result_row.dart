part of '../result_row.dart';

extension _UmbraResultRow on LauncherResultRow {
  Widget _buildUmbra(BuildContext context) {
    final UmbraInks inks = UmbraTokens.inks;
    final bool highContrast = MediaQuery.highContrastOf(context);
    // Bold names over quieter detail, like "Mira uploaded 24 files". The
    // weight stays put on selection, so the title never reflows.
    final TextStyle titleStyle = UmbraTokens.font(
      size: Design.baseFontSize + 1,
      color: inks.text,
      weight: FontWeight.w600,
    );
    final TextStyle subtitleStyle = UmbraTokens.font(
      size: Design.baseFontSize - 1,
      color: inks.dim,
      weight: FontWeight.w400,
    );
    return _interactive(
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: Row(children: <Widget>[
          // The ember mark of the current item sits outside its pill. The slot
          // is always reserved, so rows do not shift.
          SizedBox(width: 2, child: isSelected ? UmbraEmberBar(color: inks.accent) : null),
          const SizedBox(width: 6),
          Expanded(
            child: Container(
              constraints: const BoxConstraints(minHeight: 38),
              padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
              decoration: BoxDecoration(
                color: isSelected && !highContrast ? inks.pill : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: isSelected ? (highContrast ? inks.text : inks.pillEdge) : Colors.transparent,
                  width: highContrast ? 2 : 1,
                ),
                boxShadow: isSelected && !highContrast ? inks.pillShadow : null,
              ).withLauncherCorners(),
              child: Row(children: <Widget>[
                SizedBox(width: 22, height: 22, child: Center(child: icon)),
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
                const SizedBox(width: 6),
                SizedBox(
                  width: 16,
                  child: isSelected ? Icon(Icons.chevron_right_rounded, size: 16, color: inks.dim) : null,
                ),
              ]),
            ),
          ),
        ]),
      ),
    );
  }
}
