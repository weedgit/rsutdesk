#include "flutter_window.h"

#include <desktop_multi_window/desktop_multi_window_plugin.h>
#include <texture_rgba_renderer/texture_rgba_renderer_plugin_c_api.h>
#include <flutter_gpu_texture_renderer/flutter_gpu_texture_renderer_plugin_c_api.h>

#include "flutter/generated_plugin_registrant.h"

#include <flutter/event_channel.h>
#include <flutter/event_sink.h>
#include <flutter/event_stream_handler_functions.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <windows.h>
#include <dwmapi.h>

#include <optional>
#include <memory>

#include "rustdesk_taskbar.h"
#include "screen_capture_exclude.h"
#include "win32_desktop.h"

namespace {

// Team edition: current window alpha (0-255), shared by all session windows.
// Opacity is global across sessions, so a single value is sufficient.
BYTE g_team_alpha = 255;

// Minimum alpha we ever apply. A fully transparent (alpha 0) layered window is
// click-through - mouse goes to the window behind it - so at 0 the remote would
// lose input. This floor keeps the window hit-testable (so input still reaches
// the remote) while ~1% alpha looks essentially invisible.
const BYTE kTeamMinAlpha = 3;

// Make the whole window a uniform-alpha layered window via LWA_ALPHA and apply
// the current alpha. LWA_ALPHA does real OS alpha blending with the desktop
// behind it (smoothly see-through at any value, no color-key artifacts) and
// keeps the window hit-testable at every alpha - including 0 - so the remote
// session keeps mouse/keyboard control even when invisible. The whole window
// (tab bar included) fades together.
void ApplyTeamWindowAlpha(HWND native) {
  HWND root = ::GetAncestor(native, GA_ROOT);
  if (!root) return;
  LONG ex = ::GetWindowLong(root, GWL_EXSTYLE);
  if (!(ex & WS_EX_LAYERED)) {
    ::SetWindowLong(root, GWL_EXSTYLE, ex | WS_EX_LAYERED);
  }
  ::SetLayeredWindowAttributes(root, 0, g_team_alpha, LWA_ALPHA);
}

// If the window is resized between the creation of the Flutter surface and the
// present of the first frame - which is what the PowerToys FancyZones option
// "Move newly created windows to their last known zone" does - the embedder's
// resize synchronization enters kResizeStarted and from then on only presents
// frames that match the new size. A frame already generated for the old size
// is rejected, nothing schedules a matching one, and the window stays white
// until a real resize re-enters OnWindowSizeChanged, which resets the resize
// target and resends the window metrics. That is why minimize/restore heals
// it; ForceChildRefresh() below does the same programmatically.
// https://github.com/rustdesk/rustdesk/issues/6756
// https://github.com/flutter/flutter/issues/159630
//
// The timer below drives that recovery. Two subtleties, verified against the
// embedder sources (identical in 3.24.5 and 3.44.0):
// - FlutterViewController::ForceRedraw() only schedules a frame when NO resize
//   is pending (resize_status_ == kDone), so it cannot heal the wedge above.
//   It is kept as a cheap first kick for the case it was designed for: a
//   window created hidden and shown later, with nothing scheduling a frame.
// - The SetNextFrameCallback used to detect the first frame fires when a frame
//   is GENERATED (raster thread), even if the resize gate then rejects its
//   present. So it must not be the only stop condition: one final
//   ForceChildRefresh() is issued to guarantee a present at the current size.
//   Note this premise is not load-bearing, and the redundancy is deliberate:
//   if the callback in fact only fired on a successful present, then
//   first_frame_rendered_ would stay false and the timer below would keep
//   nudging until it healed.
// This also relies on HandleTopLevelWindowProc not consuming WM_TIMER (no
// plugin registers a delegate for it today).
constexpr UINT_PTR kForceRedrawTimerId = 0xFB15;
constexpr UINT kForceRedrawIntervalMs = 200;
// Give up eventually (with a log), so a genuinely stuck engine doesn't keep a
// timer alive forever. 25 * 200ms covers slow starts comfortably.
constexpr UINT kForceRedrawMaxTries = 25;
// The first ticks use the cheap ForceRedraw(); later ticks use
// ForceChildRefresh(), which may block the platform thread for up to 2x100ms
// per call (each nudge re-enters the 100ms resize wait).
constexpr UINT kForceRedrawCheapTries = 2;

// Win+Tab / shell sometimes reapplies taskbar visibility after show; refresh briefly.
constexpr UINT_PTR kStealthRefreshTimerId = 0xFB16;
constexpr UINT kStealthRefreshIntervalMs = 250;
constexpr UINT kStealthRefreshMaxTries = 16;

// A nonzero intermediate width can time out before Flutter resizes its surface.
// Restoring the old width then leaves that intermediate resize pending. Zero
// width resends metrics without creating a new resize target, as in the plugin.
void ForceChildRefresh(HWND child) {
  if (!child) {
    return;
  }
  // FancyZones can queue a hide before the Flutter view is reparented.
  if ((GetWindowLongPtr(child, GWL_STYLE) & WS_VISIBLE) == 0) {
    ShowWindow(child, SW_SHOWNA);
  }
  RECT rect;
  GetWindowRect(child, &rect);
  LONG width = rect.right - rect.left;
  LONG height = rect.bottom - rect.top;
  SetWindowPos(child, nullptr, 0, 0, 0, height,
               SWP_NOZORDER | SWP_NOOWNERZORDER | SWP_NOMOVE | SWP_FRAMECHANGED);
  SetWindowPos(child, nullptr, 0, 0, width, height,
               SWP_NOZORDER | SWP_NOOWNERZORDER | SWP_NOMOVE | SWP_FRAMECHANGED);
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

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

  DesktopMultiWindowSetSubWindowFirstPresentedCallback([](void *handle) {
    RustDeskApplyShellStealth(static_cast<HWND>(handle));
  });

  flutter::MethodChannel<> channel(
    flutter_controller_->engine()->messenger(),
    "org.rustdesk.rustdesk/host",
    &flutter::StandardMethodCodec::GetInstance());

  channel.SetMethodCallHandler(
    [](const flutter::MethodCall<>& call, std::unique_ptr<flutter::MethodResult<>> result) {
      if (call.method_name() == "bumpMouse") {
        auto arguments = call.arguments();

        int dx = 0, dy = 0;

        if (std::holds_alternative<flutter::EncodableMap>(*arguments)) {
          auto argsMap = std::get<flutter::EncodableMap>(*arguments);

          auto dxIt = argsMap.find(flutter::EncodableValue("dx"));
          auto dyIt = argsMap.find(flutter::EncodableValue("dy"));

          if ((dxIt != argsMap.end()) && std::holds_alternative<int>(dxIt->second)) {
            dx = std::get<int>(dxIt->second);
          }
          if ((dyIt != argsMap.end()) && std::holds_alternative<int>(dyIt->second)) {
            dy = std::get<int>(dyIt->second);
          }
        } else if (std::holds_alternative<flutter::EncodableList>(*arguments)) {
          auto argsList = std::get<flutter::EncodableList>(*arguments);

          if ((argsList.size() >= 1) && std::holds_alternative<int>(argsList[0])) {
            dx = std::get<int>(argsList[0]);
          }
          if ((argsList.size() >= 2) && std::holds_alternative<int>(argsList[1])) {
            dy = std::get<int>(argsList[1]);
          }
        }

        bool succeeded = Win32Desktop::BumpMouse(dx, dy);

        result->Success(succeeded);
      }
    });

  DesktopMultiWindowSetWindowCreatedCallback([](void *controller) {
    auto *flutter_view_controller =
        reinterpret_cast<flutter::FlutterViewController *>(controller);
    // Shell stealth runs from DesktopMultiWindowSetSubWindowFirstPresentedCallback
    // after the first frame is presented; do not change styles at HWND creation.
    auto *registry = flutter_view_controller->engine();
    TextureRgbaRendererPluginCApiRegisterWithRegistrar(
        registry->GetRegistrarForPlugin("TextureRgbaRendererPlugin"));
    FlutterGpuTextureRendererPluginCApiRegisterWithRegistrar(
        registry->GetRegistrarForPlugin("FlutterGpuTextureRendererPluginCApi"));
    // Team edition: let each sub-window (remote session) set its own opacity.
    auto team_channel = std::make_unique<flutter::MethodChannel<>>(
        registry->messenger(), "org.rustdesk.rustdesk/team_window",
        &flutter::StandardMethodCodec::GetInstance());
    team_channel->SetMethodCallHandler(
        [flutter_view_controller](
            const flutter::MethodCall<> &call,
            std::unique_ptr<flutter::MethodResult<>> result) {
          if (call.method_name() == "applySubWindowStealth") {
            HWND native =
                flutter_view_controller->view()->GetNativeWindow();
            RustDeskApplyShellStealth(native);
            // Make the whole window a uniform-alpha layered window and apply
            // the last requested opacity. LWA_ALPHA does real OS alpha blending
            // (smoothly see-through, no color-key artifacts) and keeps the
            // window hit-testable at any opacity, so input still reaches the
            // remote even when the window is fully transparent.
            ApplyTeamWindowAlpha(native);
            result->Success();
            return;
          }
          if (call.method_name() == "setOpacity") {
            int percent = 100;
            const flutter::EncodableValue *args = call.arguments();
            if (const auto *p = std::get_if<int32_t>(args)) {
              percent = *p;
            } else if (const auto *p64 = std::get_if<int64_t>(args)) {
              percent = static_cast<int>(*p64);
            }
            if (percent < 0) percent = 0;
            if (percent > 100) percent = 100;
            BYTE a = static_cast<BYTE>(percent * 255 / 100);
            // A layered window at alpha 0 is click-through: Windows routes the
            // mouse to the window BEHIND it, so the remote would lose input at
            // 0 (the user would control their local desktop instead). Keep a
            // minimal non-zero alpha so the window stays hit-testable while
            // looking essentially invisible.
            if (a < kTeamMinAlpha) a = kTeamMinAlpha;
            g_team_alpha = a;
            HWND native =
                flutter_view_controller->view()->GetNativeWindow();
            ApplyTeamWindowAlpha(native);
            result->Success();
            return;
          }
          if (call.method_name() == "setAlwaysOnTop") {
            // Team edition: keep the satellite toolbar window above everything,
            // including a borderless-fullscreen session window, so it stays
            // reachable. (desktop_multi_window has no always-on-top API.)
            HWND native =
                flutter_view_controller->view()->GetNativeWindow();
            HWND root = ::GetAncestor(native, GA_ROOT);
            if (root) {
              // Windows 11: suppress the accent-colored border on the
              // satellite toolbar only. Older versions ignore this attribute.
              constexpr DWORD kBorderColorAttribute = 34;
              constexpr COLORREF kNoBorderColor = 0xFFFFFFFE;
              ::DwmSetWindowAttribute(root, kBorderColorAttribute,
                                      &kNoBorderColor, sizeof(kNoBorderColor));
              ::SetWindowPos(root, HWND_TOPMOST, 0, 0, 0, 0,
                             SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
            }
            result->Success();
            return;
          }
          result->NotImplemented();
        });
    // The channel must outlive this callback; it lives as long as the engine.
    team_channel.release();
  });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  RustDeskExcludeWindowFromScreenCapture(GetHandle());
  RustDeskHideWindowFromTaskbar(GetHandle());

  // See the comment on kForceRedrawTimerId above.
  flutter_controller_->engine()->SetNextFrameCallback([this]() {
    first_frame_rendered_ = true;
    RustDeskHideWindowFromTaskbar(GetHandle());
  });
  SetTimer(GetHandle(), kForceRedrawTimerId, kForceRedrawIntervalMs, nullptr);
  stealth_refresh_tries_ = 0;
  SetTimer(GetHandle(), kStealthRefreshTimerId, kStealthRefreshIntervalMs,
           nullptr);

  return true;
}

void FlutterWindow::OnDestroy() {
  KillTimer(GetHandle(), kForceRedrawTimerId);
  KillTimer(GetHandle(), kStealthRefreshTimerId);
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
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
    case WM_TIMER:
      if (wparam == kStealthRefreshTimerId) {
        RustDeskHideWindowFromTaskbar(hwnd);
        if (++stealth_refresh_tries_ >= kStealthRefreshMaxTries) {
          KillTimer(hwnd, kStealthRefreshTimerId);
        }
        return 0;
      }
      if (wparam == kForceRedrawTimerId) {
        if (!flutter_controller_) {
          KillTimer(hwnd, kForceRedrawTimerId);
        } else if (first_frame_rendered_) {
          // A frame was generated, which does not mean it was presented: if a
          // resize was pending, the gate rejected it (see the comment on
          // kForceRedrawTimerId). One child refresh guarantees a present at the
          // current size. Unconditional because gating it bought nothing: the
          // WM_SIZE that CreateWindow() sends already arrives before the first
          // frame, so the flag this used to check was always set by the time we
          // got here. Doing it unconditionally is safe either way - at worst it
          // is one extra nudge, and it is cheap once the engine is running.
          ForceChildRefresh(flutter_controller_->view()->GetNativeWindow());
          KillTimer(hwnd, kForceRedrawTimerId);
        } else if (++force_redraw_tries_ > kForceRedrawMaxTries) {
          // Not std::cerr: the runner only attaches a console when started from
          // one or under a debugger (see main.cpp), and this fires on end-user
          // machines. OutputDebugString is readable with DebugView there.
          OutputDebugStringA(
              "rustdesk: Flutter window did not render its first frame, "
              "giving up.\n");
          KillTimer(hwnd, kForceRedrawTimerId);
        } else if (force_redraw_tries_ <= kForceRedrawCheapTries) {
          flutter_controller_->ForceRedraw();
        } else {
          ForceChildRefresh(flutter_controller_->view()->GetNativeWindow());
        }
        return 0;
      }
      break;
    case WM_SHOWWINDOW:
      if (wparam == TRUE) {
        RustDeskHideWindowFromTaskbar(hwnd);
        stealth_refresh_tries_ = 0;
        SetTimer(hwnd, kStealthRefreshTimerId, kStealthRefreshIntervalMs, nullptr);
      }
      // A window created hidden (e.g. the connection manager) may be shown
      // long after the creation-time force-redraw timer has given up, and
      // FancyZones moves windows exactly when they are shown. Re-arm the
      // protection if the first frame still hasn't been rendered by now (see
      // kForceRedrawTimerId).
      if (wparam == TRUE && !first_frame_rendered_ && flutter_controller_) {
        force_redraw_tries_ = 0;
        SetTimer(hwnd, kForceRedrawTimerId, kForceRedrawIntervalMs, nullptr);
      }
      break;
    case WM_WINDOWPOSCHANGING: {
      auto* pos = reinterpret_cast<WINDOWPOS*>(lparam);
      if (pos != nullptr && (pos->flags & SWP_SHOWWINDOW) != 0) {
        RustDeskHideWindowFromTaskbar(hwnd);
      }
      break;
    }
    case WM_ACTIVATE:
      if (LOWORD(wparam) != WA_INACTIVE) {
        RustDeskHideWindowFromTaskbar(hwnd);
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
