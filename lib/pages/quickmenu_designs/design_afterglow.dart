import 'package:flutter/material.dart';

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
import '../launcher/widgets/afterglow_surface.dart';
import '../launcher/widgets/panel_ground.dart';

/// Black glass in a dark room, lit from the top right corner: the quick
/// actions in a capsule, the open windows on a panel, and the pinned apps in a
/// dock that glows along its edge.
class MainMenuAfterglowWidget extends StatelessWidget {
  const MainMenuAfterglowWidget({super.key});

  /// Corners in the user's chosen style, as the frame's outline uses.
  static ShapeBorder _shape(double radius, {BorderSide side = BorderSide.none}) => CornerShapeBorder.all(
        borderRadius: BorderRadius.circular(radius),
        shape: switch (user.themeColors.cornerShape) {
          ThemeCornerShape.round => CornerShape.round,
          ThemeCornerShape.squircle => CornerShape.squircle,
          ThemeCornerShape.bevel => CornerShape.bevel,
        },
        side: side,
        curveSegments: 16,
      );

  @override
  Widget build(BuildContext context) {
    // Rebuilds with the theme; the inks below read the live palette.
    Theme.of(context);
    final AfterglowInks inks =
        AfterglowInks.resolve(ground: Design.background, text: Design.text, accent: Design.accent);
    final bool highContrast = MediaQuery.highContrastOf(context);
    final double radius = Design.borderRadius;
    final QuickMenuBarLayout layout = user.quickMenuBarLayout;
    final bool topActions = !layout.quickActionsAtBottom && layout.hasContentAtTop;
    final bool topPins = layout.pinnedTrayAtTop && layout.quickActionsAtBottom;

    Widget panel({required Widget child, bool glows = false}) => Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
          child: AfterglowPanel(
            inks: inks,
            glows: glows,
            shape: _shape(AfterglowRadii.panel(radius)),
            child: child,
          ),
        );

    return ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: 200,
        maxHeight: MediaQuery.sizeOf(context).height - 30,
      ),
      child: RepaintBoundary(
        child: GlassClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: PanelGround(
            color: inks.ground,
            light: AfterglowLight(inks),
            child: Stack(
              children: <Widget>[
                Column(
                  mainAxisAlignment: MainAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    if (topActions)
                      panel(child: const Padding(padding: EdgeInsets.fromLTRB(5, 5, 6, 5), child: TopBar())),
                    if (topPins) panel(child: const PinnedAndTrayList()),
                    panel(child: const Padding(padding: EdgeInsets.symmetric(vertical: 3), child: TaskBar())),
                    if (layout.hasContentAtBottom) panel(glows: true, child: const PinnedAndTrayList.atBottom()),
                    const SizedBox(height: 8),
                    if (user.taskManagerStats) const TaskbarStats(),
                    if (user.libreStats) const LibreStats(),
                    // The clock carries its own leading space, which lines it
                    // up with the text inside the panels.
                    const Padding(
                      padding: EdgeInsets.fromLTRB(0, 0, 16, 5),
                      child: BottomBar(),
                    ),
                  ],
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: ShapeDecoration(
                        shape: _shape(
                          radius,
                          side: BorderSide(color: highContrast ? inks.text : inks.edge, width: highContrast ? 2 : 1),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
