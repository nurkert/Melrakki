// SPDX-License-Identifier: AGPL-3.0-or-later
#include "system_notices.h"

#include <flutter/standard_method_codec.h>
#include <shellapi.h>
#include <appmodel.h>
#include <winrt/Windows.Data.Xml.Dom.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.UI.Notifications.h>

#include "brand.h"

using flutter::EncodableMap;
using flutter::EncodableValue;
using winrt::Windows::Data::Xml::Dom::XmlDocument;
using winrt::Windows::Data::Xml::Dom::XmlElement;
using winrt::Windows::UI::Notifications::NotificationSetting;
using winrt::Windows::UI::Notifications::ToastNotification;
using winrt::Windows::UI::Notifications::ToastNotificationManager;
using winrt::Windows::UI::Notifications::ToastNotifier;
using winrt::Windows::UI::Notifications::ToastTemplateType;

namespace {

constexpr UINT kClicked = WM_APP + 61;
constexpr wchar_t kGroup[] = L"messages";
constexpr wchar_t kId[] = APPLICATION_ID_W;

// Whether the app was installed as a package, which has a name of its own.
bool IsPackaged() {
  UINT32 length = 0;
  return ::GetCurrentPackageFullName(&length, nullptr) !=
         APPMODEL_ERROR_NO_PACKAGE;
}

// Windows shows notices only for programs it knows by name.
void Register() {
  if (IsPackaged()) return;
  constexpr wchar_t name[] = APP_DISPLAY_NAME_W;
  ::RegSetKeyValueW(HKEY_CURRENT_USER,
                    L"Software\\Classes\\AppUserModelId\\" APPLICATION_ID_W,
                    L"DisplayName", REG_SZ, name, sizeof(name));
}

ToastNotifier Notifier() {
  return IsPackaged() ? ToastNotificationManager::CreateToastNotifier()
                      : ToastNotificationManager::CreateToastNotifier(kId);
}

void Withdraw(const winrt::hstring& id) {
  auto history = ToastNotificationManager::History();
  if (IsPackaged()) {
    history.Remove(id, kGroup);
  } else {
    history.Remove(id, kGroup, kId);
  }
}

void WithdrawAll() {
  auto history = ToastNotificationManager::History();
  if (IsPackaged()) {
    history.Clear();
  } else {
    history.Clear(kId);
  }
}

bool IsThere(const winrt::hstring& id) {
  auto history = ToastNotificationManager::History();
  auto toasts = IsPackaged() ? history.GetHistory() : history.GetHistory(kId);
  for (const auto& toast : toasts) {
    if (toast.Tag() == id) return true;
  }
  return false;
}

std::string Permission() {
  try {
    return Notifier().Setting() == NotificationSetting::Enabled ? "granted"
                                                                : "refused";
  } catch (const winrt::hresult_error&) {
    // Before its first notice an app has no setting yet.
    return "granted";
  }
}

std::string TextOf(const EncodableMap& map, const char* key) {
  const auto entry = map.find(EncodableValue(key));
  if (entry == map.end()) return "";
  const auto* text = std::get_if<std::string>(&entry->second);
  return text == nullptr ? "" : *text;
}

}  // namespace

SystemNotices::SystemNotices(HWND window, flutter::BinaryMessenger* messenger)
    : window_(window), clicks_(std::make_shared<Clicks>()) {
  clicks_->window = window;
  Register();
  channel_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "app/notices", &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const MethodCall& call, std::unique_ptr<MethodResult> result) {
        OnCall(call, std::move(result));
      });
}

SystemNotices::~SystemNotices() {
  channel_->SetMethodCallHandler(nullptr);
  const std::lock_guard<std::mutex> guard(clicks_->mutex);
  clicks_->window = nullptr;
}

void SystemNotices::OnCall(const MethodCall& call,
                           std::unique_ptr<MethodResult> result) {
  const std::string& method = call.method_name();
  // The errors of the system could name what was to be shown.
  try {
    if (method == "permission" || method == "ask") {
      // Windows does not ask.
      result->Success(EncodableValue(Permission()));
      return;
    }
    if (method == "show") {
      if (const auto* notice = std::get_if<EncodableMap>(call.arguments())) {
        Show(*notice);
      }
    } else if (method == "withdraw") {
      if (const auto* id = std::get_if<std::string>(call.arguments())) {
        Withdraw(winrt::to_hstring(*id));
      }
    } else if (method == "withdrawAll") {
      WithdrawAll();
    } else if (method == "settings") {
      ::ShellExecuteW(window_, L"open", L"ms-settings:notifications", nullptr,
                      nullptr, SW_SHOWNORMAL);
    } else if (method != "take") {
      // A click never starts the app: all notices go when it ends.
      result->NotImplemented();
      return;
    }
  } catch (const winrt::hresult_error&) {
  }
  result->Success();
}

void SystemNotices::Show(const EncodableMap& notice) {
  const std::string name = TextOf(notice, "id");
  const winrt::hstring id = winrt::to_hstring(name);
  const std::string alert = TextOf(notice, "alert");
  // It was put away.
  if (alert == "update" && !IsThere(id)) return;

  // The words become text of the document, so nothing in them is markup.
  XmlDocument document = ToastNotificationManager::GetTemplateContent(
      ToastTemplateType::ToastText02);
  const auto lines = document.GetElementsByTagName(L"text");
  lines.Item(0).AppendChild(
      document.CreateTextNode(winrt::to_hstring(TextOf(notice, "title"))));
  lines.Item(1).AppendChild(
      document.CreateTextNode(winrt::to_hstring(TextOf(notice, "text"))));
  if (alert != "loud") {
    XmlElement audio = document.CreateElement(L"audio");
    audio.SetAttribute(L"silent", L"true");
    document.DocumentElement().AppendChild(audio);
  }

  ToastNotification toast(document);
  toast.Tag(id);
  toast.Group(kGroup);
  toast.SuppressPopup(alert != "loud");
  toast.ExpiresOnReboot(true);
  toast.Activated([clicks = clicks_, name](const auto&, const auto&) {
    const std::lock_guard<std::mutex> guard(clicks->mutex);
    clicks->last = name;
    if (clicks->window != nullptr) {
      ::PostMessageW(clicks->window, kClicked, 0, 0);
    }
  });
  Notifier().Show(toast);
}

std::optional<LRESULT> SystemNotices::HandleMessage(UINT message) {
  if (message != kClicked) return std::nullopt;
  std::string id;
  {
    const std::lock_guard<std::mutex> guard(clicks_->mutex);
    id.swap(clicks_->last);
  }
  if (id.empty()) return 0;
  if (::IsIconic(window_)) ::ShowWindow(window_, SW_RESTORE);
  ::SetForegroundWindow(window_);
  channel_->InvokeMethod("open", std::make_unique<EncodableValue>(id));
  return 0;
}
