#include "flutter_window.h"

#include <flutter/standard_method_codec.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"

namespace {
constexpr UINT kStartWindowDrag = WM_APP + 3;

void ShutdownEngine() {
  if (auto module = ::GetModuleHandleW(L"driftless_ffi.dll")) {
    using Shutdown = void (*)();
#pragma warning(suppress : 4191)
    auto shutdown = reinterpret_cast<Shutdown>(
        ::GetProcAddress(module, "driftless_shutdown_engine"));
    if (shutdown) {
      shutdown();
    }
  }
}
}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project,
                             bool start_minimized)
    : project_(project), start_minimized_(start_minimized) {}

FlutterWindow::~FlutterWindow() {
  if (GetHandle() || flutter_controller_) {
    Destroy();
  }
}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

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
  if (!SetChildContent(flutter_controller_->view()->GetNativeWindow())) {
    return false;
  }

  window_channel_ = std::make_unique<flutter::MethodChannel<>>(
      flutter_controller_->engine()->messenger(), "com.driftless.app/window",
      &flutter::StandardMethodCodec::GetInstance());
  window_channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) {
        HWND window = GetHandle();
        const auto& method = call.method_name();
        if (!window) {
          result->Error("window_unavailable");
          return;
        }
        if (method == "isMaximized") {
          result->Success(flutter::EncodableValue(maximized_));
          return;
        }
        if (method == "minimize") {
          ShowWindow(window, SW_MINIMIZE);
        } else if (method == "toggleMaximize") {
          ShowWindow(window, IsZoomed(window) ? SW_RESTORE : SW_MAXIMIZE);
        } else if (method == "close") {
          PostMessage(window, WM_CLOSE, 0, 0);
        } else if (method == "startDrag") {
          // Enter the native move loop after this method call has returned.
          PostMessage(window, kStartWindowDrag, 0, 0);
        } else {
          result->NotImplemented();
          return;
        }
        result->Success();
      });

  flutter_controller_->engine()->SetNextFrameCallback([this]() {
    if (!start_minimized_) {
      Show();
    }
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (window_channel_) {
    window_channel_->SetMethodCallHandler(nullptr);
    window_channel_.reset();
  }
  maximized_ = false;
  ShutdownEngine();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == WM_CLOSE &&
      ::GetPropW(hwnd, L"DriftlessCloseToTray") != nullptr) {
    ::ShowWindow(hwnd, SW_HIDE);
    return 0;
  }
  if (message == WM_ENDSESSION && wparam) {
    ShutdownEngine();
  }
  if (message == kStartWindowDrag) {
    POINT cursor;
    if (GetCursorPos(&cursor)) {
      ReleaseCapture();
      SendMessage(hwnd, WM_NCLBUTTONDOWN, HTCAPTION,
                  MAKELPARAM(cursor.x, cursor.y));
    }
    return 0;
  }
  if (message == WM_SIZE &&
      (wparam == SIZE_MAXIMIZED || wparam == SIZE_RESTORED)) {
    const bool maximized = wparam == SIZE_MAXIMIZED;
    if (maximized_ != maximized) {
      maximized_ = maximized;
      if (window_channel_) {
        window_channel_->InvokeMethod(
            "maximizedChanged",
            std::make_unique<flutter::EncodableValue>(maximized_));
      }
    }
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
    if (message == WM_FONTCHANGE) {
      flutter_controller_->engine()->ReloadSystemFonts();
    }
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
