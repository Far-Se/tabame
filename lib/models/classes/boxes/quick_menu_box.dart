import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../../globals.dart';
import '../../settings.dart';
import '../../win32/win32.dart';
import '../../win32/win_utils.dart';
import '../saved_maps.dart';
import 'boxes_base.dart';

class QuickMenuFunctions {
  static bool isQuickMenuVisible = true;
  static bool keepOpen = false;
  static int _nativeDialogDepth = 0;
  static int _nativeDialogClosedAt = 0;

  /// How long after a native dialog closes the focus-loss checks keep ignoring
  /// foreground changes. The dialog blocks the isolate, so the events it caused
  /// arrive only after it returns.
  static const int _nativeDialogGraceMs = 800;

  /// True while a native modal dialog (file/folder picker) is open.
  static bool get isNativeDialogOpen => _nativeDialogDepth > 0;

  /// True when focus-loss checks must not hide Tabame: [keepOpen] is set, a
  /// native dialog is open, or one closed moments ago.
  static bool get isHeldOpen =>
      keepOpen ||
      _nativeDialogDepth > 0 ||
      DateTime.now().millisecondsSinceEpoch - _nativeDialogClosedAt < _nativeDialogGraceMs;

  static void beginNativeDialog() => _nativeDialogDepth++;

  static void endNativeDialog() {
    if (_nativeDialogDepth > 0) _nativeDialogDepth--;
    _nativeDialogClosedAt = DateTime.now().millisecondsSinceEpoch;
  }

  static int hiddenTime = 0;
  static int shownTime = 0;
  static int _visibilityRequest = 0;
  static Offset? _suspendedLauncherPosition;
  static FocusNode? _suspendedLauncherFocusNode;

  /// Remains true after resuming until a normal show/hide starts a new session.
  /// Native focus events must not reset focus or notify plugins in this session.
  static bool get isLauncherStatePreserved =>
      _suspendedLauncherPosition != null && Globals.quickMenuPage == QuickMenuPage.launcher;

  static bool get isLauncherSuspended => isLauncherStatePreserved && !isQuickMenuVisible;

  static void clearPreservedLauncherState() {
    _suspendedLauncherPosition = null;
    _suspendedLauncherFocusNode = null;
  }

  /// Parks the existing widget tree, including modal routes and plugin processes.
  static void suspendLauncher() {
    if (!Platform.isWindows) {
      //TODO: Implement multiplatform
      return;
    }
    if (!isQuickMenuVisible || Globals.quickMenuPage != QuickMenuPage.launcher || Globals.isStandaloneLauncher) return;

    _suspendedLauncherPosition = Win32.getPosition();
    _suspendedLauncherFocusNode = FocusManager.instance.primaryFocus;
    ++_visibilityRequest;
    isQuickMenuVisible = false;
    hiddenTime = DateTime.now().millisecondsSinceEpoch;
    Win32.setPosition(const Offset(-99999, -99999));
    Win32.activateWindow(Globals.lastFocusedWinHWND);
  }

  static void _resumeLauncher() {
    ++_visibilityRequest;
    isQuickMenuVisible = true;
    shownTime = DateTime.now().millisecondsSinceEpoch;
    Win32.setPosition(_suspendedLauncherPosition!);
    WinUtils.setWindowFullyOpaque(Win32.hWnd);
    Win32.activateWindow(Win32.hWnd);

    void restoreLauncherFocus() {
      if (!isLauncherStatePreserved || !isQuickMenuVisible) return;
      for (final QuickMenuTriggers listener in listeners) {
        if (!_listeners.contains(listener)) continue;
        listener.onLauncherResumed(_suspendedLauncherFocusNode);
      }
    }

    Future<void>.delayed(const Duration(milliseconds: 120), restoreLauncherFocus);
  }

  static int taskBarSelectedIdx = -1;

  static final ObserverList<QuickMenuTriggers> _listeners = ObserverList<QuickMenuTriggers>();

  static bool get hasListeners => _listeners.isNotEmpty;

  static List<QuickMenuTriggers> get listeners => List<QuickMenuTriggers>.from(_listeners);

