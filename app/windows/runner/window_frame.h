#ifndef RUNNER_WINDOW_FRAME_H_
#define RUNNER_WINDOW_FRAME_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>
#include <optional>
#include <string>

// Removes the title bar and keeps everything else of a normal window: shadow,
// round corners, edges for resizing, snapping. The app draws the controls.
// Spoken to by WindowChannel in the app.
//
// Follows "Custom Window Frame Using DWM" and "Support snap layouts for
// desktop apps on Windows 11" by Microsoft.
class WindowFrame {
 public:
  // |view| is the window of Flutter that fills |window|.
  WindowFrame(HWND window, HWND view, flutter::BinaryMessenger* messenger);
  ~WindowFrame();

  // Comes before all other handling. Returns nothing to let that go on.
  std::optional<LRESULT> HandleMessage(UINT message, WPARAM wparam,
                                       LPARAM lparam);

 private:
  using MethodCall = flutter::MethodCall<flutter::EncodableValue>;
  using MethodResult = flutter::MethodResult<flutter::EncodableValue>;

  static LRESULT CALLBACK ViewProc(HWND view, UINT message, WPARAM wparam,
                                   LPARAM lparam, UINT_PTR id, DWORD_PTR data);

  void OnCall(const MethodCall& call, std::unique_ptr<MethodResult> result);
  flutter::EncodableValue State() const;
  void Report();
  LRESULT OnCalcSize(WPARAM wparam, LPARAM lparam);
  // HTCLIENT where the point belongs to the app.
  LRESULT HitTest(POINT screen) const;
  int FrameThickness() const;
  int Scaled(double size) const;
  void SetMaximizeState(bool hovered, bool pressed);
  void Drag();
  void OnRightClick();
  void ShowSystemMenu();
  void FillMonitor();
  void ToggleMaximized();
  void ToggleFullScreen();
  void Paint(const flutter::EncodableMap& values);

  HWND window_;
  HWND view_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  HBRUSH background_ = nullptr;
  // Size of one control, set by the app.
  double caption_width_ = 0;
  double caption_height_ = 0;
  bool is_active_ = false;
  bool is_full_screen_ = false;
  bool is_dragging_ = false;
  bool is_menu_wanted_ = false;
  bool is_maximize_hovered_ = false;
  bool is_maximize_pressed_ = false;
  // What full screen goes back to.
  WINDOWPLACEMENT placement_ = {sizeof(WINDOWPLACEMENT)};
};

#endif  // RUNNER_WINDOW_FRAME_H_
