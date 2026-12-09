import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../../models/classes/saved_maps.dart';
import '../../models/quick_menu_bar_layout.dart';
import '../../models/settings.dart';
import '../../widgets/quickmenu/bottom_bar.dart';
import '../../widgets/quickmenu/info_bar.dart';
import '../../widgets/quickmenu/libre_stats.dart';
import '../../widgets/quickmenu/task_bar.dart';
import '../../widgets/quickmenu/taskbar_stats.dart';
import '../../widgets/quickmenu/top_bar.dart';
import '../../widgets/widgets/custom_border.dart';
import '../../widgets/widgets/glass_surface.dart';
import '../launcher/widgets/frontier_surface.dart';

/// A hand-inked frontier map laid on the desk: hachured hills, rivers, and
/// lakes on folded parchment under a neatline border. The map shifts a little
/// under the pointer, as if you were leaning over it. A cartouche with a
/// compass rose heads the sheet, territory boundaries divide it, and the
/// status bar sits in the legend.
class MainMenuFrontierWidget extends StatelessWidget {
  const MainMenuFrontierWidget({super.key});

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final FrontierInks inks = FrontierInks.resolve(ground: Design.background, text: Design.text, accent: Design.accent);
    final bool highContrast = MediaQuery.highContrastOf(context);
    final double radius = Design.borderRadius;
    // Square sheets get the full survey neatline; other corner shapes keep the
    // theme's shape with a single rule.
    final bool square = radius < 0.5;
    final QuickMenuBarLayout layout = user.quickMenuBarLayout;
    final bool topActions = !layout.quickActionsAtBottom && layout.hasContentAtTop;
    final bool topPins = layout.pinnedTrayAtTop && layout.quickActionsAtBottom;
    final Color boundary = highContrast ? inks.text : inks.boundary;
    final ShapeBorder? themedOutline = square
        ? null
        : CornerShapeBorder.all(
            borderRadius: BorderRadius.circular(radius),
            shape: switch (user.themeColors.cornerShape) {
              ThemeCornerShape.round => CornerShape.round,
              ThemeCornerShape.squircle => CornerShape.squircle,
              ThemeCornerShape.bevel => CornerShape.bevel,
            },
            side: BorderSide(color: inks.ink, width: highContrast ? 2 : 1.5),
            curveSegments: 16,
          );

    final Widget sheet = FrontierMap(
      inks: inks,
      includeBackdrop: Design.hasBackdrop,
      surfaceOpacity: Design.hasBackdrop ? 0.86 : 1,
      followPanelOpacity: true,
      parallax: true,
      child: Stack(
        children: <Widget>[
          Padding(
            padding: EdgeInsets.all(square ? frontierNeatline : 2),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _FrontierCartouche(inks: inks, boundary: boundary),
                if (topActions)
                  const Padding(
                    padding: EdgeInsets.fromLTRB(6, 0, 8, 2),
                    child: TopBar(),
                  ),
                if (topPins) const PinnedAndTrayList(),
                if (topActions || topPins)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 3, 10, 4),
                    child: FrontierBoundary(color: boundary),
                  ),
                const TaskBar(),
                const SizedBox(height: 4),
                _FrontierLegend(
                  inks: inks,
                  highContrast: highContrast,
                  children: <Widget>[
                    if (layout.hasContentAtBottom) const PinnedAndTrayList.atBottom(),
                    if (user.taskManagerStats) const TaskbarStats(),
                    if (user.libreStats) const LibreStats(),
                    const Padding(
                      padding: EdgeInsets.fromLTRB(2, 2, 4, 4),
                      child: BottomBar(),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Positioned.fill(child: FrontierNeatline(inks: inks, border: themedOutline)),
        ],
      ),
    );

    return ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: 210,
        maxHeight: MediaQuery.sizeOf(context).height - 30,
      ),
      child: RepaintBoundary(
        child: GlassClipRRect(borderRadius: BorderRadius.circular(radius), child: sheet),
      ),
    );
  }
}

/// The map title: a wood-type name, a boundary line, and a compass rose. The
/// whole strip moves the window.
class _FrontierCartouche extends StatelessWidget {
  const _FrontierCartouche({required this.inks, required this.boundary});

  final FrontierInks inks;
  final Color boundary;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 26,
      child: DragToMoveArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(9, 3, 7, 1),
          child: Row(
            children: <Widget>[
              Text('TABAME', style: frontierTitleStyle(color: inks.ink)),
              const SizedBox(width: 10),
              Expanded(child: FrontierBoundary(color: boundary)),
              const SizedBox(width: 8),
              FrontierCompass(inks: inks),
            ],
          ),
        ),
      ),
    );
  }
}

/// The status area sits in the legend: a faint band under a double rule.
class _FrontierLegend extends StatelessWidget {
  const _FrontierLegend({required this.inks, required this.highContrast, required this.children});

  final FrontierInks inks;
  final bool highContrast;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(color: highContrast ? Colors.transparent : inks.ledge),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          FrontierDoubleRule(color: inks.ink.withValues(alpha: highContrast ? 1 : 0.55)),
          const SizedBox(height: 2),
          ...children,
        ],
      ),
    );
  }
}
