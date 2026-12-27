part of '../result_row.dart';

/// A row of the file manager's details view: name, location, then type. On
/// narrow lists, such as beside an open preview, the location moves under the
/// name instead of squeezing it.
extension _ExplorerResultRow on LauncherResultRow {
  static const double _minColumnsWidth = 380;

  Widget _buildExplorer(BuildContext context) {
    final ExplorerInks inks = ExplorerTokens.inks;
    final bool highContrast = MediaQuery.highContrastOf(context);
    // The current row keeps its weight, so the title never reflows.
    final TextStyle titleStyle = ExplorerTokens.font(size: Design.baseFontSize + 1, color: inks.text);
    final TextStyle detailStyle = ExplorerTokens.font(size: Design.baseFontSize - 0.5, color: inks.dim);
    return _interactive(
      behavior: HitTestBehavior.opaque,
      child: Stack(children: <Widget>[
        Container(
          constraints: const BoxConstraints(minHeight: 32),
          padding: const EdgeInsets.fromLTRB(12, 5, 8, 5),
          decoration: ShapeDecoration(
            color: isSelected && !highContrast ? inks.selected : Colors.transparent,
            shape: LauncherCorners.shape(
              BorderRadius.circular(ExplorerRadii.row(Design.borderRadius)),
              side: isSelected && highContrast ? BorderSide(color: inks.text, width: 2) : BorderSide.none,
            ),
          ),
          child: Row(children: <Widget>[
            SizedBox(width: 20, height: 20, child: Center(child: icon)),
            const SizedBox(width: 10),
            Expanded(child: content ?? _explorerText(titleStyle, detailStyle)),
            if (badge != null) Padding(padding: const EdgeInsets.only(left: 12), child: badge),
          ]),
        ),
        if (isSelected && !highContrast)
          Positioned(left: 0, top: 0, bottom: 0, child: Center(child: ExplorerMark(color: accent))),
      ]),
    );
  }

  Widget _explorerText(TextStyle titleStyle, TextStyle detailStyle) {
    if ((subtitle ?? '').isEmpty) return _titleText(titleStyle);
    // Plugin subtitles are sentences and their badges vary in width, so they
    // read better under the title than in a column.
    if (inlineMarkup || subtitleMaxLines > 1) return _explorerStacked(titleStyle, detailStyle);
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) => constraints.maxWidth < _minColumnsWidth
          ? _explorerStacked(titleStyle, detailStyle)
          : Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: <Widget>[
                Expanded(flex: 5, child: _titleText(titleStyle)),
                const SizedBox(width: 16),
                Expanded(flex: 4, child: _subtitleText(detailStyle)),
              ],
            ),
    );
  }

  Widget _explorerStacked(TextStyle titleStyle, TextStyle detailStyle) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[_titleText(titleStyle), _subtitleText(detailStyle)],
      );
}

/// The details view's Type column, in place of the tinted kind chips. A fixed
/// width keeps the location column aligned from row to row.
class ExplorerTypeLabel extends StatelessWidget {
  const ExplorerTypeLabel(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: Design.baseFontSize * 5,
        child: Text(
          label,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          style: ExplorerTokens.font(size: Design.baseFontSize - 0.5, color: ExplorerTokens.inks.faint),
        ),
      );
}
