#include "window_frame.h"

#include <commctrl.h>
#include <dwmapi.h>
#include <flutter/standard_method_codec.h>
#include <shellapi.h>
#include <windowsx.h>

#include <utility>

#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif

namespace {

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;

constexpr double kMinimumWidth = 420;
constexpr double kMinimumHeight = 520;
constexpr UINT_PTR kSubclassId = 1;

double NumberOf(const EncodableMap& map, const char* key) {
  auto entry = map.find(EncodableValue(key));
  if (entry == map.end()) return 0;
  if (auto* number = std::get_if<double>(&entry->second)) return *number;
  return 0;
}

// The person may have swapped the buttons; this asks for the real ones.
bool IsPrimaryButtonDown() {
  const int key = GetSystemMetrics(SM_SWAPBUTTON) ? VK_RBUTTON : VK_LBUTTON;
  return GetAsyncKeyState(key) < 0;
}

// Whether a taskbar that hides itself waits at this edge of the monitor.
bool HasHiddenTaskbar(UINT edge, const RECT& monitor) {
  APPBARDATA data = {sizeof(data)};
  data.uEdge = edge;
  data.rc = monitor;
  return SHAppBarMessage(ABM_GETAUTOHIDEBAREX, &data) != 0;
}

RECT MonitorArea(HWND window) {
  MONITORINFO info = {sizeof(info)};
  GetMonitorInfo(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST), &info);
  return info.rcMonitor;
}

}  // namespace

WindowFrame::WindowFrame(HWND window, HWND view,
                         flutter::BinaryMessenger* messenger)
    : window_(window), view_(view) {
  channel_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "app/window", &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const MethodCall& call, std::unique_ptr<MethodResult> result) {
        OnCall(call, std::move(result));
      });
  SetWindowSubclass(view_, ViewProc, kSubclassId,
                    reinterpret_cast<DWORD_PTR>(this));
  // One line of the frame stays inside, so that the system keeps the shadow.
  const MARGINS margins = {0, 0, 1, 0};
  DwmExtendFrameIntoClientArea(window_, &margins);
  SetWindowPos(window_, nullptr, 0, 0, 0, 0,
               SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER |
                   SWP_NOACTIVATE);
}

WindowFrame::~WindowFrame() {
  channel_->SetMethodCallHandler(nullptr);
  RemoveWindowSubclass(view_, ViewProc, kSubclassId);
  if (background_) DeleteObject(background_);
}

int WindowFrame::Scaled(double size) const {
  return static_cast<int>(size * GetDpiForWindow(window_) / 96.0 + 0.5);
}

int WindowFrame::FrameThickness() const {
  const UINT dpi = GetDpiForWindow(window_);
  return GetSystemMetricsForDpi(SM_CYSIZEFRAME, dpi) +
         GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
}

// The view covers everything. Where the frame needs the pointer, the view lets
// it through to the window below.
LRESULT CALLBACK WindowFrame::ViewProc(HWND view, UINT message, WPARAM wparam,
                                       LPARAM lparam, UINT_PTR id,
                                       DWORD_PTR data) {
  auto* self = reinterpret_cast<WindowFrame*>(data);
  if (message == WM_NCHITTEST) {
    const POINT point = {GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
    if (self->HitTest(point) != HTCLIENT) return HTTRANSPARENT;
  }
  const LRESULT result = DefSubclassProc(view, message, wparam, lparam);
  // After the view, which would otherwise think that the button is still down.
  if (message == WM_RBUTTONUP && self->is_menu_wanted_) {
    self->is_menu_wanted_ = false;
    self->ShowSystemMenu();
  }
  return result;
}

LRESULT WindowFrame::HitTest(POINT screen) const {
  if (is_full_screen_) return HTCLIENT;
  RECT window;
  GetWindowRect(window_, &window);
  POINT point = screen;
  ScreenToClient(window_, &point);
  RECT client;
  GetClientRect(window_, &client);
  // The other edges lie outside the client area and work by themselves.
  const int frame = FrameThickness();
  if (!IsZoomed(window_) && screen.y < window.top + frame) {
    if (screen.x < window.left + 2 * frame) return HTTOPLEFT;
    if (screen.x >= window.right - 2 * frame) return HTTOPRIGHT;
    return HTTOP;
  }
  // Windows 11 shows its layouts for the button that answers like this.
  const int width = Scaled(caption_width_);
  if (point.y >= 0 && point.y < Scaled(caption_height_) &&
      point.x >= client.right - 2 * width && point.x < client.right - width) {
    return HTMAXBUTTON;
  }
  return HTCLIENT;
}

LRESULT WindowFrame::OnCalcSize(WPARAM wparam, LPARAM lparam) {
  auto* params = reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam);
  RECT& client = params->rgrc[0];
  if (is_full_screen_) return 0;
  const LONG top = client.top;
  const LRESULT result = DefWindowProc(window_, WM_NCCALCSIZE, wparam, lparam);
  if (result != 0) return result;
  client.top = top;
  if (!IsZoomed(window_)) return 0;
  // A maximized window is larger than the monitor by the frame.
  client.top += FrameThickness();
  // A hidden taskbar needs a free line to come back.
  const RECT monitor = MonitorArea(window_);
  if (HasHiddenTaskbar(ABE_TOP, monitor)) client.top += 2;
  if (HasHiddenTaskbar(ABE_BOTTOM, monitor)) client.bottom -= 2;
  if (HasHiddenTaskbar(ABE_LEFT, monitor)) client.left += 2;
  if (HasHiddenTaskbar(ABE_RIGHT, monitor)) client.right -= 2;
  return 0;
}

