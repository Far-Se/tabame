import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
// import 'package:rich_clipboard/rich_clipboard.dart';
// ignore: implementation_imports
import '../platform/audio_system_service.dart';
import '../platform/windows/tabamewin32_api.dart' hide AudioDeviceType;
import '../platform/windows/win32_api.dart';
import 'package:window_manager/window_manager.dart';

import '../models/classes/boxes.dart';
import '../models/classes/saved_maps.dart';
import '../models/classes/text_snippet.dart';
import '../models/clipboard_history.dart';
import '../models/globals.dart';
import '../platform/app_paths.dart';
import '../platform/hotkey_coordinator.dart';
import '../platform/monitor_service.dart';
import '../platform/platform_models.dart';
import '../platform/quick_snap_service.dart';
import '../models/settings.dart';
import '../models/util/hotkey_handler.dart';
import '../models/util/window_layout_snapshots.dart';
import '../models/win32/imports.dart';
import '../models/win32/mixed.dart';
import '../models/win32/win32.dart';
import '../models/win32/win_utils.dart';
import '../models/win32/window.dart';
import '../models/window_watcher.dart';
import '../services/file_indexer.dart';
import '../services/libre_stats_service.dart';
import '../services/mouse_gestures_service.dart';
import '../services/wallpaper_service.dart';
import 'emoji_page.dart';
// import '../widgets/itzy/quickmenu/button_quickactions.dart';
import 'launcher/launcher_warmup.dart';
import 'launcher/session/launcher_session.dart';
import 'launcher/session/launcher_tabs_host.dart';
import 'quickclick.dart';
import 'quickmenu_designs/designs.dart';
import '../platform/windows/windows_quicksnap_overlay.dart';
import 'screen_capture.dart';

class QuickMenu extends StatefulWidget {
  const QuickMenu({super.key});
  @override
  State<QuickMenu> createState() => QuickMenuState();
}

Future<int> windowsSetupQuickMenu() async {
  if (Globals.isStandaloneLauncher) {
    await WindowManager.instance.setMinimumSize(Size(Globals.quickMenuSize.width, 200));
    await WindowManager.instance.setSize(Size(Boxes.launcherSizeWidth, Globals.launcherSize.height));
    await windowManager.setMaximumSize(const Size(32767, 32767));
    await WindowManager.instance.setSkipTaskbar(false);
    await WindowManager.instance.setResizable(true);
    await WindowManager.instance.setAlwaysOnTop(false);
    await WindowManager.instance.setTitle("Tabame - Launcher  - ${user.launcherSearchText.addDots(9)}");
    await windowManager.center();
    Globals.currentPage = Pages.quickmenu;
    Debug.add("Standalone launcher: window setup");
    return 1;
  }
  if (Globals.lastPage != Pages.quickmenu) {
    await WindowManager.instance.setMinimumSize(Size(Globals.quickMenuSize.width, 200));
    await WindowManager.instance.setSize(Size(Globals.quickMenuSize.width, Globals.quickMenuSize.height));
    // await WindowManager.instance.setMaximumSize(const Size(1200, Globals.quickMenuSize.height));
    await windowManager.setMaximumSize(const Size(32767, 32767));
    await WindowManager.instance.setSkipTaskbar(true);
    await WindowManager.instance.setResizable(true);
    await WindowManager.instance.setAlwaysOnTop(true);
    if (kDebugMode) await WindowManager.instance.setTitle("Tabame - Debug");
    // await WindowManager.instance.setAspectRatio(1);
    await Win32.setMainWindowToMousePos();
  } else {
    await Win32.setMainWindowToMousePos();
  }
  if (kReleaseMode) {
    final int exStyle = GetWindowLong(Win32.hWnd, GWL_EXSTYLE);
    SetWindowLongPtr(
      Win32.hWnd,
      GWL_EXSTYLE,
      (exStyle | WS_EX_TOOLWINDOW) & ~WS_EX_APPWINDOW,
    );
  }
  Globals.currentPage = Pages.quickmenu;
  Debug.add("QuickMenu: setup");
  return 1;
}

class QuickMenuState extends State<QuickMenu> with WindowListener, QuickMenuTriggers implements TabameListener {
  // --------------------------------------------------------------------------
  // Variables
  // --------------------------------------------------------------------------
  final Future<int> quickMenuWindow = windowsSetupQuickMenu();
  final FocusNode focusNode = FocusNode();
  StreamSubscription<FileSystemEvent>? _settingsWatchSub;
  StreamSubscription<PlatformQuickSnapEvent>? _quickSnapEvents;
  Timer? _settingsReloadDebounce;
  final HotkeyHandler handler = HotkeyHandler(
    hotkeys: () => Boxes.remap,
    enabled: () => kReleaseMode || Globals.debugHotkeys,
  );
  late final HotkeyCoordinator hotkeyCoordinator;
  final Trktivity trk = Trktivity.instance;

