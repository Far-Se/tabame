part of '../result_row.dart';

extension _SpriteResultRow on LauncherResultRow {
  Widget _buildSprite(BuildContext context) {
    final SpriteInks inks = SpriteTokens.inks;
    final bool highContrast = MediaQuery.highContrastOf(context);
    final TextStyle titleStyle = SpriteTokens.font(
      size: Design.baseFontSize + 2,
      color: inks.text,
      weight: isSelected ? FontWeight.w600 : FontWeight.w500,
    );
    final TextStyle subtitleStyle = SpriteTokens.font(
      size: Design.baseFontSize,
      color: inks.dim,
      weight: FontWeight.w400,
    );
    return _interactive(
      behavior: HitTestBehavior.opaque,
      child: Padding(
        // Right and bottom room for the hard shadow under the selected card.
        padding: const EdgeInsets.fromLTRB(0, 1, 3, 4),
        child: Row(children: <Widget>[
          // RPG menu cursor. The slot is always reserved so titles never shift.
          SizedBox(
            width: 16,
            child: isSelected ? Align(alignment: Alignment.centerLeft, child: SpriteMenuCursor(inks: inks)) : null,
          ),
          Expanded(
            child: Container(
              constraints: const BoxConstraints(minHeight: 42),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                color: isSelected ? inks.selection : Colors.transparent,
                border: Border.all(
                  color: isSelected ? (highContrast ? inks.text : inks.ink) : Colors.transparent,
                  width: 2,
                ),
                boxShadow: isSelected && !highContrast
                    ? <BoxShadow>[BoxShadow(color: inks.drop, offset: const Offset(3, 3))]
                    : null,
              ).withLauncherCorners(),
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
                  width: 18,
                  child: isSelected
                      ? SpriteGlyph(SpriteGlyphs.enter, colors: <String, Color>{'x': inks.text}, pixel: 2)
                      : null,
                ),
              ]),
            ),
          ),
        ]),
      ),
    );
  }
}