std::optional<LRESULT> WindowFrame::HandleMessage(UINT message, WPARAM wparam,
                                                  LPARAM lparam) {
  switch (message) {
    case WM_NCCALCSIZE:
      if (wparam) return OnCalcSize(wparam, lparam);
      break;

    case WM_NCHITTEST: {
      const LRESULT hit =
          HitTest({GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)});
      if (hit == HTMAXBUTTON) return hit;
      const LRESULT edge = DefWindowProc(window_, message, wparam, lparam);
      return edge == HTCLIENT || edge == HTCAPTION ? hit : edge;
    }

    case WM_NCMOUSEMOVE: {
      const bool is_over = wparam == HTMAXBUTTON;
      if (is_over && !is_maximize_hovered_) {
        TRACKMOUSEEVENT track = {sizeof(track), TME_LEAVE | TME_NONCLIENT,
                                 window_, 0};
        TrackMouseEvent(&track);
      }
      SetMaximizeState(is_over, is_over && is_maximize_pressed_);
      break;
    }

    case WM_NCMOUSELEAVE:
      SetMaximizeState(false, false);
      break;

    // Windows would draw its own button here.
    case WM_NCLBUTTONDOWN:
      if (wparam == HTCAPTION && is_dragging_) {
        is_dragging_ = false;
        // Returns when the button is released. The system keeps that release
        // for itself, but the view waits for it.
        const HWND view = view_;
        const LRESULT result = DefWindowProc(window_, message, wparam, lparam);
        PostMessage(view, WM_LBUTTONUP, 0, 0);
        return result;
      }
      [[fallthrough]];
    case WM_NCLBUTTONDBLCLK:
      if (wparam != HTMAXBUTTON) break;
      SetMaximizeState(true, true);
      return 0;

    case WM_NCLBUTTONUP:
      if (wparam != HTMAXBUTTON) break;
      if (is_maximize_pressed_) {
        SetMaximizeState(true, false);
        ToggleMaximized();
      }
      return 0;

    // The suggested size is that of a normal window.
    case WM_DPICHANGED:
    case WM_DISPLAYCHANGE:
      if (!is_full_screen_) break;
      FillMonitor();
      return 0;

    case WM_GETMINMAXINFO: {
      auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
      info->ptMinTrackSize = {Scaled(kMinimumWidth), Scaled(kMinimumHeight)};
      return 0;
    }

    case WM_ERASEBKGND:
      if (background_) {
        RECT area;
        GetClientRect(window_, &area);
        FillRect(reinterpret_cast<HDC>(wparam), &area, background_);
        return 1;
      }
      break;

    case WM_DWMCOLORIZATIONCOLORCHANGED:
      // The app may be dark while the system is light, and has said so.
      if (background_) return 0;
      break;

    case WM_NCACTIVATE:
      is_active_ = wparam != FALSE;
      Report();
      break;

    case WM_WINDOWPOSCHANGED:
      Report();
      break;
  }
  return std::nullopt;
}

void WindowFrame::SetMaximizeState(bool hovered, bool pressed) {
  if (hovered == is_maximize_hovered_ && pressed == is_maximize_pressed_) {
    return;
  }
  is_maximize_hovered_ = hovered;
  is_maximize_pressed_ = pressed;
  Report();
}

EncodableValue WindowFrame::State() const {
  const EncodableList controls = {EncodableValue("minimize"),
                                  EncodableValue("maximize"),
                                  EncodableValue("close")};
  return EncodableValue(EncodableMap{
      {EncodableValue("right"), EncodableValue(controls)},
      {EncodableValue("style"), EncodableValue("caption")},
      {EncodableValue("active"), EncodableValue(is_active_)},
      {EncodableValue("maximized"), EncodableValue(IsZoomed(window_) != 0)},
      {EncodableValue("fullScreen"), EncodableValue(is_full_screen_)},
      {EncodableValue("drag"), EncodableValue(true)},
      {EncodableValue("maximizeHovered"), EncodableValue(is_maximize_hovered_)},
      {EncodableValue("maximizePressed"), EncodableValue(is_maximize_pressed_)},
      {EncodableValue("doubleClick"),
       EncodableValue(static_cast<int>(GetDoubleClickTime()))},
  });
}

void WindowFrame::Report() {
  // The app compares, so that nothing is drawn again without a change.
  channel_->InvokeMethod("state", std::make_unique<EncodableValue>(State()));
}

