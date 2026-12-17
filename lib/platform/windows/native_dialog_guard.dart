import 'package:win32/win32.dart';

import '../../models/classes/boxes/quick_menu_box.dart';
import '../../models/win32/win32.dart';

/// Keeps Tabame on screen while a native modal dialog (file/folder picker)
/// owns the focus, and steps Tabame out of the topmost band so the dialog –
/// and any window the user switches to while browsing – can sit above it.
///
/// While the guard is active [QuickMenuFunctions.isHeldOpen] is true, so the
/// focus-loss hide checks leave the QuickMenu/Launcher alone. The hold lasts a
/// short grace period after the dialog closes: the dialog runs a modal loop
/// that blocks the Dart isolate, and the foreground-change events it produced
/// are only delivered once it returns.
class NativeDialogGuard {
  NativeDialogGuard._();

  /// Runs [showDialog] with the Tabame window as the dialog owner when the
  /// window is on screen (an owned dialog stays above it and returns focus to
  /// it on close). [showDialog] receives the owner handle, or 0 for none.
  static T run<T>(T Function(int owner) showDialog) {
    final int hWnd = Win32.hWnd;
    final bool hasWindow = hWnd != 0 && IsWindow(hWnd) != 0;
    // Hidden QuickMenu/Launcher windows are parked at -99999; centering a
    // dialog on them would put the dialog off screen too.
    final bool onScreen = hasWindow && IsWindowVisible(hWnd) != 0 && Win32.getPosition().dx > -30000;
    final bool wasTopmost = hasWindow && (GetWindowLongPtr(hWnd, GWL_EXSTYLE) & WS_EX_TOPMOST) != 0;
    final bool wasForeground = hasWindow && GetForegroundWindow() == hWnd;

    QuickMenuFunctions.beginNativeDialog();
    if (wasTopmost) _setTopmost(hWnd, false);
    try {
      return showDialog(onScreen ? hWnd : NULL);
    } finally {
      if (hasWindow && IsWindow(hWnd) != 0) {
        if (wasTopmost) _setTopmost(hWnd, true);
        if (onScreen && wasForeground && GetForegroundWindow() != hWnd && QuickMenuFunctions.isQuickMenuVisible) {
          Win32.activateWindow(hWnd);
        }
      }
      QuickMenuFunctions.endNativeDialog();
    }
  }

  static void _setTopmost(int hWnd, bool topmost) {
    SetWindowPos(hWnd, topmost ? HWND_TOPMOST : HWND_NOTOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
  }
}
