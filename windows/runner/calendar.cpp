#include "calendar.h"

#include <shlobj.h>
#include <windows.h>
#include <winrt/Windows.Data.Json.h>
#include <winrt/Windows.Data.Xml.Dom.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.UI.Notifications.h>

#include <chrono>
#include <filesystem>
#include <string_view>
#include <vector>

namespace {
using namespace winrt;
using namespace Windows::Data::Json;
using namespace Windows::Data::Xml::Dom;
using namespace Windows::UI::Notifications;

constexpr wchar_t kAppId[] = L"com.yyn123.haowai";

void RegisterNotifications() {
  check_hresult(SetCurrentProcessExplicitAppUserModelID(kAppId));
  const auto key =
      std::wstring(L"Software\\Classes\\AppUserModelId\\") + kAppId;
  constexpr wchar_t display[] = L"号外";
  check_win32(RegSetKeyValueW(HKEY_CURRENT_USER, key.c_str(), L"DisplayName",
                              REG_SZ, display, sizeof(display)));
  const DWORD show = 1;
  check_win32(RegSetKeyValueW(HKEY_CURRENT_USER, key.c_str(), L"ShowInSettings",
                              REG_DWORD, &show, sizeof(show)));
  wchar_t path[32768]{};
  const DWORD size = GetModuleFileNameW(nullptr, path, ARRAYSIZE(path));
  if (!size || size >= ARRAYSIZE(path)) return;
  const auto icon = std::filesystem::path(path).parent_path() /
                    L"data\\flutter_assets\\assets\\icon.png";
  if (std::filesystem::is_regular_file(icon)) {
    const auto bytes = (icon.native().size() + 1) * sizeof(wchar_t);
    check_win32(RegSetKeyValueW(HKEY_CURRENT_USER, key.c_str(), L"IconUri",
                                REG_SZ, icon.c_str(),
                                static_cast<DWORD>(bytes)));
  }
}

ToastNotifier Notifier() {
  return ToastNotificationManager::CreateToastNotifier(kAppId);
}

// Windows 10 may not create the unpackaged app's notification channel
// until its first immediate toast. A schedule alone can expire undelivered.
NotificationSetting ChannelSetting(const ToastNotifier& notifier) {
  try {
    return notifier.Setting();
  } catch (const hresult_error& e) {
    if (e.code() != HRESULT_FROM_WIN32(ERROR_NOT_FOUND)) throw;
  }
  XmlDocument xml;
  xml.LoadXml(
      L"<toast><visual><binding template=\"ToastGeneric\">"
      L"<text>号外</text></binding></visual>"
      L"<audio silent=\"true\"/></toast>");
  ToastNotification init(xml);
  init.SuppressPopup(true);
  init.Tag(L"init");
  init.Group(L"haowai");
  init.ExpirationTime(clock::now() + std::chrono::seconds(10));
  notifier.Show(init);
  ToastNotificationManager::History().Remove(init.Tag(), init.Group(), kAppId);
  return notifier.Setting();
}

XmlDocument Toast(const hstring& title, const hstring& body) {
  XmlDocument xml;
  xml.LoadXml(
      L"<toast><visual><binding template=\"ToastGeneric\">"
      L"<text/><text/></binding></visual></toast>");
  auto lines = xml.GetElementsByTagName(L"text");
  lines.Item(0).AppendChild(xml.CreateTextNode(title));
  lines.Item(1).AppendChild(xml.CreateTextNode(body));
  return xml;
}

struct Event {
  hstring title, label;
  int64_t start;
  std::vector<int64_t> leads;
};

std::vector<Event> Parse(const std::string& data) {
  auto root = JsonObject::Parse(to_hstring(data));
  if (!root.GetNamedBoolean(L"complete")) throw hresult_invalid_argument();
  std::vector<Event> events;
  for (const auto& item : root.GetNamedArray(L"items")) {
    auto value = item.GetObject();
    Event event{value.GetNamedString(L"title"),
                value.GetNamedString(L"text"),
                static_cast<int64_t>(value.GetNamedNumber(L"start")),
                {}};
    for (const auto& lead : value.GetNamedArray(L"leads")) {
      event.leads.push_back(static_cast<int64_t>(lead.GetNumber()));
    }
    events.emplace_back(std::move(event));
  }
  return events;
}

void Schedule(const std::vector<Event>& events) {
  auto notifier = Notifier();
  std::vector<ScheduledToastNotification> next;
  for (const auto& event : events) {
    for (auto lead : event.leads) {
      auto due = clock::from_time_t(event.start - lead * 60);
      if (due <= clock::now()) continue;
      auto label = event.label;
      if (lead > 0) label = label + L"  ·  " + to_hstring(lead) + L" 分钟后";
      ScheduledToastNotification toast(Toast(event.title, label), due);
      toast.Id(L"hw" + to_hstring(static_cast<uint32_t>(next.size())));
      next.emplace_back(std::move(toast));
    }
  }
  std::vector<ScheduledToastNotification> old;
  for (const auto& item : notifier.GetScheduledToastNotifications()) {
    if (std::wstring_view(item.Id()).substr(0, 2) == L"hw") old.push_back(item);
  }
  std::vector<ScheduledToastNotification> removed, added;
  try {
    for (const auto& item : old) {
      notifier.RemoveFromSchedule(item);
      removed.push_back(item);
    }
    for (const auto& toast : next) {
      if (toast.DeliveryTime() <= clock::now()) continue;
      notifier.AddToSchedule(toast);
      added.push_back(toast);
    }
  } catch (...) {
    for (const auto& item : added) {
      try {
        notifier.RemoveFromSchedule(item);
      } catch (...) {
      }
    }
    for (const auto& toast : removed) {
      try {
        notifier.AddToSchedule(toast);
      } catch (...) {
      }
    }
    throw;
  }
}

}  // namespace

void InitNotifications() {
  try {
    RegisterNotifications();
  } catch (...) {
  }
}

bool CalendarPermission() {
  try {
    return ChannelSetting(Notifier()) == NotificationSetting::Enabled;
  } catch (...) {
    return false;
  }
}

void Notify(const std::string& title, const std::string& text) {
  try {
    Notifier().Show(
        ToastNotification(Toast(to_hstring(title), to_hstring(text))));
  } catch (...) {
  }
}

int SyncCalendar(const std::string& json) {
  try {
    const auto events = Parse(json);
    if (!events.empty() && !CalendarPermission()) return -1;
    Schedule(events);
    return static_cast<int>(events.size());
  } catch (...) {
    return -3;
  }
}
