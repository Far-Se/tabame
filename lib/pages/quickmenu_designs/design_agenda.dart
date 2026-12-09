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
import '../launcher/widgets/agenda_surface.dart';

/// A calendar widget: the desktop wallpaper with a large clock and the date,
/// the week with today circled, then frosted glass holding the window list in
/// a card and the status bar in an input-like tray at the foot.
class MainMenuAgendaWidget extends StatelessWidget {
  const MainMenuAgendaWidget({super.key});

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final AgendaInks inks = AgendaInks.resolve(ground: Design.background, text: Design.text, accent: Design.accent);
    final bool highContrast = MediaQuery.highContrastOf(context);
    final double radius = Design.borderRadius;
    final QuickMenuBarLayout layout = user.quickMenuBarLayout;
    final bool topActions = !layout.quickActionsAtBottom && layout.hasContentAtTop;
    final bool topPins = layout.pinnedTrayAtTop && layout.quickActionsAtBottom;
    final ShapeBorder outline = CornerShapeBorder.all(
      borderRadius: BorderRadius.circular(radius),
      shape: switch (user.themeColors.cornerShape) {
        ThemeCornerShape.round => CornerShape.round,
        ThemeCornerShape.squircle => CornerShape.squircle,
        ThemeCornerShape.bevel => CornerShape.bevel,
      },
      side: BorderSide(color: highContrast ? inks.text : inks.border, width: highContrast ? 2 : 1),
      curveSegments: 16,
    );

    return ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: 220,
        maxHeight: MediaQuery.sizeOf(context).height - 30,
      ),
      child: RepaintBoundary(
        child: GlassClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: AgendaGlass(
            inks: inks,
            includeBackdrop: Design.hasBackdrop,
            groundAlpha: Design.hasBackdrop ? 0.86 : 1,
            followPanelOpacity: true,
            child: Stack(
              children: <Widget>[
                Column(
                  mainAxisAlignment: MainAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    DragToMoveArea(child: AgendaHeader(inks: inks)),
                    if (topActions)
                      const Padding(
                        padding: EdgeInsets.fromLTRB(6, 2, 8, 0),
                        child: TopBar(),
                      ),
                    if (topPins) const PinnedAndTrayList(),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
                      child: Text(
                        'Windows',
                        style: agendaTextStyle(
                          size: Design.baseFontSize + 2,
                          color: inks.text.withValues(alpha: 0.85),
                          weight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
                      child: AgendaCard(inks: inks, child: const TaskBar()),
                    ),
                    if (layout.hasContentAtBottom) const PinnedAndTrayList.atBottom(),
                    if (user.taskManagerStats) const TaskbarStats(),
                    if (user.libreStats) const LibreStats(),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 2, 8, 8),
                      child: AgendaCard(
                        inks: inks,
                        field: true,
                        child: const Padding(
                          padding: EdgeInsets.fromLTRB(2, 2, 4, 2),
                          child: BottomBar(),
                        ),
                      ),
                    ),
                  ],
                ),
                Positioned.fill(
                  child: IgnorePointer(child: DecoratedBox(decoration: ShapeDecoration(shape: outline))),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
