// SPDX-License-Identifier: AGPL-3.0-or-later
#ifndef RUNNER_SYSTEM_NOTICES_H_
#define RUNNER_SYSTEM_NOTICES_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>
#include <mutex>
#include <optional>
#include <string>

// Shows and withdraws notices for ChannelNotices in the app. It decides
// nothing, and it logs nothing.
class SystemNotices {
 public:
  SystemNotices(HWND window, flutter::BinaryMessenger* messenger);
  ~SystemNotices();

  // Clicks arrive on a thread of the system and come here through the window.
  std::optional<LRESULT> HandleMessage(UINT message);

 private:
  using MethodCall = flutter::MethodCall<flutter::EncodableValue>;
  using MethodResult = flutter::MethodResult<flutter::EncodableValue>;

  // Clicks that nobody has taken yet. It outlives the window, because a click
  // may still be on its way then.
  struct Clicks {
    std::mutex mutex;
    HWND window = nullptr;
    std::string last;
  };

  void OnCall(const MethodCall& call, std::unique_ptr<MethodResult> result);
  void Show(const flutter::EncodableMap& notice);

  HWND window_;
  std::shared_ptr<Clicks> clicks_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_SYSTEM_NOTICES_H_
