part of '../result_row.dart';

extension _FolioResultRow on LauncherResultRow {
  Widget _buildFolio(BuildContext context) {
    final FolioInks inks = FolioTokens.inks;
    final bool highContrast = MediaQuery.highContrastOf(context);
    // Like tabs in the sidebar, the selected row keeps its weight; only the
    // pill behind it changes, so the title never reflows.
    final TextStyle titleStyle = FolioTokens.font(
      size: Design.baseFontSize + 1,
      color: inks.text,
      weight: FontWeight.w500,
    );
    final TextStyle subtitleStyle = FolioTokens.font(size: Design.baseFontSize - 1, color: inks.dim);
    return _interactive(
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: Container(
          constraints: const BoxConstraints(minHeight: 36),
          padding: const EdgeInsets.fromLTRB(10, 5, 8, 5),
          decoration: BoxDecoration(
            color: isSelected && !highContrast ? inks.pill : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: isSelected && highContrast ? inks.text : Colors.transparent,
              width: highContrast ? 2 : 1,
            ),
            boxShadow: isSelected && !highContrast ? inks.pillShadow : null,
          ).withLauncherCorners(),
          child: Row(children: <Widget>[
            SizedBox(width: 22, height: 22, child: Center(child: icon)),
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
            const SizedBox(width: 6),
            // Where the selected tab shows its close button, the selected row
            // shows what Enter does.
            SizedBox(
              width: 18,
              child: isSelected ? Icon(Icons.keyboard_return_rounded, size: 14, color: inks.dim) : null,
            ),
          ]),
        ),
      ),
    );
  }
}
