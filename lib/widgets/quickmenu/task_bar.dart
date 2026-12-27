import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image/image.dart' as img;
import 'package:just_audio/just_audio.dart';
import '../../models/design_settings.dart';
import '../../platform/audio_system_service.dart';

import '../../platform/windows/tabamewin32_api.dart' hide AudioDeviceType;
import '../../platform/windows/windows_quick_snap_service.dart';
import '../../platform/windows/win32_api.dart';

import '../../models/classes/boxes.dart';
import '../../models/classes/music_server.dart';
import '../../models/classes/music_server_manager.dart';
import '../../models/globals.dart';
import '../../models/settings.dart';
import '../../models/util/quickmenu_modal.dart';
import '../../models/util/quickmenu_tui_theme.dart';
import '../../models/win32/keys.dart';
import '../../models/win32/mixed.dart';
import '../../models/win32/win32.dart';
import '../../models/win32/win_utils.dart';
import '../../models/win32/window.dart';
import '../../models/window_watcher.dart';
import '../../pages/launcher/widgets/afterglow_surface.dart';
import '../../pages/launcher/widgets/explorer_surface.dart';
import '../../pages/launcher/widgets/folio_surface.dart';
import '../../pages/launcher/widgets/umbra_surface.dart';
import '../itzy/quickmenu/button_music_player.dart';
import '../widgets/custom_tooltip.dart';
import '../widgets/design_preview.dart';
import '../widgets/extracted_icon.dart';
import '../widgets/zoomed_button.dart';
import 'context_menu.dart';
import 'quick_snap_picker.dart';

// --- CONSTANTS ---
const double kTaskBarItemHeight = 28.0;
const double kTaskBarxItemExpandedHeight = 43.0;
const double kMediaButtonWidth = 25.0;
const double kTaskBarWidth = 310.0;
const Duration kTimerInterval = Duration(milliseconds: 300);

class Caches {
  static double get expandedHeight {
    switch (Design.baseFontSize) {
      case 8:
        return 39;

      case 9:
        return 41;

      case 10:
        return 42;

      case 11:
        return 44;

      case 12:
        return 46;

      case 13:
        return 49;

      case 14:
        return 52;

      case 15:
        return 55;

      default:
        return 59;
    }
  }

  static List<int> audioMixer = <int>[];
  static List<String> audioMixerExes = <String>[];
  // Keep metadata and artwork available when hiding the menu disposes its widgets.
  static List<PlatformMediaSession> mediaCarouselSessions = <PlatformMediaSession>[];
}

class TaskBar extends StatefulWidget {
  const TaskBar({
    super.key,
    this.monitorFilter,
    this.onWindowHover,
    this.onWindowsChanged,
  });

  final int? monitorFilter;
  final ValueChanged<Window?>? onWindowHover;
  final ValueChanged<List<Window>>? onWindowsChanged;

  @override
  TaskBarState createState() => TaskBarState();
}

class TaskBarState extends State<TaskBar> with QuickMenuTriggers, TabameListener {
  List<Window> _windows = <Window>[];
  bool _previewOnly = false;
  bool _fetching = false;
  bool _keepFetching = true;
  Timer? _mainTimer;
  Timer? _hideTimer;
  final ScrollController _scrollController = ScrollController();
  final Map<int, GlobalKey> _windowItemKeys = <int, GlobalKey>{};

  // 0 = no bottom shadow (at end / nothing to scroll), 1 = full shadow.
  double _bottomFade = 0.0;

  // SMTC media sessions stream (all sessions)

  // Window sizing state

  @override
  void initState() {
    super.initState();
    _previewOnly = DesignPreview.isActive(context);
    if (_previewOnly) {
      _scrollController.addListener(_updateBottomFade);
      _fetchWindows();
      return;
    }
    Debug.add("QuickMenu: Taskbar-Init");

    WinUtils.fixDrawBug();
    if (mounted) {
      QuickMenuFunctions.addListener(this);
      NativeHooks.addListener(this);
      _scrollController.addListener(_updateBottomFade);
      _fetchWindows();
      // The empty QuickMenu page disposes this widget. Its replacement can
      // mount after the show notification, so start focus polling here too.
      _startTimer();
    }
  }

  /// Fades the bottom shadow in proportion to how much scroll remains, so it
  /// only appears when there is more to scroll and disappears at the end.
  void _updateBottomFade() {
    if (!_scrollController.hasClients) return;
    final ScrollPosition pos = _scrollController.position;
    if (!pos.hasContentDimensions) return;
    final double remaining = pos.maxScrollExtent - pos.pixels;
    // Ramp the shadow over the last 24px of scrollable distance.
    final double fade = (remaining / 24.0).clamp(0.0, 1.0);
    if ((fade - _bottomFade).abs() > 0.01 && mounted) {
      setState(() => _bottomFade = fade);
    }
  }

  @override
  Future<void> onQuickActionExecute(String actionName) async {
    if (actionName == "action:refreshTaskbar") {
      await _fetchWindows(force: true);
    }
  }

  @override
  void dispose() {
    // PaintingBinding.instance.imageCache.clear();
    _hideTimer?.cancel();
    _mainTimer?.cancel();
    _scrollController.removeListener(_updateBottomFade);
    _scrollController.dispose();
    QuickMenuFunctions.removeListener(this);
    NativeHooks.removeListener(this); // Good practice to remove
    super.dispose();
  }