  static const Duration _hiddenContentRetention = Duration(minutes: 5);
  Timer? _hiddenContentClearTimer;
  Timer? _quickMenuFocusRetryTimer;
  PlatformQuickSnapOverlayState? _quickSnapOverlayState;

  /// Click-through-when-outside-content: the window is a fixed 555px tall while
  /// the actual QuickMenu/Launcher content is shorter, leaving a transparent gap
  /// that would otherwise eat clicks meant for the window behind. A lightweight
  /// cursor poller makes the window pass clicks through whenever the pointer
  /// isn't over the real content, and reclaims them when it is.
  Timer? _clickThroughTimer;
  bool _isClickThroughActive = false;
  final GlobalKey _contentKey = GlobalKey();

  /// Lets a saved launcher session move between the launcher slot and a
  /// hidden parking spot without losing its state.
  final GlobalKey _launcherHostKey = GlobalKey(debugLabel: 'Launcher host');

  double previousVolume = 0.0;

  int unixVisible = 0;
  int lastCheck = 0;

  bool didNotResizedOnLastState = false;
  bool tryPop = false;
  bool isresizing = false;

  String lastTitle = "emptytitlehere";
  TrktivityType lastTrkType = TrktivityType.window;

  // --------------------------------------------------------------------------
  // Lifecycle
  // --------------------------------------------------------------------------
  @override
  void initState() {
    super.initState();
    hotkeyCoordinator = HotkeyCoordinator(onEvent: handler.handle);
    _initState();
  }

  @override
  void dispose() {
    _dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LauncherWarmup(child: _build(context));
  }

  // --------------------------------------------------------------------------
  // Triggers / Listeners
  // --------------------------------------------------------------------------

  @override
  Future<void> onQuickMenuToggled(bool visible, QuickMenuPage type) => _onQuickMenuToggled(visible, type);
  @override
  Future<void> onQuickMenuMaybePop() {
    _dismissQuickMenuPopup();
    return Future<void>.value();
  }

  void _dismissQuickMenuPopup() {
    if (!mounted) return;
    final NavigatorState navigator = Navigator.of(context);
    // QuickMenu pages are rebuilt within the root route; popup sheets and
    // dialogs are routes above it. Stop at the root so QuickMenu itself stays
    // mounted while any open popup routes are removed.
    navigator.popUntil((Route<dynamic> route) => route.isFirst); // this crash issue, might.
  }

  @override
  Future<void> onQuickMenuSwitchedPage(QuickMenuPage newType, QuickMenuPage oldType, bool visible) =>
      _onQuickMenuSwitchedPage(newType, oldType, visible);

  @override
  Future<void> onQuickMenuVisible(QuickMenuPage type, bool center) => _onQuickMenuVisible(type, center);

  @override
  void onQuickActionExecute(String actionName) => _onQuickActionExecute(actionName);

  @override
  void requestQuickMenuFocus() => _requestQuickMenuFocus(focusWindow: true);

  @override
  void onWindowFocus() => _onWindowFocus();

  @override
  void onWindowMoved() => _onWindowMoved();

  @override
  void onWindowResize() => _onWindowResize();

  @override
  void onWindowResized() => _onWindowResized();

  @override
  Future<void> refreshQuickMenu() async => _refreshQuickMenu();

  @override
  void onWindowBlur() => _onWindowBlur();

  @override
  void onForegroundWindowChanged(int hWnd) => _onForegroundWindowChanged(hWnd);

  @override
  void onHotKeyEvent(HotkeyEvent hotkeyInfo) {
    // WindowsHotkeyService forwards this event through the neutral coordinator.
    // Keep the legacy listener attached for the other native event families.
  }

  @override
  void onViewsEvent(ViewsAction action, int hWnd) {}

  @override
  void onQuickClickEvent(String eventName, Map<String, String> params) {}

  @override
  void onKeyVizEvent(KeyVizEvent event) {}

  @override
  void onMouseGesture(String button, String pattern, int durationMs) {}
  @override
  void onDisplayChange(MonitorEvent hotkeyInfo) => _onDisplayChange(hotkeyInfo);

  @override
  void onTricktivityEvent(String action, String info) => trk.onTrktivityEvent(action, info);

  @override
  void onWinEventReceived(int hWnd, WinEventType type) => trk.onWinEventReceived(hWnd, type);