void WindowFrame::OnCall(const MethodCall& call,
                         std::unique_ptr<MethodResult> result) {
  const std::string& method = call.method_name();
  if (method == "state") {
    result->Success(State());
    return;
  }
  if (method == "paint") {
    if (auto* values = std::get_if<EncodableMap>(call.arguments())) {
      Paint(*values);
    }
  } else if (method == "drag") {
    Drag();
  } else if (method == "click") {
    auto* kind = std::get_if<std::string>(call.arguments());
    if (kind && *kind == "twice") ToggleMaximized();
    if (kind && *kind == "right") OnRightClick();
  } else if (method == "minimize") {
    PostMessage(window_, WM_SYSCOMMAND, SC_MINIMIZE, 0);
  } else if (method == "maximize") {
    ToggleMaximized();
  } else if (method == "fullScreen") {
    ToggleFullScreen();
  } else if (method == "close") {
    PostMessage(window_, WM_SYSCOMMAND, SC_CLOSE, 0);
  } else {
    result->NotImplemented();
    return;
  }
  result->Success();
}

void WindowFrame::Drag() {
  // Released before the app could answer: the window would stick to the
  // pointer until the next click.
  if (is_full_screen_ || !IsPrimaryButtonDown()) return;
  // From here on it is a normal title bar, with snapping and shaking. Posted,
  // because the system runs a loop of its own until the button is released.
  is_dragging_ = true;
  POINT point;
  GetCursorPos(&point);
  ReleaseCapture();
  PostMessage(window_, WM_NCLBUTTONDOWN, HTCAPTION,
              MAKELPARAM(point.x, point.y));
}

void WindowFrame::ToggleMaximized() {
  if (is_full_screen_) return;
  PostMessage(window_, WM_SYSCOMMAND,
              IsZoomed(window_) ? SC_RESTORE : SC_MAXIMIZE, 0);
}

// The app reports the press, but the menu opens with the release as on every
// title bar. Otherwise that release could choose an entry.
void WindowFrame::OnRightClick() {
  is_menu_wanted_ = GetCapture() == view_;
  if (!is_menu_wanted_) ShowSystemMenu();
}

void WindowFrame::ShowSystemMenu() {
  HMENU menu = GetSystemMenu(window_, FALSE);
  if (!menu || is_full_screen_) return;
  const bool is_maximized = IsZoomed(window_) != 0;
  auto enable = [menu](UINT item, bool enabled) {
    EnableMenuItem(menu, item,
                   MF_BYCOMMAND | (enabled ? MF_ENABLED : MF_GRAYED));
  };
  enable(SC_RESTORE, is_maximized);
  enable(SC_MOVE, !is_maximized);
  enable(SC_SIZE, !is_maximized);
  enable(SC_MAXIMIZE, !is_maximized);
  SetMenuDefaultItem(menu, SC_CLOSE, FALSE);
  POINT point;
  GetCursorPos(&point);
  const UINT side = GetSystemMetrics(SM_MENUDROPALIGNMENT) ? TPM_RIGHTALIGN
                                                           : TPM_LEFTALIGN;
  const WPARAM command =
      TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON | side, point.x,
                     point.y, 0, window_, nullptr);
  if (command) PostMessage(window_, WM_SYSCOMMAND, command, 0);
}

void WindowFrame::FillMonitor() {
  const RECT area = MonitorArea(window_);
  SetWindowPos(window_, HWND_TOP, area.left, area.top, area.right - area.left,
               area.bottom - area.top, SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
}

void WindowFrame::ToggleFullScreen() {
  const LONG_PTR style = GetWindowLongPtr(window_, GWL_STYLE);
  is_full_screen_ = !is_full_screen_;
  if (is_full_screen_) {
    GetWindowPlacement(window_, &placement_);
    // Without the second one the system would not maximize it again later.
    SetWindowLongPtr(window_, GWL_STYLE,
                     style & ~(WS_OVERLAPPEDWINDOW | WS_MAXIMIZE));
    FillMonitor();
  } else {
    SetWindowLongPtr(window_, GWL_STYLE, style | WS_OVERLAPPEDWINDOW);
    SetWindowPlacement(window_, &placement_);
    SetWindowPos(window_, nullptr, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOOWNERZORDER |
                     SWP_FRAMECHANGED);
  }
  Report();
}

void WindowFrame::Paint(const EncodableMap& values) {
  caption_width_ = NumberOf(values, "captionWidth");
  caption_height_ = NumberOf(values, "captionHeight");
  auto background = values.find(EncodableValue("background"));
  if (background != values.end()) {
    const int64_t argb = background->second.LongValue();
    if (background_) DeleteObject(background_);
    background_ = CreateSolidBrush(
        RGB(argb >> 16 & 0xff, argb >> 8 & 0xff, argb & 0xff));
  }
  auto dark = values.find(EncodableValue("dark"));
  if (dark != values.end()) {
    // Colors the line around the window and the system menu.
    const BOOL is_dark = std::get<bool>(dark->second);
    DwmSetWindowAttribute(window_, DWMWA_USE_IMMERSIVE_DARK_MODE, &is_dark,
                          sizeof(is_dark));
  }
}
