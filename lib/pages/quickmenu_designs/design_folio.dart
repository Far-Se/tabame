import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../../models/classes/boxes/quick_menu_box.dart';
import '../../models/classes/saved_maps.dart';
import '../../models/quick_menu_bar_layout.dart';
import '../../models/settings.dart';
import '../../models/win32/window.dart';
import '../../widgets/quickmenu/bottom_bar.dart';
import '../../widgets/quickmenu/info_bar.dart';
import '../../widgets/quickmenu/libre_stats.dart';
import '../../widgets/quickmenu/task_bar.dart';
import '../../widgets/quickmenu/taskbar_stats.dart';
import '../../widgets/quickmenu/top_bar.dart';
import '../../widgets/widgets/custom_border.dart';
import '../../widgets/widgets/glass_surface.dart';
import '../launcher/widgets/folio_surface.dart';

/// A browser sidebar: a search field that opens the launcher, the bars on a
/// tile tray, the open windows filed in a folder with the selected one on a
/// lighter pill, and the clock in a status pill at the foot. Frosted slate
/// glass with a halftone dot field rising from the lower right.
class MainMenuFolioWidget extends StatefulWidget {
  const MainMenuFolioWidget({super.key});

  @override
  State<MainMenuFolioWidget> createState() => _MainMenuFolioWidgetState();
}

class _MainMenuFolioWidgetState extends State<MainMenuFolioWidget> {
  /// Null until the window list first loads, so no count flashes as zero.
  final ValueNotifier<int?> _windowCount = ValueNotifier<int?>(null);

  @override
  void dispose() {
    _windowCount.dispose();
    super.dispose();
  }

  void _onWindowsChanged(List<Window> windows) {
    if (!mounted) return;
    // Matches the rows the window list shows.
    _windowCount.value = windows
        .where((Window window) => !(user.taskManagerStats && window.process.exe.toLowerCase() == 'taskmgr.exe'))
        .length;
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final FolioInks inks = FolioInks.resolve(ground: Design.background, text: Design.text, accent: Design.accent);
    final bool highContrast = MediaQuery.highContrastOf(context);
    final double radius = Design.borderRadius;
    // Inner fills follow the panel radius, a step tighter, like nested tabs.
    final double inner = (radius - 3).clamp(4.0, 10.0).toDouble();
    final TextStyle voice = theme.textTheme.bodyMedium ?? const TextStyle();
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
      side: BorderSide(color: highContrast ? inks.text : inks.edge, width: highContrast ? 2 : 1),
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
          child: FolioGlass(
            inks: inks,
            includeBackdrop: Design.hasBackdrop,
            groundAlpha: Design.hasBackdrop ? 0.86 : 1,
            followPanelOpacity: true,
            halftoneReach: 0.62,
            child: Stack(
              children: <Widget>[
                Column(
                  mainAxisAlignment: MainAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
                      child: _FolioSearchField(inks: inks, radius: inner, voice: voice),
                    ),
                    if (topActions)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 2, 8, 2),
                        child: FolioTray(
                          inks: inks,
                          radius: inner,
                          child: const Padding(
                            padding: EdgeInsets.fromLTRB(0, 2, 4, 2),
                            child: TopBar(),
                          ),
                        ),
                      ),
                    if (topPins)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 2, 8, 2),
                        child: FolioTray(inks: inks, radius: inner, child: const PinnedAndTrayList()),
                      ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
                      child: _FolioFolder(
                        inks: inks,
                        radius: inner,
                        voice: voice,
                        label: 'Windows',
                        count: _windowCount,
                        child: TaskBar(onWindowsChanged: _onWindowsChanged),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 0, 14, 4),
                      child: SizedBox(height: 1, child: ColoredBox(color: inks.hairline)),
                    ),
                    if (layout.hasContentAtBottom)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 2, 8, 2),
                        child: FolioTray(inks: inks, radius: inner, child: const PinnedAndTrayList.atBottom()),
                      ),
                    if (user.taskManagerStats) const TaskbarStats(),
                    if (user.libreStats) const LibreStats(),
                    // The status pill at the foot of the sidebar.
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 2, 8, 8),
                      child: FolioTray(
                        inks: inks,
                        radius: inner,
                        child: const Padding(
                          padding: EdgeInsets.fromLTRB(4, 2, 6, 2),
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

/// A soft rounded fill, like the sidebar's tiles and folders. It paints
/// nothing while its child is collapsed, so an empty bar leaves no sliver.
class FolioTray extends StatelessWidget {
  const FolioTray({super.key, required this.inks, required this.child, this.radius = 9, this.fill});

  final FolioInks inks;
  final Widget child;
  final double radius;

  /// Overrides the resting fill, for hover.
  final Color? fill;

  @override
  Widget build(BuildContext context) {
    final bool highContrast = MediaQuery.maybeHighContrastOf(context) ?? false;
    return CustomPaint(
      painter: _FolioTrayPainter(
        fill: highContrast ? Colors.transparent : (fill ?? inks.fill),
        edge: highContrast ? inks.text : inks.fillEdge,
        radius: radius,
      ),
      child: ClipRRect(borderRadius: BorderRadius.circular(radius), child: child),
    );
  }
}

class _FolioTrayPainter extends CustomPainter {
  const _FolioTrayPainter({required this.fill, required this.edge, required this.radius});

  final Color fill;
  final Color edge;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 6 || size.height < 6) return;
    final RRect shape = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius));
    if (fill.a > 0) canvas.drawRRect(shape, Paint()..color = fill);
    if (edge.a > 0) {
      canvas.drawRRect(
        shape.deflate(0.5),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = edge,
      );
    }
  }

  @override
  bool shouldRepaint(_FolioTrayPainter oldDelegate) =>
      fill != oldDelegate.fill || edge != oldDelegate.edge || radius != oldDelegate.radius;
}