  // --------------------------------------------------------------------------
  // Private Implementations
  // --------------------------------------------------------------------------
  void _initState() {
    if (Globals.isStandaloneLauncher) {
      QuickMenuFunctions.isQuickMenuVisible = true;
      Globals.quickMenuPage = QuickMenuPage.launcher;
      QuickMenuFunctions.addListener(this);
      WindowManager.instance.addListener(this);
      QuickMenuFunctions.syncSelectedBackdrop();
      Globals.changingPages = false;
      _initializeWindowSize();
      Debug.add("Standalone launcher: init");
      return;
    }
    if (user.libreStats) unawaited(LibreStatsService.instance.refresh());
    NativeHooks.unHook();
    NativeHooks.addListener(this);
    _quickSnapEvents = QuickSnapService.instance.events.listen(_onQuickSnapEvent, onError: (_) {});
    unawaited(hotkeyCoordinator.start());
    QuickMenuFunctions.addListener(this);
    WindowManager.instance.addListener(this);
    QuickMenuFunctions.syncSelectedBackdrop();

    unawaited(WinHotkeys.update());
    TextSnippetsManager.pushToNative();
    _startSettingsWatcher();
    unawaited(ClipboardHistoryStore.clearCache(automatic: true));
    if (user.trktivityEnabled) enableTrcktivity(user.trktivityEnabled);
    Globals.changingPages = false;
    if (user.trktivityEnabled) trk.startTimer();
    WallpaperService.instance.init();
    FileIndexer.instance.init();
    WindowLayoutSnapshots.rememberCurrentSignature();
    MouseGesturesService.instance.init();
    WinUtils.deleteOldFiles(AppPaths.cachePath('icon_cache', forWrite: true), days: 4);
    if (kDebugMode) {
      Timer(const Duration(milliseconds: 2000), () async {
        final Size size = await windowManager.getSize();
        if (size.width > 400) {
          final double width = Boxes.quickMenuWidth;
          await WindowManager.instance.setMinimumSize(Size(Globals.quickMenuSize.width, Globals.quickMenuSize.height));
          await windowManager.setMaximumSize(const Size(32767, 32767));
          await WindowManager.instance.setSize(Size(width, Globals.quickMenuSize.height));
          await WindowManager.instance.setSkipTaskbar(true);
          await WindowManager.instance.setResizable(true);
          await WindowManager.instance.setAlwaysOnTop(true);
          if (kDebugMode) await WindowManager.instance.setTitle("Tabame - Debug");
          await Win32.setMainWindowToMousePos();
        }
      });
      Win32.setWindowInvisible(false);
    }
    AllowSetForegroundWindow(GetCurrentProcessId());
    _initializeWindowSize();
    Debug.add("QuickMenu: init");
  }

  void _dispose() {
    trk.stopTimer();
    _hiddenContentClearTimer?.cancel();
    _clickThroughTimer?.cancel();
    _clearRam?.cancel();
    PaintingBinding.instance.imageCache.clear();
    NativeHooks.removeListener(this);
    unawaited(_quickSnapEvents?.cancel());
    _quickSnapEvents = null;
    unawaited(hotkeyCoordinator.stop());
    QuickMenuFunctions.removeListener(this);
    WindowManager.instance.removeListener(this);
    _quickMenuFocusRetryTimer?.cancel();
    _settingsWatchSub?.cancel();
    _settingsReloadDebounce?.cancel();
    focusNode.dispose();
  }

  /// Watches the settings folder for the Interface's reload marker and live-reloads
  /// (debounced) so hotkeys and settings changes apply without restarting the process.
  void _startSettingsWatcher() {
    // First-run keeps all defaults in memory until setup is completed. Do not
    // create or watch reload.signal before settings.json exists.
    if (!AppPaths.hasSettingsFile) return;

    final String dir = AppPaths.settingsDirectory;
    final Directory settingsDirectory = Directory(dir);
    if (!settingsDirectory.existsSync()) return;

    final File signal = File(p.join(dir, 'reload.signal'));
    if (!signal.existsSync()) signal.writeAsStringSync("0"); // ensure the watch target exists
    _settingsWatchSub =
        Directory(dir).watch(events: FileSystemEvent.modify | FileSystemEvent.create).listen((FileSystemEvent event) {
      if (!event.path.endsWith("reload.signal")) return;
      _settingsReloadDebounce?.cancel();
      _settingsReloadDebounce = Timer(const Duration(milliseconds: 400), () => unawaited(Boxes.reloadSettings()));
    });
  }

  bool get _canFocusQuickMenu {
    if (!mounted) return false;
    if (!QuickMenuFunctions.isQuickMenuVisible) return false;
    if (Globals.quickMenuPage != QuickMenuPage.quickMenu) return false;
    if (Navigator.of(context).canPop()) return false;
    return true;
  }

  void _requestQuickMenuFocus({bool focusWindow = false}) {
    void requestFocusIfNeeded() {
      if (!_canFocusQuickMenu) return;
      if (focusWindow) unawaited(windowManager.focus());
      if (!focusNode.hasPrimaryFocus) {
        focusNode.requestFocus();
      }
    }

    requestFocusIfNeeded();
    WidgetsBinding.instance.addPostFrameCallback((_) => requestFocusIfNeeded());
    _quickMenuFocusRetryTimer?.cancel();
    _quickMenuFocusRetryTimer = Timer(const Duration(milliseconds: 120), requestFocusIfNeeded);
  }