  static void addListener(QuickMenuTriggers listener) => _listeners.add(listener);

  static void onEnter() {
    for (final QuickMenuTriggers listener in _listeners) {
      listener.onEnter();
    }
  }

  static void onVerticalArrow(bool up) {
    for (final QuickMenuTriggers listener in _listeners) {
      listener.onVerticalArrow(up);
    }
  }

  static Future<void> openQuickMenuWithAction(String actionName, {bool center = false, bool useSlash = true}) async {
    await toggleQuickMenu(visible: true, center: center, type: QuickMenuPage.launcher, forcePop: true);
    if (useSlash) {
      Globals.setLauncherQuickAction(actionName, replaceExisting: true);
    } else {
      Globals.setLauncherPretext(actionName, replaceExisting: true);
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
    Globals.clearQuickMenuSearchInput();
  }

  static const String defaultBackdropPath = 'resources/gradient/gradient0.jpg';

  static void syncSelectedBackdrop({String? selectedPath}) {
    final ThemeColors currentTheme = user.themeColors;
    if (currentTheme.backdropType == '') {
      user.activeBackdropPath = '';
      currentTheme.backdropPath = '';
      return;
    }

    String nextPath = selectedPath ?? currentTheme.backdropPath;
    if (currentTheme.backdropType == 'builtIn') {
      if (!nextPath.startsWith('resources/gradient/')) nextPath = defaultBackdropPath;
    } else if (currentTheme.backdropType == 'custom') {
      if (!currentTheme.backdropImages.contains(nextPath)) {
        nextPath = currentTheme.backdropImages.isEmpty ? '' : currentTheme.backdropImages.first;
      }
    } else {
      nextPath = '';
    }

    user.activeBackdropPath = nextPath;
    currentTheme.backdropPath = nextPath;
  }

  static Future<void> refreshQuickMenu() async {
    for (final QuickMenuTriggers listener in _listeners) {
      if (!_listeners.contains(listener)) continue;
      await listener.refreshQuickMenu();
    }
    return;
  }

  static void removeListener(QuickMenuTriggers listener) => _listeners.remove(listener);

  static void requestQuickMenuFocus() {
    for (final QuickMenuTriggers listener in listeners) {
      if (!_listeners.contains(listener)) continue;
      listener.requestQuickMenuFocus();
    }
  }

  static void resetKeyboardSelection() {
    taskBarSelectedIdx = -1;
  }

  static Future<void> hideQuickMenu({bool launcherActivateLastWin = true}) async {
    if (Globals.isStandaloneLauncher) {
      await windowManager.close();
      return;
    }
    if (launcherActivateLastWin && Globals.quickMenuPage == QuickMenuPage.launcher) {
      Future<void>.delayed(const Duration(milliseconds: 50), () => Win32.activateWindow(Globals.lastFocusedWinHWND));
    }
    await toggleQuickMenu(visible: false);
  }

  static Future<void> toggleQuickMenu(
      {QuickMenuPage type = QuickMenuPage.quickMenu,
      bool? visible,
      bool center = false,
      bool forceReposition = true,
      bool forcePop = false}) async {
    final bool show = visible ?? !isQuickMenuVisible;
    if (!show && (keepOpen || isNativeDialogOpen)) return;
    if (show && type == QuickMenuPage.launcher && !forcePop && isLauncherSuspended) {
      _resumeLauncher();
      return;
    }
    // Reject rapid reopens before listeners or opacity change anything.
    if (show && DateTime.now().millisecondsSinceEpoch - hiddenTime <= 150) return;
    clearPreservedLauncherState();
    final int request = ++_visibilityRequest;
    void restoreOpacity() {
      if (request == _visibilityRequest && isQuickMenuVisible) {
        WinUtils.setWindowFullyOpaque(Win32.hWnd);
      }
    }

    // A native/listener future can also stall. This timer is independent of
    // Flutter frames and prevents an async wait from leaving alpha at zero.
    final Timer? revealFallback = show
        ? Timer(const Duration(seconds: 3), () {
            if (request != _visibilityRequest || !isQuickMenuVisible) return;
            restoreOpacity();
          })
        : null;
    try {
      await _toggleQuickMenu(
        request: request,
        type: type,
        visible: show,
        center: center,
        forceReposition: forceReposition,
        forcePop: forcePop,
      );
    } finally {
      revealFallback?.cancel();
      restoreOpacity();
    }
  }

  static Future<void> _toggleQuickMenu(
      {required int request,
      required bool visible,
      QuickMenuPage type = QuickMenuPage.quickMenu,
      bool center = false,
      bool forceReposition = true,
      bool forcePop = false}) async {
    isQuickMenuVisible = visible;
    if (visible) {
      // Keep the on-screen window invisible while Flutter rebuilds and the
      // draw workaround runs. It is revealed only after the new frame is ready.
      WinUtils.setWindowFullyTransparent(Win32.hWnd);
    }
    if (!visible && !(kDebugMode && !Globals.debugHotkeys)) {
      Win32.setPosition(const Offset(-99999, -99999));
    }
    if (Globals.quickMenuPage != type) {
      for (final QuickMenuTriggers listener in listeners) {
        if (!_listeners.contains(listener)) continue;
        await listener.onQuickMenuSwitchedPage(type, Globals.quickMenuPage, visible);
        if (request != _visibilityRequest) return;
      }
    }

    for (final QuickMenuTriggers listener in listeners) {
      if (!_listeners.contains(listener)) continue;
      await listener.onQuickMenuToggled(visible, type);
      if (request != _visibilityRequest) return;
      if (forcePop) await listener.onQuickMenuMaybePop();
    }

    if (visible) {
      Globals.quickMenuPage = type;

      if (DateTime.now().millisecondsSinceEpoch - hiddenTime > 150) {
        if (type == QuickMenuPage.quickMenu) {
          triggerQuickAction("action:refreshTaskbar");
        }
        // A grow-then-shrink-back of the real window can itself leave the
        // engine discarding frames when the first frame is late; this can't.
        await Win32.refreshSurface();

        if (forceReposition) {
          if (center) {
            Win32.setCenter(useMouse: true);
          } else {
            await Win32.setMainWindowToMousePos();
          }
        }
        for (final QuickMenuTriggers listener in listeners) {
          if (!_listeners.contains(listener)) continue;
          await listener.onQuickMenuVisible(type, center);
        }

        await Win32.forceRedraw();
        if (request != _visibilityRequest || !isQuickMenuVisible) return;
        Win32.setWindowInvisible(false);
        shownTime = DateTime.now().millisecondsSinceEpoch;
      } else {
        visible = false;
      }
    } else {
      // QuickMenuState clears retained content after five minutes hidden.
      Globals.quickMenuPage = QuickMenuPage.quickMenu;
      // if (!user.keepPopupsOpen) Globals.quickMenuPage = QuickMenuPage.empty;
      await WindowManager.instance.setSize(Size(Boxes.quickMenuWidth, Globals.quickMenuSize.height));
      if (kDebugMode && !Globals.debugHotkeys) return;
      Win32.setPosition(const Offset(-99999, -99999));
      // ShowWindow(Win32.hWnd, SW_HIDE);
      hiddenTime = DateTime.now().millisecondsSinceEpoch;
    }
  }

  static void triggerQuickAction(String actionName) {
    for (final QuickMenuTriggers listener in _listeners) {
      listener.onQuickActionExecute(actionName);
    }
  }
}

// --------------------------------------------------------------------------
// QuickMenu
// --------------------------------------------------------------------------

mixin class QuickMenuTriggers {
  void onEnter() {}
  void onQuickActionExecute(String actionName) {}
  Future<void> onQuickMenuMaybePop() async {}
  Future<void> onQuickMenuSwitchedPage(QuickMenuPage newType, QuickMenuPage oldType, bool visible) async {}
  Future<void> onQuickMenuToggled(bool visible, QuickMenuPage type) async {}
  Future<void> onQuickMenuVisible(QuickMenuPage type, bool center) async {}
  void onVerticalArrow(bool up) {}
  Future<void> refreshQuickMenu() async {}
  void requestQuickMenuFocus() {}
  void onLauncherResumed(FocusNode? previousFocusNode) {}
}