  void _startTimer() {
    _mainTimer?.cancel();
    _mainTimer = Timer.periodic(kTimerInterval, (Timer timer) {
      if (_keepFetching) {
        if (GetForegroundWindow() != Win32.hWnd && user.hideTabameOnUnfocus && !QuickMenuFunctions.isHeldOpen) {
          if (DateTime.now().millisecondsSinceEpoch - QuickMenuFunctions.shownTime > 400) {
            _keepFetching = false;
            QuickMenuFunctions.hideQuickMenu();
          }
        }
        if (!_fetching) _fetchWindows();
      }
    });
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(minutes: 5), () {
      if (QuickMenuFunctions.isQuickMenuVisible && Globals.quickMenuPage == QuickMenuPage.quickMenu)
        QuickMenuFunctions.hideQuickMenu();
    });
  }

  // --- LOGIC ---

  Future<void> _handleAudio() async {
    final AudioSystemService service = AudioSystemService.instance;
    if (!service.isAvailable || !service.supportsPerProcessAudio) {
      Caches.audioMixer.clear();
      Caches.audioMixerExes.clear();
      return;
    }
    final List<PlatformAudioProcess> audioMixer = await service.listProcesses();

    Caches.audioMixer.clear();
    Caches.audioMixerExes.clear();

    if (audioMixer.isEmpty) return;

    Caches.audioMixer = audioMixer
        .where((PlatformAudioProcess process) => process.peakVolume > 0.005)
        .map((PlatformAudioProcess process) => process.processId)
        .toList();

    Caches.audioMixerExes = audioMixer
        .where((PlatformAudioProcess process) => process.peakVolume > 0.01)
        .map((PlatformAudioProcess process) => process.processPath.replaceAll('\\', '/').split('/').last)
        .toList();
  }

  Future<void> _fetchWindows({bool force = false, bool updateState = true}) async {
    if (!force && !_keepFetching) return;
    if (_fetching) return;

    if (await WindowWatcher.fetchWindows()) {
      _fetching = true;

      // Update local list
      _windows = List<Window>.from(WindowWatcher.list);
      final Set<int> windowHandles = _windows.map((Window window) => window.hWnd).toSet();
      _windowItemKeys.removeWhere((int hWnd, GlobalKey _) => !windowHandles.contains(hWnd));
      widget.onWindowsChanged?.call(List<Window>.unmodifiable(_windows));

      await _handleAudio();

      if (updateState && mounted) {
        setState(() => _fetching = false);
      } else {
        _fetching = false;
      }
    }
  }

  // --- EVENT LISTENERS ---

  @override
  Future<void> onQuickMenuToggled(bool visible, QuickMenuPage type) async {
    if (type != QuickMenuPage.quickMenu) return;
    if (visible) {
      _keepFetching = true;
      await _fetchWindows();
      // Hiding can dispose this taskbar while the fetch is still pending.
      if (!mounted || !_keepFetching) return;
      _startTimer();
      if (_scrollController.hasClients && _scrollController.offset > 1) {
        _scrollController.animateTo(0, duration: const Duration(milliseconds: 100), curve: Curves.easeIn); // <- this
      }
    } else {
      _keepFetching = false;
      // _scrollController.animateTo(0, duration: const Duration(milliseconds: 100), curve: Curves.easeIn);
      // _scrollController.jumpTo(0);
      if (mounted) setState(() {});
      _mainTimer?.cancel();
    }
  }

  @override
  void onWinEventReceived(int hWnd, WinEventType type) {
    if (type == WinEventType.foreground && !QuickMenuFunctions.isQuickMenuVisible) {
      int parentHWnd = Win32.parent(hWnd);
      if (!_windows.any((Window e) => e.hWnd == parentHWnd)) {
        // Debounce fetch if a new window appears while menu is hidden
        Future<void>.delayed(const Duration(milliseconds: 300), _fetchWindows);
      }
    }
  }

  @override
  void onForegroundWindowChanged(int hWnd) {
    WindowWatcher.hierarchyAdd(hWnd);
  }

  List<Window> get _visibleWindows => _windows.where((Window window) {
        if (user.taskManagerStats && window.process.exe.toLowerCase() == "taskmgr.exe") return false;
        return widget.monitorFilter == null || window.monitor == widget.monitorFilter;
      }).toList(growable: false);

  @override
  void onVerticalArrow(bool up) {
    final List<Window> windows = _visibleWindows;
    if (windows.isEmpty) return;
    bool wrapped = false;
    if (up) {
      if (QuickMenuFunctions.taskBarSelectedIdx > 0) {
        QuickMenuFunctions.taskBarSelectedIdx--;
      } else {
        QuickMenuFunctions.taskBarSelectedIdx = windows.length - 1;
        wrapped = true;
      }
    } else {
      if (QuickMenuFunctions.taskBarSelectedIdx < windows.length - 1) {
        QuickMenuFunctions.taskBarSelectedIdx++;
      } else {
        QuickMenuFunctions.taskBarSelectedIdx = 0;
        wrapped = true;
      }
    }
    setState(() {});
    _scrollToSelected(wrapped: wrapped);
  }

  void _scrollToSelected({required bool wrapped, bool allowFallback = true}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;

      final List<Window> windows = _visibleWindows;
      final int selectedIndex = QuickMenuFunctions.taskBarSelectedIdx;
      if (selectedIndex < 0 || selectedIndex >= windows.length) return;

      if (wrapped) {
        final double edgeOffset = selectedIndex == 0
            ? _scrollController.position.minScrollExtent
            : _scrollController.position.maxScrollExtent;
        unawaited(_scrollController
            .animateTo(
              edgeOffset,
              duration: const Duration(milliseconds: 100),
              curve: Curves.easeOutCubic,
            )
            .then((_) => _scrollToSelected(wrapped: false, allowFallback: false)));
        return;
      }

      final RenderObject? selectedItem =
          _windowItemKeys[windows[selectedIndex].hWnd]?.currentContext?.findRenderObject();
      if (selectedItem == null || !selectedItem.attached) {
        if (!allowFallback) return;

        // Lazily built rows at the other end of the list do not have a render
        // object yet. Scroll near their proportional position, then reveal the
        // real row once ListView has built it.
        final double fraction = windows.length == 1 ? 0 : selectedIndex / (windows.length - 1);
        final double fallbackOffset = _scrollController.position.maxScrollExtent * fraction;
        unawaited(_scrollController
            .animateTo(
              fallbackOffset,
              duration: const Duration(milliseconds: 100),
              curve: Curves.easeOutCubic,
            )
            .then((_) => _scrollToSelected(wrapped: false, allowFallback: false)));
        return;
      }

      unawaited(_scrollController.position.ensureVisible(
        selectedItem,
        alignment: 0.5,
        duration: const Duration(milliseconds: 100),
        curve: Curves.easeOutCubic,
        alignmentPolicy: ScrollPositionAlignmentPolicy.explicit,
      ));
    });
  }

  @override
  void onEnter() {
    final List<Window> windows = _visibleWindows;
    if (QuickMenuFunctions.taskBarSelectedIdx != -1) {
      if (QuickMenuFunctions.taskBarSelectedIdx < windows.length) {
        final Window window = windows[QuickMenuFunctions.taskBarSelectedIdx];
        _activateWindow(window);
        QuickMenuFunctions.resetKeyboardSelection();
      }
    }
  }

  void _activateWindow(Window window) {
    if (window.process.exe == "Taskmgr.exe" && !WinUtils.isAdministrator()) {
      WinKeys.send("{#CTRL}{#SHIFT}{ESCAPE}");
    }
    Win32.activateWindow(window.hWnd);
    if (kReleaseMode) QuickMenuFunctions.hideQuickMenu();
    Globals.lastFocusedWinHWND = window.hWnd;
  }

  // --- UI BUILD ---
  int skipFewBuilds = 5;
  @override
  Widget build(BuildContext context) {
    if (_previewOnly || skipFewBuilds > 0) {
      skipFewBuilds--;
    } else {
      skipFewBuilds = 5;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final BuildContext? context = Globals.quickMenuKey.currentContext;
        if (context != null) {
          final RenderBox box = context.findRenderObject() as RenderBox;
          final double newHeight = box.size.height;
          // Ignore sub-pixel jitter from layout rounding (ShaderMask /
          // shrinkWrap ListView / shadow bounds) – only propagate real
          // height changes, otherwise this can drive a visible reposition
          // of the window for a value that never actually changed.
          if ((newHeight - Globals.quickMenuCurrentHeight).abs() > 0.5) {
            Globals.quickMenuCurrentHeight = newHeight;
          }
        }
      });
    }
    final List<Window> visibleWindows = _visibleWindows;
    final double rowHeight = (user.expandedTaskbar ? Caches.expandedHeight : kTaskBarItemHeight);
    final double maxTaskbarHeight = (user.quickMenuDesign == QuickMenuDesigns.matrix.index ? 280 : 320);
    Globals.heights.taskbar = (rowHeight * visibleWindows.length).clamp(150, maxTaskbarHeight);

    // Recompute after layout so the shadow reflects content changes (windows
    // added/removed) even when no scroll event fired.
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateBottomFade());

    return MouseRegion(
      onEnter: (_) => setState(() => _keepFetching = true),
      child: Container(
        color: Colors.transparent,
        child: Material(
          type: MaterialType.transparency,
          child: Container(
            constraints: BoxConstraints(
              minHeight: 150,
              maxHeight: (user.quickMenuDesign == QuickMenuDesigns.matrix.index ? 280 : 320),
            ),
            child: ShaderMask(
              shaderCallback: (Rect rect) {
                return LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: <Color>[
                    Colors.transparent,
                    Colors.transparent,
                    Colors.black.withAlpha((_bottomFade * 255).round()),
                  ],
                  stops: const <double>[0.00, 0.93, 1.0],
                ).createShader(rect);
              },
              blendMode: BlendMode.dstOut,
              child: ListView.builder(
                controller: _scrollController,
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                // Row 0 is always the carousel slot; it renders SizedBox.shrink
                // when there is nothing to show, so the window list is offset by 1.
                itemCount: visibleWindows.length + 1,
                itemBuilder: (BuildContext context, int xIndex) {
                  if (xIndex == 0) {
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        if (user.mediaSessionsInTaskbar || user.musicPlayerInTaskbar) const TaskBarMediaCarousel(),
                      ],
                    );
                  }

                  final int index = xIndex - 1;
                  final Window window = visibleWindows[index];
                  final int sourceIndex = _windows.indexWhere((Window item) => item.hWnd == window.hWnd);
                  final bool isSelected = index == QuickMenuFunctions.taskBarSelectedIdx;

                  // Add separator if monitor changes
                  if (index > 0 && window.monitor != visibleWindows[index - 1].monitor) {
                    return Column(
                      children: <Widget>[
                        _buildMonitorSeparator(context),
                        TaskBarItem(
                          key: _windowItemKeys.putIfAbsent(window.hWnd, GlobalKey.new),
                          window: window,
                          index: sourceIndex,
                          isSelected: isSelected,
                          onClose: _handleWindowClose,
                          onHover: widget.onWindowHover,
                        ),
                      ],
                    );
                  }

                  // Add padding at bottom
                  if (visibleWindows.length > 10 && index == visibleWindows.length - 1) {
                    return Column(
                      children: <Widget>[
                        TaskBarItem(
                          key: _windowItemKeys.putIfAbsent(window.hWnd, GlobalKey.new),
                          window: window,
                          index: sourceIndex,
                          isSelected: isSelected,
                          onClose: _handleWindowClose,
                          onHover: widget.onWindowHover,
                        ),
                        const SizedBox(height: 20),
                      ],
                    );
                  }

                  return TaskBarItem(
                    key: _windowItemKeys.putIfAbsent(window.hWnd, GlobalKey.new),
                    window: window,
                    index: sourceIndex,
                    isSelected: isSelected,
                    onClose: _handleWindowClose,
                    onHover: widget.onWindowHover,
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMonitorSeparator(BuildContext context) {
    final Color accent = Design.accent;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 1),
      child: Divider(height: 1, color: accent.withAlpha(40)),
    );
  }

  Future<void> _handleWindowClose(int index, Window window) async {
    QuickMenuFunctions.keepOpen = true;
    if (window.process.exe == "Taskmgr.exe" && !WinUtils.isAdministrator()) {
      WinKeys.send("{#CTRL}{#SHIFT}{ESCAPE}");
    }
    _fetching = true;
    Win32.closeWindow(window.hWnd);

    setState(() {
      _windows.removeWhere((Window item) => item.hWnd == window.hWnd);
    });
    widget.onWindowsChanged?.call(List<Window>.unmodifiable(_windows));

    await _handleAudio();
    _fetchWindows();

    if (mounted) setState(() => _fetching = false);
    Future<void>.delayed(const Duration(milliseconds: 400), () => QuickMenuFunctions.keepOpen = false);
  }
}

// -----------------------------------------------------------------------------
// SEPARATE WIDGET: TASK BAR ITEM
// -----------------------------------------------------------------------------

class TaskBarItem extends StatefulWidget {
  final Window window;
  final int index;
  final bool isSelected;
  final Function(int index, Window window) onClose;
  final ValueChanged<Window?>? onHover;

  const TaskBarItem({
    super.key,
    required this.window,
    required this.index,
    required this.isSelected,
    required this.onClose,
    this.onHover,
  });

  @override
  State<TaskBarItem> createState() => _TaskBarItemState();
}

class _TaskBarItemState extends State<TaskBarItem> {
  bool _isHovered = false;
  double _dragMovement = 0.0;

  bool get _terminalStyle => user.quickMenuDesign == QuickMenuDesigns.terminal2.index;
  bool get _tuiStyle => user.quickMenuDesign == QuickMenuDesigns.tui.index;

  /// Folio files windows like browser tabs: a neutral pill marks the
  /// selected one, which keeps its close button showing.
  bool get _folioStyle => user.quickMenuDesign == QuickMenuDesigns.folio.index;

  /// Umbra marks the selected window like a sidebar's current page: a raised
  /// pill, an ember mark beside it and a chevron.
  bool get _umbraStyle => user.quickMenuDesign == QuickMenuDesigns.umbra.index;

  /// Explorer lists windows like files: a neutral fill marks the selected one,
  /// with an accent bar on its leading edge.
  bool get _explorerStyle => user.quickMenuDesign == QuickMenuDesigns.explorer.index;

  /// Afterglow lights the selected window from its leading edge.
  bool get _afterglowStyle => user.quickMenuDesign == QuickMenuDesigns.afterglow.index;

  // bool get _isDark => userSettings.themeTypeMode == ThemeType.dark;

  @override
  Widget build(BuildContext context) {
    final Color accent = Design.accent;
    final bool isSelected = widget.isSelected;
    final bool isHovered = _isHovered;
    final bool expanded = user.expandedTaskbar;
    final double height = (expanded ? Caches.expandedHeight : kTaskBarItemHeight);
    final FolioInks? folio =
        _folioStyle ? FolioInks.resolve(ground: Design.background, text: Design.text, accent: Design.accent) : null;
    final UmbraInks? umbra =
        _umbraStyle ? UmbraInks.resolve(ground: Design.background, text: Design.text, accent: Design.accent) : null;
    final ExplorerInks? explorer = _explorerStyle
        ? ExplorerInks.resolve(ground: Design.background, text: Design.text, accent: Design.accent)
        : null;
    final AfterglowInks? afterglow = _afterglowStyle
        ? AfterglowInks.resolve(ground: Design.background, text: Design.text, accent: Design.accent)
        : null;

    if (user.taskManagerStats && widget.window.process.exe.toLowerCase() == "taskmgr.exe") {
      return const SizedBox.shrink();
    }
    return MouseRegion(
      onEnter: (_) {
        setState(() => _isHovered = true);
        widget.onHover?.call(widget.window);
      },
      onExit: (_) {
        setState(() => _isHovered = false);
        widget.onHover?.call(null);
      },
      child: _withSelectionMark(
        // Umbra's mark sits outside the pill, Explorer's on the row's edge.
        umbra != null
            ? (left: 3, mark: UmbraEmberBar(color: umbra.accent, height: 14))
            : explorer != null
                ? (left: 4, mark: ExplorerMark(color: explorer.accent, height: expanded ? 18 : 14))
                : null,
        AnimatedContainer(
          duration: _tuiStyle ? Duration.zero : const Duration(milliseconds: 150),
          curve: Curves.easeOutCubic,
          height: height,
          margin: _terminalStyle || _tuiStyle
              ? EdgeInsets.zero
              : umbra != null
                  // Room on the left for the ember mark.
                  ? EdgeInsets.fromLTRB(10, expanded ? 2 : 1, 4, expanded ? 2 : 1)
                  : EdgeInsets.symmetric(horizontal: 4, vertical: expanded ? 2 : 1),
          decoration: BoxDecoration(
            color: folio != null
                ? (isSelected
                    ? folio.pill
                    : isHovered
                        ? folio.hover
                        : Colors.transparent)
                : umbra != null
                    ? (isSelected
                        ? umbra.pill
                        : isHovered
                            ? umbra.hover
                            : Colors.transparent)
                    : explorer != null
                        ? (isSelected
                            ? explorer.selected
                            : isHovered
                                ? explorer.hover
                                : Colors.transparent)
                        : afterglow != null
                            // A color would tint the gradient's opacity.
                            ? null
                            : _tuiStyle && (isSelected || isHovered)
                                ? QuickMenuTuiTheme.foreground
                                : isSelected
                                    ? accent.withAlpha(_terminalStyle ? 58 : (expanded ? 60 : 45))
                                    : isHovered
                                        ? accent.withAlpha(_terminalStyle ? 24 : (expanded ? 40 : 20))
                                        : Colors.transparent,
            gradient: afterglow?.rowFill(selected: isSelected, hovered: isHovered),
            borderRadius: _terminalStyle || _tuiStyle
                ? BorderRadius.zero
                : BorderRadius.circular(folio != null
                    ? 7
                    : explorer != null
                        ? ExplorerRadii.row(Design.borderRadius)
                        : afterglow != null
                            ? AfterglowRadii.row(Design.borderRadius)
                            : (expanded ? 8 : 9)),
            boxShadow: !isSelected
                ? null
                : folio != null
                    ? folio.pillShadow
                    : umbra?.pillShadow,
            border: _tuiStyle || folio != null || explorer != null
                ? null
                : umbra != null || afterglow != null
                    ? Border.all(
                        color: isSelected ? (umbra?.pillEdge ?? afterglow!.pillEdge) : Colors.transparent,
                      )
                    : _terminalStyle
                        ? Border(
                            bottom: BorderSide(
                              color: isSelected ? accent.withAlpha(110) : Design.text.withAlpha(20),
                            ),
                          )
                        : Border.all(
                            color: (isSelected && !expanded) ? accent.withAlpha(100) : Colors.transparent,
                            width: 1,
                          ),
          ),
          child: _tuiStyle
              ? _buildTuiContent()
              : expanded
                  ? _buildExpandedContent()
                  : _buildMainContent(),
        ),
      ),
    );
  }

  /// Puts a design's current-item mark on the leading side of the selected row.
  Widget _withSelectionMark(({double left, Widget mark})? selection, Widget row) {
    if (selection == null) return row;
    // The Stack stays in place either way, so the pill animates instead of
    // the row being rebuilt when the selection moves.
    return Stack(children: <Widget>[
      row,
      if (widget.isSelected)
        Positioned(
          left: selection.left,
          top: 0,
          bottom: 0,
          child: Center(child: selection.mark),
        ),
    ]);
  }

  Widget _buildUmbraChevron() => Padding(
        padding: const EdgeInsets.only(right: 6),
        child: Icon(Icons.chevron_right_rounded, size: 16, color: Design.text.withAlpha(150)),
      );

  Widget _buildExpandedContent() {
    final bool hasMediaControls = Boxes.mediaControls.contains(widget.window.process.exe);
    final bool isAudioSource = Caches.audioMixerExes.contains(widget.window.process.exe);
    final bool highlighted = widget.isSelected || _isHovered;
    final Color accent = Design.accent;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _activateWindow,
      onVerticalDragEnd: (_) => _activateWindow(),
      onSecondaryTapUp: (TapUpDetails details) => _showContextMenu(context),
      onTertiaryTapUp: (_) => _showZonesPicker(context),
      onLongPress: () => Win32.forceActivateWindow(widget.window.hWnd),
      onHorizontalDragUpdate: (DragUpdateDetails details) => _dragMovement += details.delta.dx,
      onHorizontalDragEnd: _handleHorizontalDragEnd,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        child: Row(
          children: <Widget>[
            // Explorer marks the row's edge instead.
            if (user.taskbarHoverSlide && !_terminalStyle && !_explorerStyle)
              AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: highlighted ? 2.5 : 0,
                height: 18,
                margin: EdgeInsets.only(right: highlighted ? 7 : 0),
                decoration: BoxDecoration(
                  color: accent,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            if (_terminalStyle)
              _buildTerminalPid()
            else
              SizedBox(
                width: 25,
                height: 24,
                child: Stack(
                  alignment: Alignment.centerLeft,
                  children: <Widget>[
                    _buildIcon(),
                    Positioned(
                      left: 18,
                      top: 3,
                      child: _buildHelpBadge(),
                    ),
                    if (widget.window.isPinned)
                      Positioned(
                        left: 18,
                        top: 3,
                        child: Icon(Icons.push_pin_rounded, size: 8, color: accent.withAlpha(140)),
                      ),
                    if (Caches.audioMixer.contains(widget.window.process.pId) ||
                        Caches.audioMixer.contains(widget.window.process.mainPID) ||
                        Caches.audioMixerExes.contains(widget.window.process.exe))
                      Positioned(
                        left: 18,
                        bottom: 3,
                        child: _buildMuteButton(),
                      ),
                  ],
                ),
              ),
            const SizedBox(width: 8),
            Expanded(child: _buildExpandedTitle()),
            if (_isHovered) ...<Widget>[
              if (user.mediaControlForApp && (hasMediaControls || isAudioSource)) ...<Widget>[
                _buildVolumeButton(),
                _buildMediaButton()
              ],
              _buildCloseButton(),
            ] else if (_folioStyle && widget.isSelected)
              _buildCloseButton()
            else if (_umbraStyle && widget.isSelected)
              _buildUmbraChevron(),
          ],
        ),
      ),
    );
  }

  Widget _buildTuiContent() {
    final bool highlighted = widget.isSelected || _isHovered;
    final Color ink = highlighted ? QuickMenuTuiTheme.background : QuickMenuTuiTheme.foreground;
    final TextStyle style = QuickMenuTuiTheme.text(color: ink);
    final bool isAudioSource = Caches.audioMixerExes.contains(widget.window.process.exe) ||
        Caches.audioMixer.contains(widget.window.process.pId) ||
        Caches.audioMixer.contains(widget.window.process.mainPID);
    return Semantics(
        selected: widget.isSelected,
        button: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _activateWindow,
          onVerticalDragEnd: (_) => _activateWindow(),
          onSecondaryTapUp: (TapUpDetails details) => _showContextMenu(context),
          onTertiaryTapUp: (_) => _showZonesPicker(context),
          onLongPress: () => Win32.forceActivateWindow(widget.window.hWnd),
          onHorizontalDragUpdate: (DragUpdateDetails details) => _dragMovement += details.delta.dx,
          onHorizontalDragEnd: _handleHorizontalDragEnd,
          child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(children: <Widget>[
                Text(highlighted ? '> ' : '  ', style: style),
                SizedBox(width: 20, height: 20, child: _buildIcon()),
                const SizedBox(width: 8),
                Expanded(
                    child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(widget.window.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
                    if (user.expandedTaskbar)
                      Text(widget.window.process.exe,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: QuickMenuTuiTheme.text(
                              color: highlighted ? ink : QuickMenuTuiTheme.dim, size: Design.baseFontSize + 2)),
                  ],
                )),
                if (widget.window.isPinned) Tooltip(message: 'Pinned window', child: Text('[P]', style: style)),
                if (widget.window.helpText.isNotEmpty)
                  Tooltip(message: widget.window.helpText, child: Text('[?]', style: style)),
                if (_isHovered) ...<Widget>[
                  if (isAudioSource ||
                      (user.mediaControlForApp && Boxes.mediaControls.contains(widget.window.process.exe)))
                    _tuiControl('M', 'Mute / unmute', _muteWindow, ink),
                  if (isAudioSource)
                    GestureDetector(
                        onSecondaryTap: () =>
                            WindowWatcher.mediaControl(widget.index, button: AppCommand.mediaNexttrack),
                        onTertiaryTapUp: (_) =>
                            WindowWatcher.mediaControl(widget.index, button: AppCommand.mediaPrevioustrack),
                        child: _tuiControl('>', 'Play / pause; right-click: next; middle-click: previous',
                            () => WindowWatcher.mediaControl(widget.index), ink)),
                  _tuiControl(
                      'X', 'Close window; hold to force close', () => widget.onClose(widget.index, widget.window), ink,
                      onLongPress: () => Win32.closeWindow(widget.window.hWnd, forced: true)),
                ],
              ])),
        ));
  }

  Widget _tuiControl(String label, String tooltip, VoidCallback onTap, Color ink, {VoidCallback? onLongPress}) =>
      Tooltip(
        message: tooltip,
        child: InkWell(
            onTap: onTap,
            onLongPress: onLongPress,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 5),
              child: Text('[$label]', style: QuickMenuTuiTheme.text(color: ink, size: Design.baseFontSize + 2)),
            )),
      );

  Widget _buildExpandedTitle() {
    final Color onSurface = Design.text;
    final bool highlighted = widget.isSelected || _isHovered;
    final String processName = widget.window.process.exe.replaceFirst('.exe', '');

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          widget.window.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: _terminalStyle
              ? TextStyle(
                  fontFamily: 'Cascadia Mono',
                  fontFamilyFallback: const <String>['Consolas', 'Courier New'],
                  fontSize: Design.baseFontSize + 1,
                  color: highlighted ? onSurface : onSurface.withAlpha(200),
                  fontWeight: widget.isSelected ? FontWeight.w700 : FontWeight.w500,
                  letterSpacing: 0.1,
                )
              : GoogleFonts.getFont(
                  Design.entryFontFamily,
                  fontSize: Design.baseFontSize + (Design.arcadeTypography ? 1 : 2),
                  color: highlighted ? onSurface : onSurface.withAlpha(200),
                  fontStyle: Design.entryFontItalic ? FontStyle.italic : FontStyle.normal,
                  fontWeight: widget.isSelected
                      ? FontWeight.w600
                      : FontWeight(
                          Design.entryFontWeight,
                        ),
                ),
        ),
        const SizedBox(height: 1),
        Text(
          processName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: _terminalStyle ? 'Cascadia Mono' : null,
            fontFamilyFallback: _terminalStyle ? const <String>['Consolas', 'Courier New'] : null,
            fontSize: Design.baseFontSize,
            color: highlighted ? onSurface.withAlpha(170) : onSurface.withAlpha(130),
          ),
        ),
      ],
    );
  }

  Widget _buildMainContent() {
    final bool hasMediaControls = Boxes.mediaControls.contains(widget.window.process.exe);
    final bool isAudioSource = Caches.audioMixerExes.contains(widget.window.process.exe);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _activateWindow,
      onVerticalDragEnd: (_) => _activateWindow(),
      onSecondaryTapUp: (TapUpDetails details) => _showContextMenu(context),
      onTertiaryTapUp: (_) => _showZonesPicker(context),
      onLongPress: () => Win32.forceActivateWindow(widget.window.hWnd),
      onHorizontalDragUpdate: (DragUpdateDetails details) => _dragMovement += details.delta.dx,
      onHorizontalDragEnd: _handleHorizontalDragEnd,
      child: Padding(
        padding: const EdgeInsets.only(left: 8.0),
        child: Row(
          children: <Widget>[
            if (_terminalStyle)
              _buildTerminalPid()
            else
              SizedBox(
                width: 25,
                height: kTaskBarItemHeight,
                child: Stack(
                  alignment: Alignment.centerLeft,
                  children: <Widget>[
                    _buildIcon(),
                    Positioned(
                      left: 18,
                      top: 3,
                      child: _buildHelpBadge(),
                    ),
                    if (widget.window.isPinned)
                      Positioned(
                        left: 18,
                        top: 3,
                        child: Icon(Icons.push_pin_rounded, size: 8, color: Design.accent.withAlpha(140)),
                      ),
                    if (Caches.audioMixer.contains(widget.window.process.pId) ||
                        Caches.audioMixer.contains(widget.window.process.mainPID) ||
                        Caches.audioMixerExes.contains(widget.window.process.exe))
                      Positioned(
                        left: 18,
                        bottom: 3,
                        child: _buildMuteButton(),
                      ),
                  ],
                ),
              ),
            const SizedBox(width: 4),
            Expanded(child: _buildTitle()),
            if (_isHovered) ...<Widget>[
              if (user.mediaControlForApp && (hasMediaControls || isAudioSource)) _buildMediaButton(),
              if (isAudioSource) _buildVolumeButton(),
              _buildCloseButton(),
            ] else if (_folioStyle && widget.isSelected)
              _buildCloseButton()
            else if (_umbraStyle && widget.isSelected)
              _buildUmbraChevron(),
          ],
        ),
      ),
    );
  }

  Widget _buildMediaButton() {
    final Color accent = Design.accent;
    return InkWell(
      hoverColor: accent.withAlpha(40),
      borderRadius: _terminalStyle ? BorderRadius.zero : BorderRadius.circular(6),
      onTap: () => _muteWindow(),
      child: SizedBox(
        width: kMediaButtonWidth,
        height: kTaskBarItemHeight,
        child: Icon(Icons.volume_off_outlined, size: 16, color: accent.withAlpha(200)),
      ),
    );
  }

  Widget _buildVolumeButton() {
    final Color accent = Design.accent;
    return InkWell(
      hoverColor: accent.withAlpha(40),
      borderRadius: _terminalStyle ? BorderRadius.zero : BorderRadius.circular(6),
      onTap: () => WindowWatcher.mediaControl(widget.index),
      child: GestureDetector(
        onSecondaryTap: () => WindowWatcher.mediaControl(widget.index, button: AppCommand.mediaNexttrack),
        onTertiaryTapUp: (_) => WindowWatcher.mediaControl(widget.index, button: AppCommand.mediaPrevioustrack),
        child: SizedBox(
          width: kMediaButtonWidth,
          height: kTaskBarItemHeight,
          child: Icon(Icons.play_arrow_rounded, size: 16, color: accent.withAlpha(200)),
        ),
      ),
    );
  }

  Widget _buildCloseButton() {
    final Color accent = Design.accent;
    return Padding(
      padding: EdgeInsets.only(right: !user.expandedTaskbar && WindowWatcher.list.length > 10 ? 5.0 : 0),
      child: InkWell(
        hoverColor: Colors.red.withAlpha(40),
        borderRadius: _terminalStyle ? BorderRadius.zero : BorderRadius.circular(6),
        onTap: () => widget.onClose(widget.index, widget.window),
        onLongPress: () => Win32.closeWindow(widget.window.hWnd, forced: true),
        child: SizedBox(
          width: kMediaButtonWidth,
          height: kTaskBarItemHeight,
          child: Icon(Icons.close_rounded,
              size: 16,
              color: _folioStyle || _umbraStyle || _explorerStyle || _afterglowStyle
                  ? Design.text.withAlpha(170)
                  : accent.withAlpha(160)),
        ),
      ),
    );
  }

  Widget _buildIcon() {
    if (Boxes.getIconRewriteByName(widget.window) != "") {
      return Image.asset(
        Boxes.getIconRewriteByName(widget.window),
        width: 20,
        height: 20,
        cacheWidth: 20,
        cacheHeight: 20,
      );
    }
    final String customIconPath = Boxes.getIconRewrite(widget.window.process.exePath);

    if (customIconPath != "") {
      return Image.file(
        File(customIconPath),
        width: 20,
        height: 20,
        cacheWidth: 20,
        cacheHeight: 20,
      );
    }

    if (WindowWatcher.icons.containsKey(widget.window.hWnd)) {
      return buildExtractedIcon(
        WindowWatcher.icons[widget.window.hWnd],
        width: 20,
        height: 20,
        cacheWidth: 20,
        cacheHeight: 20,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => const Icon(Icons.check_box_outline_blank, size: 20),
        fallback: const Icon(Icons.check_box_outline_blank, size: 20),
      );
    }

    return const SizedBox(
      width: 20,
      child: Icon(Icons.web_asset_sharp, size: 20),
    );
  }

  Widget _buildMuteButton() {
    final Color accent = Design.accent;
    return HoverScaleButton(
      zoom: 1.8,
      onTap: _muteWindow,
      child: Icon(Icons.volume_up_rounded, size: 8, color: accent.withAlpha(180)),
    );
  }

  void _muteWindow() async {
    final AudioSystemService service = AudioSystemService.instance;
    if (!service.isAvailable || !service.supportsPerProcessAudio) return;
    final List<PlatformAudioProcess> mixers = await service.listProcesses();

    for (final PlatformAudioProcess mixer in mixers) {
      if (mixer.processPath == widget.window.process.exePath) {
        final double targetVolume = mixer.volume < 0.01 ? 1.0 : 0.001;
        await service.setProcessVolume(mixer.id, targetVolume);
      }
    }
  }

  Widget _buildHelpBadge() {
    if (widget.window.helpText.isEmpty) return const SizedBox.shrink();
    final Color accent = Design.accent;
    return CustomTooltip(
      message: widget.window.helpText,
      child: Container(
        width: 6,
        height: 6,
        decoration: BoxDecoration(
          color: accent,
          shape: BoxShape.circle,
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: accent.withAlpha(100),
              blurRadius: 4,
              spreadRadius: 1,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTitle() {
    return Text(
      widget.window.title,
      overflow: TextOverflow.ellipsis,
      maxLines: 1,
      softWrap: false,
      style: _terminalStyle
          ? TextStyle(
              fontFamily: 'Cascadia Mono',
              fontFamilyFallback: const <String>['Consolas', 'Courier New'],
              fontSize: Design.baseFontSize + 1,
              letterSpacing: 0.1,
              fontWeight: widget.isSelected ? FontWeight.w700 : FontWeight.w500,
            )
          : GoogleFonts.getFont(
              Design.entryFontFamily,
              fontSize: Design.arcadeTypography ? Design.baseFontSize + 1 : 13,
              letterSpacing: 0.3,
              fontStyle: Design.entryFontItalic ? FontStyle.italic : FontStyle.normal,
              fontWeight: widget.isSelected
                  ? FontWeight.w600
                  : FontWeight(
                      Design.entryFontWeight,
                    ),
            ),
    );
  }

  Widget _buildTerminalPid() {
    final String pid = widget.window.process.pId.toString().padLeft(4, '0');
    return SizedBox(
      width: 34,
      child: Text(
        pid.length > 4 ? pid.substring(pid.length - 4) : pid,
        maxLines: 1,
        style: TextStyle(
          color: widget.isSelected ? Design.accent : Design.text.withAlpha(150),
          fontFamily: 'Cascadia Mono',
          fontFamilyFallback: const <String>['Consolas', 'Courier New'],
          fontSize: Design.baseFontSize - 1,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.3,
        ),
      ),
    );
  }

  void _activateWindow() {
    if (widget.window.process.exe == "Taskmgr.exe" && !WinUtils.isAdministrator()) {
      WinKeys.send("{#CTRL}{#SHIFT}{ESCAPE}");
    }
    Win32.activateWindow(widget.window.hWnd);
    if (kReleaseMode) QuickMenuFunctions.hideQuickMenu();
    Globals.lastFocusedWinHWND = widget.window.hWnd;
  }

  void _handleHorizontalDragEnd(DragEndDetails details) {
    if (_dragMovement.abs() < 50) {
      _activateWindow();
      return;
    }
    if (_dragMovement > 0) {
      Win32.moveWindowToDesktop(widget.window.hWnd, DesktopDirection.left);
    } else {
      Win32.moveWindowToDesktop(widget.window.hWnd, DesktopDirection.right);
    }
    _dragMovement = 0.0;
  }

  void _showContextMenu(BuildContext context) {
    showQuickMenuModal(
      context: context,
      maxWidth: 450,
      child: ContextMenuWidget(hWnd: widget.window.hWnd),
    );
  }

  void _showZonesPicker(BuildContext context) {
    showQuickMenuModal(
      context: context,
      maxWidth: 450,
      child: QuickSnapPicker(window: WindowsQuickSnapService.fromLegacyWindow(widget.window)),
    );
  }
}

// -----------------------------------------------------------------------------
// MEDIA CAROUSEL – shows internal player + all SMTC sessions as swipeable pages
// -----------------------------------------------------------------------------

class TaskBarMediaCarousel extends StatefulWidget {
  const TaskBarMediaCarousel({super.key});

  @override
  State<TaskBarMediaCarousel> createState() => _TaskBarMediaCarouselState();
}

class _TaskBarMediaCarouselState extends State<TaskBarMediaCarousel> with QuickMenuTriggers {
  late PageController _pageController;
  int _currentPage = 0;
  List<PlatformMediaSession> _lastMediaSessions = Caches.mediaCarouselSessions;

  // Perceptual (average) hash of each session's last-seen thumbnail, keyed by
  // session id. SMTC re-encodes the artwork stream on every read, so raw bytes
  // differ each fetch – we compare downscaled pixels instead to detect a real
  // visual change (e.g. browser swaps its generic icon for the album art).
  final Map<String, int?> _lastThumbHash = <String, int?>{};
  static const int _kThumbHashThreshold = 6; // Hamming distance (out of 64).

  List<Widget> _buildPages(MusicItem? musicItem, List<PlatformMediaSession> sessions) {
    final List<Widget> pages = <Widget>[];
    if (musicItem != null && user.musicPlayerInTaskbar) {
      pages.add(TaskBarMusicItem(item: musicItem));
    }
    if (user.mediaSessionsInTaskbar) {
      for (final PlatformMediaSession session in sessions) {
        pages.add(TaskBarMediaSessionItem(session: session));
      }
    }
    return pages;
  }

  Timer? timer;
  @override
  void initState() {
    super.initState();
    QuickMenuFunctions.addListener(this);
    _pageController = PageController();
    // The carousel can mount after the menu's show notification.
    if (QuickMenuFunctions.isQuickMenuVisible) _startMediaPolling();
  }

  @override
  void dispose() {
    _pageController.dispose();
    timer?.cancel();
    QuickMenuFunctions.removeListener(this);
    super.dispose();
  }

  @override
  Future<void> onQuickMenuToggled(bool visible, QuickMenuPage type) async {
    if (visible) {
      _startMediaPolling();
    } else {
      timer?.cancel();
    }
  }

  void _startMediaPolling() {
    timer?.cancel();
    _pollMediaSession(forced: true);
    timer = Timer.periodic(kTimerInterval, (_) => _pollMediaSession());
  }

  void _emitSessions(List<PlatformMediaSession> sessions) {
    if (!mounted) return;
    setState(() {
      _lastMediaSessions = List<PlatformMediaSession>.unmodifiable(sessions);
      Caches.mediaCarouselSessions = _lastMediaSessions;
    });
  }

  void _pollMediaSession({bool forced = false}) async {
    if (!QuickMenuFunctions.isQuickMenuVisible) return;
    try {
      await MediaSessionService.instance.initialize();
      final PlatformMediaSessionResult result = await MediaSessionService.instance.listSessions();
      final List<PlatformMediaSession> sessions =
          result.sessions.where((PlatformMediaSession session) => session.title.isNotEmpty).toList();

      // Perceptual hash of each thumbnail this fetch (null when no artwork).
      final Map<String, int?> newHashes = <String, int?>{
        for (final PlatformMediaSession s in sessions) s.id: _thumbnailHash(s.artworkBytes),
      };

      // Emit only when something meaningful changed to avoid rebuilds.
      bool changed = sessions.length != _lastMediaSessions.length;
      if (!changed) {
        for (int i = 0; i < sessions.length; i++) {
          final PlatformMediaSession n = sessions[i];
          final PlatformMediaSession o = _lastMediaSessions[i];
          if (n.id != o.id || n.playbackStatus != o.playbackStatus || n.title != o.title || n.artist != o.artist) {
            changed = true;
            break;
          }
          // Same track – detect a real (visual) artwork swap via perceptual hash.
          if (_thumbnailChanged(_lastThumbHash[o.id], newHashes[n.id])) {
            changed = true;
            break;
          }
        }
      }

      _lastThumbHash
        ..clear()
        ..addAll(newHashes);

      if (changed || forced) {
        _emitSessions(sessions);
      }
    } catch (_) {
      // Keep the cached content until a successful query refreshes it.
    }
  }

  /// True when the artwork visibly changed: appeared, disappeared, or its
  /// perceptual hash drifted beyond [_kThumbHashThreshold] bits.
  bool _thumbnailChanged(int? oldHash, int? newHash) {
    if (oldHash == null && newHash == null) return false;
    if (oldHash == null || newHash == null) return true;
    return _popcount(oldHash ^ newHash) > _kThumbHashThreshold;
  }

  /// 64-bit average hash (aHash): downscale to 8x8 grayscale, then set each bit
  /// to whether that pixel is >= the mean luminance. Robust to re-encoding, so
  /// the same picture yields the same hash even when the raw bytes differ.
  int? _thumbnailHash(Uint8List? bytes) {
    if (bytes == null || bytes.isEmpty) return null;
    try {
      final img.Image? decoded = img.decodeImage(bytes);
      if (decoded == null) return null;
      final img.Image gray = img.grayscale(
        img.copyResize(decoded, width: 8, height: 8, interpolation: img.Interpolation.average),
      );

      final List<int> lums = <int>[];
      int total = 0;
      for (int y = 0; y < 8; y++) {
        for (int x = 0; x < 8; x++) {
          final int l = gray.getPixel(x, y).r.toInt(); // grayscale: r == g == b
          lums.add(l);
          total += l;
        }
      }

      final double avg = total / 64.0;
      int hash = 0;
      for (int i = 0; i < 64; i++) {
        if (lums[i] >= avg) hash |= 1 << i;
      }
      return hash;
    } catch (_) {
      return null;
    }
  }

  /// Number of set bits (Hamming weight) – unsigned shift handles bit 63.
  int _popcount(int x) {
    int count = 0;
    while (x != 0) {
      count += x & 1;
      x = x >>> 1;
    }
    return count;
  }

  void _goTo(int index) {
    _pageController.animateToPage(index, duration: const Duration(milliseconds: 300), curve: Curves.easeInOut);
  }

  Widget _buildCarousel(List<Widget> pages) {
    if (pages.isEmpty) return const SizedBox.shrink();

    final bool expanded = user.expandedTaskbar;
    final double itemHeight = expanded ? Caches.expandedHeight : kTaskBarItemHeight + 6;
    final Color accent = Design.accent;

    // Clamp current page in case the source list shrank.
    if (_currentPage >= pages.length) {
      _currentPage = pages.length - 1;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_pageController.hasClients) _pageController.jumpToPage(_currentPage);
      });
    }

    return SizedBox(
      height: itemHeight + (pages.length > 1 ? 12 : 0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          SizedBox(
            height: itemHeight,
            child: PageView.builder(
              controller: _pageController,
              itemCount: pages.length,
              onPageChanged: (int idx) {
                _pollMediaSession(forced: true);
                setState(() => _currentPage = idx);
              },
              itemBuilder: (BuildContext context, int index) => pages[index],
            ),
          ),
          if (pages.length > 1)
            SizedBox(
              height: 12,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List<Widget>.generate(pages.length, (int i) {
                  final bool active = i == _currentPage;
                  return GestureDetector(
                    onTap: () => _goTo(i),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      margin: const EdgeInsets.symmetric(horizontal: 2.5),
                      width: active ? 14 : 5,
                      height: 4,
                      decoration: BoxDecoration(
                        color: accent.withAlpha(active ? 200 : 80),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  );
                }),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<SequenceState?>(
      stream: MusicServerManager.player.sequenceStateStream,
      initialData: MusicServerManager.player.sequenceState,
      builder: (BuildContext context, AsyncSnapshot<SequenceState?> seqSnapshot) {
        final SequenceState? sequenceState = seqSnapshot.data;
        final MusicItem? musicItem =
            sequenceState?.currentSource?.tag is MusicItem ? sequenceState!.currentSource!.tag as MusicItem : null;

        return _buildCarousel(_buildPages(musicItem, _lastMediaSessions));
      },
    );
  }
}

// -----------------------------------------------------------------------------
// INTERNAL MUSIC PLAYER ITEM
// -----------------------------------------------------------------------------

class TaskBarMusicItem extends StatefulWidget {
  final MusicItem item;
  const TaskBarMusicItem({super.key, required this.item});

  @override
  State<TaskBarMusicItem> createState() => _TaskBarMusicItemState();
}

class _TaskBarMusicItemState extends State<TaskBarMusicItem> {
  bool _isHovered = false;
  Timer? _artworkPoller;

  @override
  void initState() {
    super.initState();
    _startArtworkPollerIfNeeded();
  }

  @override
  void didUpdateWidget(TaskBarMusicItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    // New track – restart the poller if artwork is still missing.
    if (oldWidget.item != widget.item) {
      _artworkPoller?.cancel();
      _startArtworkPollerIfNeeded();
    }
  }

  @override
  void dispose() {
    _artworkPoller?.cancel();
    super.dispose();
  }

  bool get _hasArtwork {
    final String? path = widget.item.localArtworkSmallPath;
    if (path != null && File(path).existsSync()) return true;
    if (widget.item.coverUrl != null) return true;
    return false;
  }

  void _startArtworkPollerIfNeeded() {
    if (_hasArtwork) return;
    // Poll every second until artwork appears, then stop.
    _artworkPoller = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) {
        _artworkPoller?.cancel();
        return;
      }
      if (_hasArtwork) {
        _artworkPoller?.cancel();
        setState(() {});
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final Color accent = Design.accent;
    final bool expanded = user.expandedTaskbar;
    final double height = expanded ? Caches.expandedHeight + 2 : kTaskBarItemHeight + 7;

    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOutCubic,
        height: height,
        margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: accent.withAlpha(_isHovered ? 30 : 15),
          borderRadius: BorderRadius.circular(expanded ? 8 : 9),
          border: Border.all(color: accent.withAlpha(20), width: 1),
        ),
        child: Row(
          children: <Widget>[
            Expanded(
              child: InkWell(
                onTap: _openMusicPlayer,
                borderRadius: BorderRadius.circular(expanded ? 8 : 9),
                hoverColor: Colors.transparent,
                child: Row(
                  children: <Widget>[
                    _buildCoverArt(),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  !expanded
                                      ? widget.item.artist == null
                                          ? widget.item.title
                                          : "${widget.item.artist} - ${widget.item.title}"
                                      : widget.item.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: Design.baseFontSize + 2,
                                    fontWeight: FontWeight.w600,
                                    color: Design.text,
                                  ),
                                ),
                                !expanded
                                    ? const SizedBox.shrink()
                                    : Text(
                                        widget.item.artist ?? "Unknown Artist",
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: Design.baseFontSize,
                                          color: Design.text.withAlpha(160),
                                        ),
                                      ),
                              ],
                            ),
                          ),
                          MusicProgressBar(accent: accent),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            _buildControls(),
          ],
        ),
      ),
    );
  }

  Widget _buildCoverArt() {
    final double size = user.expandedTaskbar ? 32 : 20;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(4),
        color: Design.accent.withAlpha(20),
      ),
      clipBehavior: Clip.antiAlias,
      child: widget.item.localArtworkSmallPath != null && File(widget.item.localArtworkSmallPath!).existsSync()
          ? Image.file(
              File(widget.item.localArtworkSmallPath!),
              fit: BoxFit.cover,
              cacheWidth: 96,
              errorBuilder: (_, __, ___) => const Icon(Icons.music_note_rounded, size: 18),
            )
          : widget.item.coverUrl != null
              ? Image.network(
                  widget.item.coverUrl!,
                  fit: BoxFit.cover,
                  cacheWidth: 96,
                  errorBuilder: (_, __, ___) => const Icon(Icons.music_note_rounded, size: 18),
                )
              : const Icon(Icons.music_note_rounded, size: 18),
    );
  }

  void _openMusicPlayer() {
    unawaited(
      showQuickMenuModal(
        context: context,
        child: const MusicServerPanel(),
      ),
    );
  }

  Widget _buildControls() {
    final Color accent = Design.accent;
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        _ControlBtn(
          icon: Icons.skip_previous_rounded,
          onTap: () => MusicServerManager.player.seekToPrevious(),
          accent: accent,
        ),
        StreamBuilder<bool>(
          stream: MusicServerManager.player.playingStream,
          builder: (BuildContext context, AsyncSnapshot<bool> snapshot) {
            final bool isPlaying = snapshot.data ?? false;
            return _ControlBtn(
              icon: isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
              onTap: () => isPlaying ? MusicServerManager.player.pause() : MusicServerManager.player.play(),
              accent: accent,
            );
          },
        ),
        _ControlBtn(
          icon: Icons.skip_next_rounded,
          onTap: () => MusicServerManager.player.seekToNext(),
          accent: accent,
        ),
      ],
    );
  }
}

