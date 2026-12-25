// SPDX-License-Identifier: AGPL-3.0-or-later
#ifndef RUNNER_FILE_DROPS_H_
#define RUNNER_FILE_DROPS_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <ole2.h>

#include <memory>

// Takes files that are let go over the window, while the app wants them.
// Spoken to by FileDrops in the app.
class FileDrops {
 public:
  FileDrops(HWND window, flutter::BinaryMessenger* messenger);
  ~FileDrops();

  FileDrops(const FileDrops&) = delete;
  FileDrops& operator=(const FileDrops&) = delete;

 private:
  class Target;

  void Accept(bool accepts);

  HWND window_;
  bool has_ole_;
  std::shared_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  // Null while nothing is taken.
  Target* target_ = nullptr;
};

#endif  // RUNNER_FILE_DROPS_H_
