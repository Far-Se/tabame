#include "flutter_window.h"

#include <algorithm>
#include <chrono>
#include <optional>
#include <shellapi.h>
#include <string>

#include "flutter/generated_plugin_registrant.h"
#include <flutter/standard_method_codec.h>

#include "startup_manager.h"
#include "utils.h"

namespace {

constexpr UINT kWmCopyGlobalData = 0x0049;

// When the Flutter view is resized, the engine blocks for up to 100 ms
// (kWindowResizeTimeout in engine/.../windows/flutter_windows_view.cc) waiting
// for a frame at the new size. If the frame is late, the engine stops waiting
// but keeps that size as its resize target and discards every frame of a
// different size. If the view then goes back to the size the render surface
// already has (grow then shrink back, fast), the engine treats that as "no
// resize": the target never changes and every later frame is discarded.
// Input and cursors keep working, but nothing repaints, and ForceRedraw does
// nothing in that state. Only another real resize clears it.
constexpr auto kEngineResizeTimeout = std::chrono::milliseconds(100);
constexpr UINT_PTR kSurfaceRefreshTimerId = 0x54424D52;
constexpr UINT kSurfaceRefreshDelayMs = 150;
constexpr UINT kSurfaceRefreshMaxDelayMs = 2000;

bool IsCurrentProcessElevated() {
  HANDLE token = nullptr;
  if (!::OpenProcessToken(::GetCurrentProcess(), TOKEN_QUERY, &token)) {
    return false;
  }
  TOKEN_ELEVATION elevation = {};
  DWORD size = 0;
  const bool elevated =
      ::GetTokenInformation(token, TokenElevation, &elevation,
                            sizeof(elevation), &size) != FALSE &&
      elevation.TokenIsElevated != 0;
  ::CloseHandle(token);
  return elevated;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project,
                             bool initially_hidden)
    : project_(project), initially_hidden_(initially_hidden) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  // OLE drag/drop is blocked when Explorer runs normally and Tabame runs as
  // administrator. WM_DROPFILES is the Windows-supported compatibility path.
  // Keep desktop_drop as the primary implementation on every platform.
  legacy_file_drop_enabled_ = IsCurrentProcessElevated();
  if (legacy_file_drop_enabled_) {
    ::DragAcceptFiles(GetHandle(), TRUE);
    ::ChangeWindowMessageFilterEx(GetHandle(), WM_DROPFILES, MSGFLT_ALLOW,
                                  nullptr);
    ::ChangeWindowMessageFilterEx(GetHandle(), WM_COPYDATA, MSGFLT_ALLOW,
                                  nullptr);
    ::ChangeWindowMessageFilterEx(GetHandle(), kWmCopyGlobalData, MSGFLT_ALLOW,
                                  nullptr);
  }
  //TODO: Implement multiplatform fallback if native desktop_drop support is
  // unavailable on Linux or macOS.

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  startup_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "tabame/startup",
          &flutter::StandardMethodCodec::GetInstance());
  startup_channel_->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
             result) {
        startup_manager::Result native_result;
        if (call.method_name() == "isPackaged") {
          native_result = startup_manager::IsPackaged();
          if (native_result.success) {
            result->Success(flutter::EncodableValue(native_result.value ==
                                                    "true"));
          } else {
            result->Error("startup_error", native_result.error);
          }
          return;
        }

        if (call.method_name() == "getStatus") {
          native_result = startup_manager::GetStatus();
        } else if (call.method_name() == "enable") {
          native_result = startup_manager::Enable();
        } else if (call.method_name() == "disable") {
          native_result = startup_manager::Disable();
        } else {
          result->NotImplemented();
          return;
        }

        if (native_result.success) {
          result->Success(flutter::EncodableValue(native_result.value));
        } else {
          result->Error("startup_error", native_result.error);
        }
      });

  if (legacy_file_drop_enabled_) {
    // desktop_drop registers an OLE target on the Flutter child window. Lower
    // integrity Explorer processes cannot enter it, so remove it while the
    // elevated-only WM_DROPFILES bridge owns file drops.
    ::RevokeDragDrop(flutter_controller_->view()->GetNativeWindow());
  }

  native_window_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "tabame/native_window",
          &flutter::StandardMethodCodec::GetInstance());
  glass_backdrop_ = std::make_unique<GlassBackdrop>(GetHandle());
  native_window_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue> &call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "forceRedraw") {
          if (flutter_controller_) {
            flutter_controller_->ForceRedraw();
          }
          result->Success();
        } else if (call.method_name() == "refreshSurface") {
          surface_refresh_attempts_ = 0;
          RefreshRenderSurface();
          result->Success();
        } else if (call.method_name() == "setGlassEffect") {
          const auto* arguments = call.arguments()
              ? std::get_if<flutter::EncodableMap>(call.arguments()) : nullptr;
          if (arguments && glass_backdrop_ && glass_backdrop_->Update(*arguments)) {
            result->Success();
          } else {
            result->Error("glass_effect", "Unable to apply the glass surface regions.");
          }
        } else {
          result->NotImplemented();
        }
      });

  legacy_drop_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "desktop_drop",
          &flutter::StandardMethodCodec::GetInstance());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    if (!initially_hidden_) {
      this->Show();
    }
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

bool FlutterWindow::ResizeFlutterView(int width, int height) {
  HWND view = flutter_controller_->view()->GetNativeWindow();
  const auto start = std::chrono::steady_clock::now();
  // Sends WM_SIZE to the view synchronously; the engine blocks inside it.
  ::SetWindowPos(view, nullptr, 0, 0, width, height,
                 SWP_NOMOVE | SWP_NOZORDER | SWP_NOOWNERZORDER |
                     SWP_NOACTIVATE);
  return std::chrono::steady_clock::now() - start < kEngineResizeTimeout;
}

