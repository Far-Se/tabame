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
import '../launcher/widgets/explorer_surface.dart';
import '../launcher/widgets/panel_ground.dart';

/// A file manager window: one raised panel with the quick actions as its
/// toolbar and the open windows as its list. Pinned apps and the clock sit on
/// the frame below, like the foot of a sidebar.
class MainMenuExplorerWidget extends StatelessWidget {
  const MainMenuExplorerWidget({super.key});

  /// Corners in the user's chosen style, as the frame's outline uses.
  static ShapeBorder _shape(double radius, BorderSide side) => CornerShapeBorder.all(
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
    final ExplorerInks inks = ExplorerInks.resolve(ground: Design.background, text: Design.text, accent: Design.accent);
    final bool highContrast = MediaQuery.highContrastOf(context);
    final double radius = Design.borderRadius;
    final QuickMenuBarLayout layout = user.quickMenuBarLayout;
    final bool topActions = !layout.quickActionsAtBottom && layout.hasContentAtTop;
    final bool topPins = layout.pinnedTrayAtTop && layout.quickActionsAtBottom;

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
            child: Stack(
              children: <Widget>[
                Column(
                  mainAxisAlignment: MainAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                      child: ExplorerPanel(
                        inks: inks,
                        shape: (BorderSide side) => _shape(ExplorerRadii.panel(radius), side),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            if (topActions)
                              _ExplorerStrip(
                                inks: inks,
                                child: const Padding(
                                  padding: EdgeInsets.fromLTRB(2, 5, 6, 5),
                                  child: TopBar(),
                                ),
                              ),
                            if (topPins) _ExplorerStrip(inks: inks, child: const PinnedAndTrayList()),
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 4),
                              child: TaskBar(),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    if (layout.hasContentAtBottom)
                      _ExplorerStrip(
                        inks: inks,
                        inset: 12,
                        child: const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 8),
                          child: PinnedAndTrayList.atBottom(),
                        ),
                      ),
                    if (user.taskManagerStats) const TaskbarStats(),
                    if (user.libreStats) const LibreStats(),
                    // The clock carries its own leading space, which lines it
                    // up with the text inside the panel.
                    const Padding(
                      padding: EdgeInsets.fromLTRB(0, 1, 14, 4),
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
                          BorderSide(color: highContrast ? inks.text : inks.edge, width: highContrast ? 2 : 1),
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

/// A band with a hairline under it. The rule is painted over the band's own
/// foot, so a collapsed bar leaves no stray line.
class _ExplorerStrip extends StatelessWidget {
  const _ExplorerStrip({required this.inks, required this.child, this.inset = 0});

  final ExplorerInks inks;
  final Widget child;
  final double inset;

  @override
  Widget build(BuildContext context) => CustomPaint(
        foregroundPainter: _ExplorerStripPainter(color: inks.hairline, inset: inset),
        child: child,
      );
}

class _ExplorerStripPainter extends CustomPainter {
  const _ExplorerStripPainter({required this.color, required this.inset});

  final Color color;
  final double inset;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.height < 6 || size.width <= inset * 2) return;
    canvas.drawRect(
      Rect.fromLTWH(inset, size.height - 1, size.width - inset * 2, 1),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_ExplorerStripPainter oldDelegate) => color != oldDelegate.color || inset != oldDelegate.inset;
}