  void _initializeWindowSize() {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      // WidgetsBinding.instance.reassembleApplication(); // <- This
      await windowManager.setTitleBarStyle(TitleBarStyle.hidden);
      if (Globals.isStandaloneLauncher) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await windowManager.setAsFrameless();
        await windowManager.setHasShadow(false);
        await windowManager.setAsFrameless();
        Win32.setCenter(useMouse: true);
        Win32.setWindowInvisible(false);
      }
      if (!mounted) return;
      await windowManager.setAsFrameless();
      WinUtils.fixDrawBug(delay: const Duration(milliseconds: 200));
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Force layout recalculation on first frame
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  Future<void> _onQuickSnapEvent(PlatformQuickSnapEvent event) async {
    final QuickSnapService service = QuickSnapService.instance;
    switch (event.type) {
      case PlatformQuickSnapEventType.open:
        if (!user.quickSnapOverlay) return;
        if (Boxes.quickGrids.isEmpty && !user.quickSnapGrid) return;
        _dismissQuickMenuPopup();
        if (!mounted) return;
        final PlatformMonitor? monitor = await MonitorService.instance.cursorMonitor();
        if (monitor == null) return;
        _quickSnapOverlayState = await service.prepareOverlay(monitor);
        if (mounted) setState(() => Globals.quickMenuPage = QuickMenuPage.quickSnap);
      case PlatformQuickSnapEventType.moveEnd:
        if (Globals.quickMenuPage != QuickMenuPage.quickSnap) return;
        if (mounted) setState(() => Globals.quickMenuPage = QuickMenuPage.quickMenu);
        final PlatformQuickSnapOverlayState? state = _quickSnapOverlayState;
        _quickSnapOverlayState = null;
        await service.restoreOverlay(state);
      case PlatformQuickSnapEventType.moveStart:
      case PlatformQuickSnapEventType.selecting:
      case PlatformQuickSnapEventType.selected:
      case PlatformQuickSnapEventType.switchUp:
      case PlatformQuickSnapEventType.switchDown:
        break;
    }
  }

  DateTime lastTimeShown = DateTime.now();
  Timer? fixTheDrawBug;
  int fixTheDrawBugTicks = 0;
  Future<void> _onQuickMenuToggled(bool visible, QuickMenuPage type) async {
    if (visible && type == QuickMenuPage.quickMenu && user.libreStats) {
      unawaited(LibreStatsService.instance.refresh());
    }
    if (visible == false) {
      fixTheDrawBug?.cancel();
      fixTheDrawBugTicks = 0;
    }
    if (type == QuickMenuPage.quickMenu) {
      fixTheDrawBug?.cancel();
      fixTheDrawBug = Timer.periodic(const Duration(milliseconds: 500), (_) {
        if (fixTheDrawBugTicks > 7) {
          fixTheDrawBugTicks = 0;
          fixTheDrawBug?.cancel();
          return;
        }
        fixTheDrawBugTicks++;
        WinUtils.fixDrawBug();
      });
    }
    user.launcherSearchText = "";
    Globals.clearQuickMenuSearchInput();
    unixVisible = DateTime.now().millisecondsSinceEpoch;
    _hiddenContentClearTimer?.cancel();
    _hiddenContentClearTimer = null;
    if (visible) {
      Globals.quickMenuPage = type;
      _clickThroughTimer?.cancel();
      _clickThroughTimer = Timer.periodic(const Duration(milliseconds: 50), (Timer _) => _clickThroughTick());
      // } else if (user.keepPopupsOpen && mounted && Navigator.of(context).canPop()) {
      //   // Only retain the widget tree when an open sheet or dialog needs its state.
      //   _hiddenContentClearTimer = Timer(_hiddenContentRetention, () {
      //     _hiddenContentClearTimer = null;
      //     if (!mounted || QuickMenuFunctions.isQuickMenuVisible) return;
      //     setState(() => Globals.quickMenuPage = QuickMenuPage.empty);
      //   });
      // }
    } else {
      _clickThroughTimer?.cancel();
      _clickThroughTimer = null;
      _clickThroughTick();
      Globals.quickMenuPage = QuickMenuPage.quickMenu;
      // Globals.quickMenuPage = QuickMenuPage.empty;
    }
    QuickMenuFunctions.resetKeyboardSelection();

    if (visible) {
      // ShowWindow(Win32.hWnd, SW_SHOW);
      // PaintingBinding.instance.imageCache.clear();

      // Page switches dismiss popups in _onQuickMenuSwitchedPage. This handles
      // the separate focus-loss setting.
      final bool popupExpired = DateTime.now().difference(lastTimeShown) >= _hiddenContentRetention;
      final bool dismissPopup =
          user.hideTabameOnUnfocus && !user.keepPopupOpenOnDemand && (!user.keepPopupsOpen || popupExpired);
      if (dismissPopup) _dismissQuickMenuPopup();
      if (!mounted) return;
      if (Globals.quickMenuPage == QuickMenuPage.launcher) {
        user.launcherSearchText = "";
        await WindowManager.instance.setSize(Size(Boxes.launcherSizeWidth, Globals.launcherSize.height));
        await windowManager.center();
        await windowManager.focus();
        if (mounted) setState(() {});
      } else if (Globals.quickMenuPage == QuickMenuPage.quickMenu) {
        if (mounted) setState(() {});
        _requestQuickMenuFocus(focusWindow: true);
        final Offset position = Win32.getPosition();
        if (position.dx < -99) {
          didNotResizedOnLastState = true;
        } else {
          final ({int height, int width}) size = Win32.getSize();
          if (size.width != Boxes.quickMenuWidth) {
            await WindowManager.instance.setSize(Size(Boxes.quickMenuWidth, Globals.quickMenuSize.height));
          }
        }
      } else if (mounted) {
        setState(() {});
      }
    } else {
      PaintingBinding.instance.imageCache.clear(); // <- this
      PaintingBinding.instance.imageCache.clearLiveImages(); // <- this
      QuickMenuFunctions.syncSelectedBackdrop();
      lastTimeShown = DateTime.now();
      // FocusScope.of(context).unfocus();
      tryPop = true;
      user.launcherSearchText = "";
      Globals.clearQuickMenuSearchInput();
      try {
        if (mounted) setState(() {});
      } catch (_) {}
      // await Future<void>.delayed(const Duration(milliseconds: 10));
      SetProcessWorkingSetSize(GetCurrentProcess(), -1, -1);
      // EmptyWorkingSet(GetCurrentProcess());
    }
  }