/// "Search or type a URL", for commands: a tap opens the launcher, and typing
/// anywhere in the QuickMenu already starts a search there. Dragging it moves
/// the window, like the rest of the sidebar's chrome.
class _FolioSearchField extends StatefulWidget {
  const _FolioSearchField({required this.inks, required this.radius, required this.voice});

  final FolioInks inks;
  final double radius;
  final TextStyle voice;

  @override
  State<_FolioSearchField> createState() => _FolioSearchFieldState();
}

class _FolioSearchFieldState extends State<_FolioSearchField> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final FolioInks inks = widget.inks;
    return Semantics(
      button: true,
      label: 'Open the launcher',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => QuickMenuFunctions.triggerQuickAction('page:launcher'),
          onPanStart: (_) => windowManager.startDragging(),
          child: FolioTray(
            inks: inks,
            radius: widget.radius,
            fill: _hovered ? Color.alphaBlend(inks.hover, inks.fill) : null,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 30),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                child: Row(children: <Widget>[
                  Icon(Icons.search_rounded, size: 15, color: inks.faint),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ExcludeSemantics(
                      child: Text(
                        'Search or type a command',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: widget.voice.copyWith(
                          fontSize: Design.baseFontSize + 2,
                          color: inks.faint,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A tab folder: a folder glyph, its name and how many tabs it holds, then
/// the tabs themselves on the folder's fill. The header drags the window.
class _FolioFolder extends StatelessWidget {
  const _FolioFolder({
    required this.inks,
    required this.radius,
    required this.voice,
    required this.label,
    required this.count,
    required this.child,
  });

  final FolioInks inks;
  final double radius;
  final TextStyle voice;
  final String label;
  final ValueNotifier<int?> count;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final TextStyle title = voice.copyWith(
      fontSize: Design.baseFontSize + 2,
      color: inks.text,
      fontWeight: FontWeight.w500,
    );
    return FolioTray(
      inks: inks,
      radius: radius,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanStart: (_) => windowManager.startDragging(),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 7, 10, 3),
              child: Row(children: <Widget>[
                Icon(Icons.folder_outlined, size: 15, color: inks.dim),
                const SizedBox(width: 8),
                Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: title)),
                ValueListenableBuilder<int?>(
                  valueListenable: count,
                  builder: (BuildContext context, int? value, Widget? _) => value == null
                      ? const SizedBox.shrink()
                      : Text(
                          ' · $value',
                          maxLines: 1,
                          style: title.copyWith(
                            color: inks.faint,
                            fontWeight: FontWeight.w400,
                            fontFeatures: const <ui.FontFeature>[ui.FontFeature.tabularFigures()],
                          ),
                        ),
                ),
              ]),
            ),
          ),
          Padding(padding: const EdgeInsets.fromLTRB(2, 0, 2, 4), child: child),
        ],
      ),
    );
  }
}
