part of '../result_row.dart';

/// Results sit straight on the ground. The current one is a pill lit from its
/// leading edge.
extension _AfterglowResultRow on LauncherResultRow {
  Widget _buildAfterglow(BuildContext context) {
    final AfterglowInks inks = AfterglowTokens.inks;
    final bool highContrast = MediaQuery.highContrastOf(context);
    // The current row keeps its weight, so the title never reflows.
    final TextStyle titleStyle = AfterglowTokens.font(size: Design.baseFontSize + 1, color: inks.text);
    final TextStyle subtitleStyle =
        AfterglowTokens.font(size: Design.baseFontSize - 1.5, color: inks.dim, weight: FontWeight.w400);
    return _interactive(
      behavior: HitTestBehavior.opaque,
      child: Container(
        constraints: const BoxConstraints(minHeight: 42),
        padding: const EdgeInsets.fromLTRB(12, 5, 10, 5),
        decoration: ShapeDecoration(
          gradient: isSelected && !highContrast ? inks.pill : null,
          shape: LauncherCorners.shape(
            BorderRadius.circular(AfterglowRadii.row(Design.borderRadius)),
            // Always the same width, so selection does not move the content.
            side: BorderSide(
              color: !isSelected
                  ? Colors.transparent
                  : highContrast
                      ? inks.text
                      : inks.pillEdge,
              width: highContrast ? 2 : 1,
            ),
          ),
        ),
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
                    if ((subtitle ?? '').isNotEmpty) _subtitleText(subtitleStyle),
                  ],
                ),
          ),
          if (badge != null) Padding(padding: const EdgeInsets.only(left: 12), child: badge),
        ]),
      ),
    );
  }
}

/// A result's kind as an outlined pill. Open windows and tabs are [live] and
/// take the cool ink, so what is already running stands apart from what would
/// be opened.
class AfterglowKindChip extends StatelessWidget {
  const AfterglowKindChip(this.label, {super.key, this.live = false});

  final String label;
  final bool live;

  @override
  Widget build(BuildContext context) {
    final AfterglowInks inks = AfterglowTokens.inks;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
      decoration: ShapeDecoration(
        color: inks.well,
        shape: LauncherCorners.shape(
          BorderRadius.circular(Design.baseFontSize),
          side: BorderSide(color: live ? inks.cool.withValues(alpha: 0.55) : inks.edge),
        ),
      ),
      child: Text(
        label,
        maxLines: 1,
        style: AfterglowTokens.font(size: Design.baseFontSize - 2.5, color: live ? inks.cool : inks.dim),
      ),
    );
  }
}