  Timer? _clearRam;
  void clearRAM() {
    EmptyWorkingSet(GetCurrentProcess());
    // _clearRam?.cancel();
    // _clearRam = Timer(const Duration(seconds: 10), () {
    //   if (!QuickMenuFunctions.isQuickMenuVisible) EmptyWorkingSet(GetCurrentProcess());
    // });
  }

  Future<void> _onQuickMenuSwitchedPage(QuickMenuPage newType, QuickMenuPage oldType, bool visible) async {
    _dismissQuickMenuPopup();
    if (!mounted) return;
    Win32.setWindowInvisible(true);
    if (oldType == QuickMenuPage.quickClick) {
      WinUtils.makeWindowClickThrough(false);
      _isClickThroughActive = false; // keep the poller's cache in sync
    }

    if (visible && newType == QuickMenuPage.quickClick) {
      await QuickClickOverlay.prepareWindowForCurrentMonitor();
    }

    Globals.quickMenuPage = newType;
    if (mounted) setState(() {});
  }

  Future<void> _onQuickMenuVisible(QuickMenuPage type, bool center) async {
    tryPop = false;
    if (type != QuickMenuPage.quickClick) {
      Win32.activateWindow(Win32.hWnd);
    }
    Globals.quickMenuPage = type;
    if (type == QuickMenuPage.quickMenu) {
      WinUtils.makeWindowClickThrough(false);
      _isClickThroughActive = false; // keep the poller's cache in sync
      final ({int height, int width}) size = Win32.getSize();
      if (size.width != Boxes.quickMenuWidth) {
        WindowManager.instance.setSize(Size(Boxes.quickMenuWidth, Globals.quickMenuSize.height));
      }
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        _requestQuickMenuFocus(focusWindow: true);
      });
    }
    // QuickMenuFunctions has already made the window transparent. Keep it on
    // screen while the resize workaround repairs the first frame.
    await WinUtils.fixDrawBug(delay: const Duration(milliseconds: 10));
  }

  void _onQuickActionExecute(String actionName) {
    if (actionName == "page:launcher") {
      Globals.quickMenuPage = QuickMenuPage.launcher;
      if (mounted) setState(() {});
    }
  }

  void _onWindowFocus() {
    // Suspending/resuming keeps the existing Flutter focus and plugin UI.
    if (QuickMenuFunctions.isLauncherStatePreserved) return;
    if (kReleaseMode) QuickMenuFunctions.isQuickMenuVisible = true;
    // Do not steal focus from the Launcher's TextField when it is active.
    if (Globals.quickMenuPage == QuickMenuPage.launcher) {
      QuickMenuFunctions.requestQuickMenuFocus();
    } else {
      _requestQuickMenuFocus();
    }
    setState(() {});
  }

  void _onWindowMoved() {
    final Offset position = Win32.getPosition();
    if (QuickMenuFunctions.isLauncherStatePreserved) {
      // A restored launcher can be on a monitor to the left of the primary one.
      QuickMenuFunctions.isQuickMenuVisible = position != const Offset(-99999, -99999);
      return;
    }
    if (position.dx < -99) {
      QuickMenuFunctions.isQuickMenuVisible = false;
    } else {
      QuickMenuFunctions.isQuickMenuVisible = true;
    }
  }

  @override
  void onWindowMaximize() {
    if (Globals.quickMenuPage == QuickMenuPage.launcher || Globals.quickMenuPage == QuickMenuPage.quickMenu) {
      windowManager.restore();
    }
  }

  void _onWindowResize() {
    isresizing = true;
  }

  void _onWindowResized() async {
    if (isresizing == false) return;
    isresizing = false;
    final Size size = await windowManager.getSize();
    if (Globals.quickMenuPage == QuickMenuPage.launcher) {
      if (Globals.isLauncherPluginActive == true) return;
      Boxes.launcherSizeWidth = size.width;
      Boxes.updateSettings("launcherSizeWidth", size.width);
    } else {
      Boxes.quickMenuWidth = size.width;
      Boxes.updateSettings("quickMenuWidth", size.width);
    }
  }

  void _refreshQuickMenu() {
    if (mounted) setState(() {});
  }

  void _onWindowBlur() async {}

  void _onForegroundWindowChanged(int hWnd) {
    if (hWnd != Win32.hWnd) Globals.lastFocusedWinHWND = hWnd;
    if (user.hookedWins.containsKey(hWnd)) {
      for (int win in user.hookedWins[hWnd]!) {
        if (Win32.winExists(win)) {
          Win32.surfaceWindow(win);
        } else {
          user.hookedWins[hWnd]?.remove(win);
        }
      }
      Win32.surfaceWindow(hWnd);
    }
    if (!kReleaseMode && !Globals.debugHotkeys) return;
    bool setting = false;
    if (Boxes.defaultVolume.isNotEmpty) {
      final int wW = WindowWatcher.list.indexWhere((Window element) => element.hWnd == hWnd);
      for (DefaultVolume def in Boxes.defaultVolume) {
        if (def.type == "exe") {
          String stringCheck = "";
          switch (def.type) {
            case "exe":
              stringCheck = wW > -1 ? WindowWatcher.list.elementAt(wW).process.exe : Win32.getWindowExePath(hWnd);
              break;
            case "class":
              stringCheck = wW > -1 ? WindowWatcher.list.elementAt(wW).process.className : Win32.getClass(hWnd);
              break;
            case "title":
              stringCheck = wW > -1 ? WindowWatcher.list.elementAt(wW).title : Win32.getTitle(hWnd);
              break;
          }
          if (RegExp(def.match, caseSensitive: false).hasMatch(stringCheck)) {
            if (user.volumeSetBack) {
              AudioSystemService.instance.getVolume(AudioDeviceType.output).then((double value) {
                previousVolume = value;
                AudioSystemService.instance.setVolume(AudioDeviceType.output, def.volume / 100);
              });
            } else {
              AudioSystemService.instance.setVolume(AudioDeviceType.output, def.volume / 100);
            }
            break;
          }
        }
      }
      if (setting == false && previousVolume != 0.0) {
        AudioSystemService.instance.setVolume(AudioDeviceType.output, previousVolume);
        previousVolume = 0.0;
      }
    }
    if (user.hideTabameOnUnfocus &&
        QuickMenuFunctions.isQuickMenuVisible &&
        Globals.quickMenuPage == QuickMenuPage.quickMenu &&
        !QuickMenuFunctions.isHeldOpen) {
      // Added Date to block quick flash.
      if (DateTime.now().millisecondsSinceEpoch - QuickMenuFunctions.shownTime > 300) {
        QuickMenuFunctions.hideQuickMenu();
        Future<void>.delayed(const Duration(milliseconds: 100), () => QuickMenuFunctions.hideQuickMenu());
      }
    }
  }

  void _onDisplayChange(MonitorEvent hotkeyInfo) {
    Monitor.fetchMonitors();
    WindowLayoutSnapshots.onDisplayChanged();
    Future<void>.delayed(const Duration(milliseconds: 700), () {
      if (user.hideTaskbarOnStartup) WinUtils.toggleTaskbar(visible: false);
    });
  }

  // --------------------------------------------------------------------------
  // Click-through-when-outside-content
  // --------------------------------------------------------------------------

  /// Runs on a poller: makes the window pass clicks through to whatever is
  /// behind it whenever the cursor is over the empty transparent area, and
  /// reclaims them when the cursor returns to the real content. Uses a global
  /// cursor read (not Flutter hover) because a click-through window receives no
  /// pointer events, so re-entry must be detected from the OS cursor position.
  void _clickThroughTick() {
    if (!mounted) return;
    final QuickMenuPage page = Globals.quickMenuPage;
    final bool applicable =
        QuickMenuFunctions.isQuickMenuVisible && (page == QuickMenuPage.quickMenu || page == QuickMenuPage.launcher);

    if (!applicable) {
      // Undo only click-through we enabled, and never on pages that own the
      // window style themselves (quickClick stays click-through, quickSnap uses
      // a layered window).
      if (_isClickThroughActive && page != QuickMenuPage.quickClick && page != QuickMenuPage.quickSnap) {
        _setClickThrough(false);
      }
      return;
    }

    // A modal (a pushed route) draws a full-window barrier on top of the base
    // content, so the whole window must stay interactive – otherwise clicks on
    // the barrier outside the underlying content rect would pass through.
    if (Navigator.maybeOf(context)?.canPop() ?? false) {
      _setClickThrough(false);
      return;
    }

    _setClickThrough(!_isCursorOverContent());
  }

  void _setClickThrough(bool value) {
    if (_isClickThroughActive == value) return;
    _isClickThroughActive = value;
    WinUtils.makeWindowClickThrough(value);
  }

  /// True when the physical cursor is inside the laid-out content rectangle.
  /// Defaults to `true` (interactive) when the content isn't measurable yet, so
  /// we never accidentally make live content click-through.
  bool _isCursorOverContent() {
    final BuildContext? ctx = _contentKey.currentContext;
    if (ctx == null) return true;
    final RenderObject? renderObject = ctx.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return true;

    final double dpr = MediaQuery.of(ctx).devicePixelRatio;
    final Offset topLeft = renderObject.localToGlobal(Offset.zero);
    final Size size = renderObject.size;

    final ({int x, int y}) origin = Win32.clientToScreen(Win32.hWnd, 0, 0);
    final double left = origin.x + topLeft.dx * dpr;
    final double top = origin.y + topLeft.dy * dpr;
    final double right = left + size.width * dpr;
    final double bottom = top + size.height * dpr;

    final ({int x, int y}) cursor = Win32.getCursorPosRaw();
    return cursor.x >= left && cursor.x <= right && cursor.y >= top && cursor.y <= bottom;
  }

  Widget _build(BuildContext context) {
    tryPop = false;
    if (Globals.changingPages) {
      return const SizedBox(width: 10);
    }
    if (kReleaseMode) {
      return FutureBuilder<int>(
        future: quickMenuWindow,
        builder: (BuildContext x, AsyncSnapshot<Object?> snapshot) {
          if (!snapshot.hasData) return const SizedBox(width: 10);
          return _mainWidget(context);
        },
      );
    }
    return FutureBuilder<int>(
      future: quickMenuWindow,
      builder: (BuildContext x, AsyncSnapshot<Object?> snapshot) {
        if (!snapshot.hasData) return const SizedBox(width: 10);
        return FutureBuilder<int>(
          future: Future<int>.delayed(const Duration(seconds: 1), () => 1),
          builder: (BuildContext x, AsyncSnapshot<Object?> snapshot) {
            if (!snapshot.hasData) return const SizedBox(width: 10);
            return _mainWidget(context);
          },
        );
      },
    );
  }

  Widget _mainWidget(BuildContext context) {
    // if (Globals.quickMenuPage == QuickMenuPage.empty) return Container();

    switch (Globals.quickMenuPage) {
      case QuickMenuPage.quickMenu:
      case QuickMenuPage.launcher:
        break;
      default:
        Navigator.of(context).maybePop();
    }
    switch (Globals.quickMenuPage) {
      case QuickMenuPage.quickSnap:
        return _withParkedLauncher(const ViewsScreen(), fit: StackFit.passthrough);
      case QuickMenuPage.quickClick:
        return _withParkedLauncher(const QuickClickOverlay(), fit: StackFit.passthrough);
      case QuickMenuPage.fancyShotLive:
        return _withParkedLauncher(const FancyShotCaptureWidget(freezeMode: false), fit: StackFit.passthrough);
      case QuickMenuPage.fancyShotFreeze:
        return _withParkedLauncher(const FancyShotCaptureWidget(freezeMode: true), fit: StackFit.passthrough);
      case QuickMenuPage.emojiPicker:
        return _withParkedLauncher(const EmojiPage(), fit: StackFit.passthrough);
      default:
        break;
    }
    return Focus(
      focusNode: focusNode,
      autofocus: true,
      onKeyEvent: (FocusNode node, KeyEvent keyEvent) {
        final QuickMenuPage currentPage = Globals.quickMenuPage;
        final String? searchKey = _searchCharacterFromKeyEvent(keyEvent);

        // 1. When the Launcher is active, let the TextField own all input natively.
        //    We only buffer characters while QuickMenu still has primary focus
        //    during the handoff to the Launcher's TextField.
        if (currentPage == QuickMenuPage.launcher) {
          if (searchKey != null && focusNode.hasPrimaryFocus) {
            Globals.queueQuickMenuSearchInput(searchKey);
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        }

        // 2. Global Escape logic
        if (keyEvent.physicalKey == PhysicalKeyboardKey.escape) {
          if (keyEvent is KeyUpEvent) {
            //if (!Navigator.of(context).canPop()) {
            // Navigator.of(context).pop();
            // } else {
            Future<void>(() async {
              await QuickMenuFunctions.hideQuickMenu();
              Win32.activateWindow(Globals.lastFocusedWinHWND);
            });
            //}
          }
          //_requestQuickMenuFocus(focusWindow: true);
          return KeyEventResult.handled;
        }
        // CTRL + H shortcut
        if (keyEvent.logicalKey == LogicalKeyboardKey.keyH && HardwareKeyboard.instance.isControlPressed) {
          if (keyEvent is KeyDownEvent) {
            user.hideTabameOnUnfocus = !user.hideTabameOnUnfocus;
            if (mounted) setState(() {});
          }
          return KeyEventResult.handled;
        }

        // 3. Quick Menu interactions (Navigation and Search initiation)
        // Initiate search on any character key → transition to launcher
        if (searchKey != null) {
          Globals.quickMenuPage = QuickMenuPage.launcher;
          Globals.queueQuickMenuSearchInput(searchKey);
          if (mounted) setState(() {});
          return KeyEventResult.handled;
        }

        // Navigation (Down keys only)
        if (keyEvent is KeyDownEvent) {
          final PhysicalKeyboardKey key = keyEvent.physicalKey;
          if (key == PhysicalKeyboardKey.arrowUp) {
            QuickMenuFunctions.onVerticalArrow(true);
            if (mounted) setState(() {});
            return KeyEventResult.handled;
          }
          if (key == PhysicalKeyboardKey.arrowDown) {
            QuickMenuFunctions.onVerticalArrow(false);
            if (mounted) setState(() {});
            return KeyEventResult.handled;
          }
          if (key == PhysicalKeyboardKey.enter) {
            QuickMenuFunctions.onEnter();
            return KeyEventResult.handled;
          }
        }

        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTap: () {
          if (user.hideTabameOnUnfocus && QuickMenuFunctions.isQuickMenuVisible) {
            QuickMenuFunctions.hideQuickMenu();
          }
        },
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: Align(
            alignment: Alignment.topLeft,
            child: Stack(
              children: <Widget>[
                if (user.customSpash != "") Positioned(child: Image.file(File(user.customSpash), height: 30), left: 10),
                Padding(
                  padding: const EdgeInsets.all(10) +
                      EdgeInsets.only(top: Globals.quickMenuPage == QuickMenuPage.launcher ? 0 : 20),
                  child: DragToResizeArea(
                    resizeEdgeSize: 5,
                    enableResizeEdges: <ResizeEdge>[ResizeEdge.right],
                    child: GestureDetector(
                      onTap: () {},
                      child: Container(
                        key: _contentKey,
                        color: Colors.transparent,
                        child: MouseRegion(
                          onEnter: (PointerEnterEvent event) async {
                            Globals.isWindowActive = true;
                            // AllowSetForegroundWindow(pid);
                            if (Globals.quickMenuPage == QuickMenuPage.quickMenu) {
                              // Win32.activateWindow(Win32.hWnd);
                              _requestQuickMenuFocus();
                            }
                            // await WindowManager.instance.focus();
                          },
                          onHover: (PointerHoverEvent event) {
                            // Hover-to-focus is a QuickMenu convenience only. Applying it
                            // to the launcher steals focus from native dialogs opened by
                            // plugins (file/folder pickers in particular) whenever the
                            // pointer happens to remain over Tabame.
                            if (Globals.quickMenuPage != QuickMenuPage.quickMenu) return;
                            final int now = DateTime.timestamp().millisecondsSinceEpoch;
                            if (lastCheck == 0) {
                              lastCheck = now;
                              return;
                            }
                            if (now - lastCheck > 400) {
                              lastCheck = now;
                              final int hWnd = GetForegroundWindow();
                              if (hWnd != Win32.hWnd) {
                                WindowManager.instance.show();
                                WindowManager.instance.focus();
                                _requestQuickMenuFocus();
                              }
                            }
                          },
                          onExit: (PointerExitEvent event) {
                            Globals.isWindowActive = false;
                            lastCheck = 0;
                          },
                          child: Globals.quickMenuPage == QuickMenuPage.launcher
                              ? _launcherHost(visible: true)
                              : _withParkedLauncher(LoadQuickMenuDesign(key: Globals.quickMenuKey)),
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

  Widget _launcherHost({required bool visible}) => LauncherTabsHost(key: _launcherHostKey, visible: visible);

  /// With a saved session the launcher stays mounted, hidden, while [page] is
  /// shown, so its tabs, plugins and workspaces resume when it reopens.
  /// Otherwise the launcher is disposed as soon as another page replaces it.
  Widget _withParkedLauncher(Widget page, {StackFit fit = StackFit.loose}) {
    if (!LauncherSession.instance.keepsLauncherAlive) return page;
    // A parked host is offstage: it takes no space, paints nothing and
    // ignores pointers, so [page] lays out exactly as it would alone.
    return Stack(fit: fit, children: <Widget>[page, _launcherHost(visible: false)]);
  }

  String? _searchCharacterFromKeyEvent(KeyEvent keyEvent) {
    if (keyEvent is! KeyDownEvent) return null;
    if (HardwareKeyboard.instance.isAltPressed ||
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed) {
      return null;
    }
    final String? character = keyEvent.character;
    if (character == null || character.isEmpty) return null;
    if (!RegExp(r"^[^\x00-\x1F\x7F]+$", caseSensitive: false).hasMatch(character)) {
      return null;
    }
    return character;
  }
}
