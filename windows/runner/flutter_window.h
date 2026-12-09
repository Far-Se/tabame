#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>

#include "win32_window.h"
#include "glass_backdrop.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project,
                         bool initially_hidden = false);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // Makes the engine rebuild its render surface without moving or resizing
  // the host window. See the comment above kEngineResizeTimeout.
  void RefreshRenderSurface();
  void ScheduleRenderSurfaceRefresh(UINT delay_ms);
  // Resizes only the Flutter child view. Returns true if the engine presented
  // a frame at the new size before its resize timeout.
  bool ResizeFlutterView(int width, int height);

  bool refreshing_surface_ = false;
  int surface_refresh_attempts_ = 0;

  // The project to run.
  flutter::DartProject project_;
  bool initially_hidden_ = false;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
  std::unique_ptr<GlassBackdrop> glass_backdrop_;

  // Channel used by Dart to request a forced repaint ("forceRedraw") or a
  // render surface refresh that unsticks a view that stopped repainting
  // ("refreshSurface", see Win32.refreshSurface in Dart).
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      native_window_channel_;

  // Profile-aware Run-key and MSIX StartupTask integration.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      startup_channel_;

  // Windows Explorer cannot enter an elevated OLE drop target from a normal
  // process. This channel forwards the WM_DROPFILES fallback through the
  // desktop_drop package's existing Dart event stream.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      legacy_drop_channel_;
  bool legacy_file_drop_enabled_ = false;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
