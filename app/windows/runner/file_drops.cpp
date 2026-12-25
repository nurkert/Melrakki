// SPDX-License-Identifier: AGPL-3.0-or-later
#include "file_drops.h"

#include <flutter/standard_method_codec.h>
#include <shellapi.h>

#include <string>
#include <utility>

#include "utils.h"

namespace {

using Channel = flutter::MethodChannel<flutter::EncodableValue>;

FORMATETC FileFormat() {
  return {CF_HDROP, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
}

flutter::EncodableList PathsOf(IDataObject* data) {
  flutter::EncodableList paths;
  FORMATETC format = FileFormat();
  STGMEDIUM medium = {};
  if (FAILED(data->GetData(&format, &medium))) return paths;
  HDROP files = static_cast<HDROP>(medium.hGlobal);
  const UINT count = ::DragQueryFileW(files, 0xFFFFFFFF, nullptr, 0);
  for (UINT i = 0; i < count; i++) {
    std::wstring path(::DragQueryFileW(files, i, nullptr, 0) + 1, L'\0');
    ::DragQueryFileW(files, i, path.data(), static_cast<UINT>(path.size()));
    std::string text = Utf8FromUtf16(path.c_str());
    if (!text.empty()) paths.emplace_back(std::move(text));
  }
  ::ReleaseStgMedium(&medium);
  return paths;
}

}  // namespace

// Counted by the system, which may hold it a moment longer than the window.
class FileDrops::Target : public IDropTarget {
 public:
  explicit Target(std::weak_ptr<Channel> channel)
      : channel_(std::move(channel)) {}
  virtual ~Target() = default;

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID id, void** out) override {
    if (id != IID_IUnknown && id != IID_IDropTarget) {
      *out = nullptr;
      return E_NOINTERFACE;
    }
    *out = static_cast<IDropTarget*>(this);
    AddRef();
    return S_OK;
  }

  ULONG STDMETHODCALLTYPE AddRef() override {
    return ::InterlockedIncrement(&count_);
  }

  ULONG STDMETHODCALLTYPE Release() override {
    const ULONG count = ::InterlockedDecrement(&count_);
    if (count == 0) delete this;
    return count;
  }

  HRESULT STDMETHODCALLTYPE DragEnter(IDataObject* data, DWORD, POINTL,
                                      DWORD* effect) override {
    FORMATETC format = FileFormat();
    has_files_ = data->QueryGetData(&format) == S_OK;
    if (has_files_) Tell("over", {});
    return DragOver(0, {}, effect);
  }

  HRESULT STDMETHODCALLTYPE DragOver(DWORD, POINTL, DWORD* effect) override {
    *effect = has_files_ ? (*effect & DROPEFFECT_COPY) : DROPEFFECT_NONE;
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE DragLeave() override {
    if (has_files_) Tell("leave", {});
    has_files_ = false;
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE Drop(IDataObject* data, DWORD, POINTL,
                                 DWORD* effect) override {
    DragOver(0, {}, effect);
    if (has_files_) Tell("drop", PathsOf(data));
    has_files_ = false;
    return S_OK;
  }

 private:
  void Tell(const char* method, flutter::EncodableList paths) {
    if (auto channel = channel_.lock()) {
      channel->InvokeMethod(method, std::make_unique<flutter::EncodableValue>(
                                        std::move(paths)));
    }
  }

  std::weak_ptr<Channel> channel_;
  LONG count_ = 1;
  bool has_files_ = false;
};

FileDrops::FileDrops(HWND window, flutter::BinaryMessenger* messenger)
    : window_(window),
      has_ole_(SUCCEEDED(::OleInitialize(nullptr))),
      channel_(std::make_shared<Channel>(
          messenger, "app/files",
          &flutter::StandardMethodCodec::GetInstance())) {
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() != "accept") return result->NotImplemented();
    const bool* accepts = std::get_if<bool>(call.arguments());
    Accept(accepts != nullptr && *accepts);
    result->Success();
  });
}

FileDrops::~FileDrops() {
  channel_->SetMethodCallHandler(nullptr);
  Accept(false);
  if (has_ole_) ::OleUninitialize();
}

void FileDrops::Accept(bool accepts) {
  if (!has_ole_ || accepts == (target_ != nullptr)) return;
  if (accepts) {
    target_ = new Target(channel_);
    if (SUCCEEDED(::RegisterDragDrop(window_, target_))) return;
  } else {
    ::RevokeDragDrop(window_);
  }
  target_->Release();
  target_ = nullptr;
}