class MusicProgressBar extends StatefulWidget {
  const MusicProgressBar({
    super.key,
    required this.accent,
  });

  final Color accent;

  @override
  State<MusicProgressBar> createState() => _MusicProgressBarState();
}

class _MusicProgressBarState extends State<MusicProgressBar> {
  Timer? timer;
  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(milliseconds: 500), (Timer timer) {
      checkProgres();
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  double progress = 0;
  void checkProgres() async {
    if (!QuickMenuFunctions.isQuickMenuVisible) return;
    final Duration duration = MusicServerManager.player.duration ?? Duration.zero;
    progress = duration.inMilliseconds > 0
        ? (MusicServerManager.player.position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: SizedBox(
            height: 2,
            width: constraints.maxWidth,
            child: Stack(
              children: <Widget>[
                // Track
                Container(
                  width: constraints.maxWidth,
                  color: widget.accent.withAlpha(40),
                ),
                // Fill
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.linear,
                  width: constraints.maxWidth * progress,
                  color: widget.accent.withAlpha(180),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

// -----------------------------------------------------------------------------
// SMTC MEDIA SESSION ITEM
// -----------------------------------------------------------------------------

class TaskBarMediaSessionItem extends StatefulWidget {
  final PlatformMediaSession session;
  const TaskBarMediaSessionItem({super.key, required this.session});

  @override
  State<TaskBarMediaSessionItem> createState() => _TaskBarMediaSessionItemState();
}

class _TaskBarMediaSessionItemState extends State<TaskBarMediaSessionItem> {
  bool _isHovered = false;

  @override
  void initState() {
    super.initState();
  }

  @override
  void dispose() {
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Color accent = Design.accent;
    final bool expanded = user.expandedTaskbar;
    final double height = expanded ? Caches.expandedHeight + 2 : kTaskBarItemHeight + 7;

    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOutCubic,
        height: height,
        margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: accent.withAlpha(_isHovered ? 30 : 15),
          borderRadius: BorderRadius.circular(expanded ? 8 : 9),
          border: Border.all(color: accent.withAlpha(20), width: 1),
        ),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Row(
                children: <Widget>[
                  _buildCoverArt(),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          !expanded
                              ? widget.session.artist.isNotEmpty
                                  ? '${widget.session.artist} - ${widget.session.title}'
                                  : widget.session.title
                              : widget.session.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: Design.baseFontSize + 2,
                            fontWeight: FontWeight.w600,
                            color: Design.text,
                          ),
                        ),
                        if (expanded)
                          Text(
                            widget.session.artist.isNotEmpty ? widget.session.artist : 'Unknown Artist',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: Design.baseFontSize,
                              color: Design.text.withAlpha(160),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            _buildControls(accent),
          ],
        ),
      ),
    );
  }

  Widget _buildCoverArt() {
    final double size = user.expandedTaskbar ? 32 : 20;
    final ImageProvider<Object>? image =
        widget.session.artworkBytes == null ? null : MemoryImage(widget.session.artworkBytes!);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(4),
        color: Design.accent.withAlpha(20),
      ),
      clipBehavior: Clip.antiAlias,
      child: image != null
          ? Image(
              image: image,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const Icon(Icons.music_note_rounded, size: 18),
            )
          : const Icon(Icons.music_note_rounded, size: 18),
    );
  }

  Widget _buildControls(Color accent) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.start,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        if (widget.session.canSkipPrevious)
          _ControlBtn(
            icon: Icons.skip_previous_rounded,
            onTap: () => MediaSessionService.instance.sendCommand(
              widget.session,
              PlatformMediaCommand.previous,
            ),
            accent: accent,
          ),
        _ControlBtn(
          icon: widget.session.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
          onTap: () => MediaSessionService.instance.sendCommand(
            widget.session,
            widget.session.isPlaying ? PlatformMediaCommand.pause : PlatformMediaCommand.play,
          ),
          accent: accent,
        ),
        if (widget.session.canSkipNext)
          _ControlBtn(
            icon: Icons.skip_next_rounded,
            onTap: () => MediaSessionService.instance.sendCommand(
              widget.session,
              PlatformMediaCommand.next,
            ),
            accent: accent,
          ),
      ],
    );
  }
}

class _ControlBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final Color accent;

  const _ControlBtn({
    required this.icon,
    required this.onTap,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    // The play glyph is visually weighted to the left, despite being
    // geometrically centered in its em-square.
    final double dx = icon == Icons.play_arrow_rounded ? 1 : 0;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(4),
      child: SizedBox.square(
        dimension: 28,
        child: Center(
          child: Transform.translate(
            offset: Offset(dx, 0),
            child: Icon(
              icon,
              size: 18,
              color: accent.withAlpha(200),
            ),
          ),
        ),
      ),
    );
  }
}