// Gives the engine a real resize without touching the host window: the view
// grows by a pixel or two (the host clips child windows, so nothing on screen
// moves). Once the engine has presented a frame at that size, the view goes
// back to the client area size. The render surface is then a different size
// from the client area, so that second step is a real resize too, and the
// engine's target ends up at the size the framework actually renders.
void FlutterWindow::RefreshRenderSurface() {
  if (refreshing_surface_ || !flutter_controller_ ||
      !flutter_controller_->view()) {
    return;
  }
  HWND host = GetHandle();
  ::KillTimer(host, kSurfaceRefreshTimerId);

  const RECT client = GetClientArea();
  const int width = client.right - client.left;
  const int height = client.bottom - client.top;
  if (width <= 0 || height <= 0) {
    // Minimized: the next restore resizes the view anyway.
    surface_refresh_attempts_ = 0;
    return;
  }

  refreshing_surface_ = true;
  RECT view_rect = {};
  ::GetClientRect(flutter_controller_->view()->GetNativeWindow(), &view_rect);
  // Pick a height the view doesn't already have, or no WM_SIZE is sent.
  const int grown_height =
      view_rect.bottom - view_rect.top == height + 1 ? height + 2 : height + 1;

  if (ResizeFlutterView(width, grown_height)) {
    ResizeFlutterView(width, height);
    surface_refresh_attempts_ = 0;
  } else {
    // The frame was late. Shrinking back now would cause the stall this is
    // fixing, so stay 1-2 px taller (clipped, invisible) and retry later.
    ++surface_refresh_attempts_;
    const UINT delay = std::min<UINT>(
        kSurfaceRefreshDelayMs << std::min(surface_refresh_attempts_, 4),
        kSurfaceRefreshMaxDelayMs);
    ::SetTimer(host, kSurfaceRefreshTimerId, delay, nullptr);
  }
  refreshing_surface_ = false;
}

void FlutterWindow::ScheduleRenderSurfaceRefresh(UINT delay_ms) {
  surface_refresh_attempts_ = 0;
  ::SetTimer(GetHandle(), kSurfaceRefreshTimerId, delay_ms, nullptr);
}

void FlutterWindow::OnDestroy() {
  if (GetHandle()) {
    ::KillTimer(GetHandle(), kSurfaceRefreshTimerId);
  }
  glass_backdrop_.reset();
  startup_channel_.reset();
  native_window_channel_.reset();
  if (legacy_file_drop_enabled_) {
    ::DragAcceptFiles(GetHandle(), FALSE);
  }
  legacy_drop_channel_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Run before plugin dispatch: window_manager may consume these messages.
  if (glass_backdrop_) {
    switch (message) {
      case WM_WINDOWPOSCHANGED:
      case WM_SHOWWINDOW:
      case WM_SIZE:
      case WM_ACTIVATE:
      case WM_STYLECHANGED:
        glass_backdrop_->Sync();
        break;
      case WM_DWMCOMPOSITIONCHANGED:
      case WM_SETTINGCHANGE:
      case WM_THEMECHANGED:
        glass_backdrop_->RefreshTheme();
        break;
    }
  }
  if (message == WM_TIMER && wparam == kSurfaceRefreshTimerId) {
    RefreshRenderSurface();
    return 0;
  }
  if (message == WM_DROPFILES) {
    const HDROP drop = reinterpret_cast<HDROP>(wparam);
    POINT point = {};
    ::DragQueryPoint(drop, &point);

    flutter::EncodableList paths;
    const UINT count = ::DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
    paths.reserve(count);
    for (UINT index = 0; index < count; ++index) {
      const UINT length = ::DragQueryFileW(drop, index, nullptr, 0);
      std::wstring path(length + 1, L'\0');
      if (::DragQueryFileW(drop, index, path.data(), length + 1) == 0) {
        continue;
      }
      path.resize(length);
      paths.emplace_back(Utf8FromUtf16(path.c_str()));
    }
    ::DragFinish(drop);

    if (legacy_drop_channel_ && !paths.empty()) {
      legacy_drop_channel_->InvokeMethod(
          "entered", std::make_unique<flutter::EncodableValue>(
                         flutter::EncodableList{
                             flutter::EncodableValue(double(point.x)),
                             flutter::EncodableValue(double(point.y))}));
      legacy_drop_channel_->InvokeMethod(
          "performOperation",
          std::make_unique<flutter::EncodableValue>(std::move(paths)));
    }
    return 0;
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
    case WM_SETFOCUS:
      if (GetKeyState(VK_MENU) < 0) {
        // ALT is stuck down, simulate release
        keybd_event(VK_MENU, 0, KEYEVENTF_KEYUP, 0);
      }
      break;
    case WM_SYSCOMMAND:
      if ((wparam & 0xFFF0) == SC_KEYMENU) {
        return 0; // suppress Alt-triggered system/menu activation
      }
      break;
    

    case WM_SYSCHAR:
    case WM_SYSDEADCHAR:
    case WM_SYSKEYUP:
    case WM_SYSKEYDOWN:
      return 0;

    case WM_SIZE: {
      // Win32Window resizes the Flutter view here. If the engine gave up
      // waiting for the resized frame, a quick resize back can stall the
      // view, so check on it once resizing settles.
      const auto start = std::chrono::steady_clock::now();
      const LRESULT result =
          Win32Window::MessageHandler(hwnd, message, wparam, lparam);
      if (std::chrono::steady_clock::now() - start >= kEngineResizeTimeout) {
        ScheduleRenderSurfaceRefresh(kSurfaceRefreshDelayMs);
      }
      return result;
    }
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
