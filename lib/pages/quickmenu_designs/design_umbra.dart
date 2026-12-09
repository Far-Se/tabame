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
import '../launcher/widgets/umbra_surface.dart';

/// A sidebar in deep space: the window list on a charcoal glass card with an
/// ember mark beside the selected window, and the status bar on a card at the
/// foot. Sparse stars and a shaft of light behind.
class MainMenuUmbraWidget extends StatelessWidget {
  const MainMenuUmbraWidget({super.key});

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final UmbraInks inks = UmbraInks.resolve(ground: Design.background, text: Design.text, accent: Design.accent);
    final bool highContrast = MediaQuery.highContrastOf(context);
    final double radius = Design.borderRadius;
    // Cards sit a step tighter than the panel, like the sidebar in its frame.
    final double inner = (radius - 4).clamp(6.0, 14.0).toDouble();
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
      side: BorderSide(color: highContrast ? inks.text : inks.cardEdge, width: highContrast ? 2 : 1),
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
          child: UmbraSpace(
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
                    if (topActions)
                      const Padding(
                        padding: EdgeInsets.fromLTRB(6, 8, 8, 0),
                        child: TopBar(),
                      ),
                    if (topPins) const Padding(padding: EdgeInsets.only(top: 6), child: PinnedAndTrayList()),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
                      child: UmbraCard(
                        inks: inks,
                        radius: inner,
                        child: const Padding(
                          padding: EdgeInsets.symmetric(vertical: 4),
                          child: TaskBar(),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                      child: UmbraRule(color: inks.rule),
                    ),
                    if (layout.hasContentAtBottom) const PinnedAndTrayList.atBottom(),
                    if (user.taskManagerStats) const TaskbarStats(),
                    if (user.libreStats) const LibreStats(),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                      child: UmbraCard(
                        inks: inks,
                        radius: inner,
                        child: const Padding(
                          padding: EdgeInsets.fromLTRB(6, 3, 8, 3),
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

/// Charcoal glass lit from above, for the window list and the status bar.
class UmbraCard extends StatelessWidget {
  const UmbraCard({super.key, required this.inks, required this.child, this.radius = 12});

  final UmbraInks inks;
  final Widget child;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final bool highContrast = MediaQuery.maybeHighContrastOf(context) ?? false;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: highContrast ? null : inks.cardFill,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: highContrast ? inks.text : inks.cardEdge),
        boxShadow: highContrast ? null : inks.cardShadow,
      ),
      child: ClipRRect(borderRadius: BorderRadius.circular(radius), child: child),
    );
  }
}
