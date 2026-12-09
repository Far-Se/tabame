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
import '../launcher/widgets/sprite_surface.dart';

/// A 2D game screen: chunky ink outline with stepped corners, a checkerboard
/// ground with dithered rim light, and an ink tag in the corner. The window
/// list sits on the plain middle of the board; the status bar stands on a
/// darker ledge like a game HUD.
class MainMenuSpriteWidget extends StatelessWidget {
  const MainMenuSpriteWidget({super.key});

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final SpriteInks inks = SpriteInks.resolve(ground: Design.background, text: Design.text, accent: Design.accent);
    final bool highContrast = MediaQuery.highContrastOf(context);
    final double radius = Design.borderRadius;
    // At radius 0 the corners step like a pixel-art box; otherwise the theme's
    // corner shape and radius apply.
    final bool notched = radius < 0.5;
    final double cell = spriteCell(context);
    final QuickMenuBarLayout layout = user.quickMenuBarLayout;
    final bool topActions = !layout.quickActionsAtBottom && layout.hasContentAtTop;
    final bool topPins = layout.pinnedTrayAtTop && layout.quickActionsAtBottom;
    final Color rule = highContrast ? inks.text : inks.rule;
    final ShapeBorder? themedOutline = notched
        ? null
        : CornerShapeBorder.all(
            borderRadius: BorderRadius.circular(radius),
            shape: switch (user.themeColors.cornerShape) {
              ThemeCornerShape.round => CornerShape.round,
              ThemeCornerShape.squircle => CornerShape.squircle,
              ThemeCornerShape.bevel => CornerShape.bevel,
            },
            side: BorderSide(color: highContrast ? inks.text : inks.ink, width: spriteOutline),
            curveSegments: 16,
          );

    final Widget board = SpriteSurface(
      inks: inks,
      includeBackdrop: Design.hasBackdrop,
      surfaceOpacity: Design.hasBackdrop ? 0.86 : 1,
      followPanelOpacity: true,
      child: Stack(
        children: <Widget>[
          // Bevel under the content, just inside the outline drawn on top.
          Positioned.fill(
            child: Padding(
              padding: const EdgeInsets.all(spriteOutline),
              child: SpriteFrame(inks: inks, bevel: cell),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(spriteOutline),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _SpriteHud(inks: inks, rule: rule),
                if (topActions)
                  const Padding(
                    padding: EdgeInsets.fromLTRB(6, 2, 8, 2),
                    child: TopBar(),
                  ),
                if (topPins) const PinnedAndTrayList(),
                if (topActions || topPins)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 3, 10, 3),
                    child: SpriteDivider(color: rule),
                  ),
                const TaskBar(),
                const SizedBox(height: 3),
                _SpriteLedge(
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
          Positioned.fill(
            child: SpriteFrame(
              inks: inks,
              outline: spriteOutline,
              notch: notched ? spriteOutline : 0,
              border: themedOutline,
            ),
          ),
        ],
      ),
    );

    return ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: 205,
        maxHeight: MediaQuery.sizeOf(context).height - 30,
      ),
      child: RepaintBoundary(
        child: notched
            ? GlassClipPath(clipper: const SpriteNotchClipper(), child: board)
            : GlassClipRRect(borderRadius: BorderRadius.circular(radius), child: board),
      ),
    );
  }
}

/// Corner tag and drag strip, like the label pinned to a game screen.
class _SpriteHud extends StatelessWidget {
  const _SpriteHud({required this.inks, required this.rule});

  final SpriteInks inks;
  final Color rule;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 20,
      child: DragToMoveArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(5, 4, 10, 1),
          child: Row(
            children: <Widget>[
              SpriteTag(
                label: 'TABAME',
                fill: inks.ink,
                style: spriteLabelStyle(color: inks.onInk),
              ),
              const SizedBox(width: 8),
              Expanded(child: SpriteDivider(color: rule)),
            ],
          ),
        ),
      ),
    );
  }
}

/// The status area stands on a darker ledge, closed by an ink line.
class _SpriteLedge extends StatelessWidget {
  const _SpriteLedge({required this.inks, required this.highContrast, required this.children});

  final SpriteInks inks;
  final bool highContrast;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: highContrast ? Colors.transparent : inks.shelf,
        border: Border(top: BorderSide(color: highContrast ? inks.text : inks.ink, width: 2)),
      ),
      child: Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
  }
}
