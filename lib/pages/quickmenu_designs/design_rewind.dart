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
import '../launcher/widgets/rewind_surface.dart';

/// A late-night CRT playing a tape: a dusk screen behind the controls, soft
/// scanlines and a slow hum bar over them, an on-screen-display title with
/// sunset stripes, and the status bar on darker glass at the foot.
class MainMenuRewindWidget extends StatelessWidget {
  const MainMenuRewindWidget({super.key});

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final RewindInks inks = RewindInks.resolve(ground: Design.background, text: Design.text, accent: Design.accent);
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
        minHeight: 200,
        maxHeight: MediaQuery.sizeOf(context).height - 30,
      ),
      child: RepaintBoundary(
        child: GlassClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: RewindScreen(
            inks: inks,
            radius: radius,
            includeBackdrop: Design.hasBackdrop,
            surfaceOpacity: Design.hasBackdrop ? 0.86 : 1,
            followPanelOpacity: true,
            child: Stack(
              children: <Widget>[
                Column(
                  mainAxisAlignment: MainAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    _RewindOsd(inks: inks, highContrast: highContrast),
                    if (topActions)
                      const Padding(
                        padding: EdgeInsets.fromLTRB(6, 0, 8, 2),
                        child: TopBar(),
                      ),
                    if (topPins) const PinnedAndTrayList(),
                    if (topActions || topPins)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 3, 12, 4),
                        child: RewindFadeLine(color: inks.border),
                      ),
                    const TaskBar(),
                    const SizedBox(height: 4),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: highContrast ? Colors.transparent : inks.ledge,
                        border: Border(top: BorderSide(color: highContrast ? inks.text : inks.border)),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            if (layout.hasContentAtBottom) const PinnedAndTrayList.atBottom(),
                            if (user.taskManagerStats) const TaskbarStats(),
                            if (user.libreStats) const LibreStats(),
                            const Padding(
                              padding: EdgeInsets.fromLTRB(2, 2, 4, 5),
                              child: BottomBar(),
                            ),
                          ],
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

/// The on-screen display: a play mark, the name with a slight color fringe,
/// and sunset stripes running off to the right. The whole strip moves the
/// window.
class _RewindOsd extends StatelessWidget {
  const _RewindOsd({required this.inks, required this.highContrast});

  final RewindInks inks;
  final bool highContrast;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 26,
      child: DragToMoveArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 5, 12, 2),
          child: Row(
            children: <Widget>[
              RewindPlayMark(color: inks.accent),
              const SizedBox(width: 7),
              Text(
                'TABAME',
                style: rewindOsdStyle(
                  size: 13,
                  color: inks.text,
                  spacing: 2,
                  shadows: highContrast ? null : inks.fringe(),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: RewindStripes(colors: inks.stripes, band: 2, fade: true),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
