#include "calendar.h"

#include <comdef.h>
#include <propkey.h>
#include <propvarutil.h>
#include <shlobj.h>
#include <windows.h>
#include <winrt/Windows.Data.Json.h>
#include <winrt/Windows.Data.Xml.Dom.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.UI.Notifications.h>

#include <algorithm>
#include <map>
#include <vector>

namespace {
using namespace winrt;
using namespace Windows::Data::Json;
using namespace Windows::Data::Xml::Dom;
using namespace Windows::UI::Notifications;

constexpr wchar_t kAppId[] = L"com.yyn123.haowai";

void RegisterNotifications() {
  SetCurrentProcessExplicitAppUserModelID(kAppId);
  wchar_t menu[MAX_PATH]{};
  if (FAILED(SHGetFolderPathW(nullptr, CSIDL_PROGRAMS, nullptr,
                              SHGFP_TYPE_CURRENT, menu)))
    return;
  auto path = std::wstring(menu) + L"\\号外.lnk";
  com_ptr<IShellLinkW> link;
  if (FAILED(CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(link.put()))))
    return;
  auto file = link.as<IPersistFile>();
  if (FAILED(file->Load(path.c_str(), STGM_READWRITE))) return;
  wchar_t target[MAX_PATH]{}, exe[MAX_PATH]{};
  if (FAILED(link->GetPath(target, MAX_PATH, nullptr, SLGP_RAWPATH)) ||
      !GetModuleFileNameW(nullptr, exe, MAX_PATH) || _wcsicmp(target, exe))
    return;
  auto properties = link.as<IPropertyStore>();
  PROPVARIANT property{};
  if (SUCCEEDED(properties->GetValue(PKEY_AppUserModel_ID, &property))) {
    bool registered =
        property.vt == VT_LPWSTR && !wcscmp(property.pwszVal, kAppId);
    PropVariantClear(&property);
    if (registered) return;
  }
  if (FAILED(InitPropVariantFromString(kAppId, &property))) return;
  if (SUCCEEDED(properties->SetValue(PKEY_AppUserModel_ID, property)) &&
      SUCCEEDED(properties->Commit()))
    file->Save(path.c_str(), TRUE);
  PropVariantClear(&property);
}

ToastNotifier Notifier() {
  return ToastNotificationManager::CreateToastNotifier(kAppId);
}

XmlDocument Toast(const hstring& title, const hstring& body) {
  auto xml = ToastNotificationManager::GetTemplateContent(
      ToastTemplateType::ToastText02);
  auto lines = xml.GetElementsByTagName(L"text");
  lines.Item(0).AppendChild(xml.CreateTextNode(title));
  lines.Item(1).AppendChild(xml.CreateTextNode(body));
  return xml;
}

struct Event {
  hstring key, title, label;
  int64_t start, end;
  std::vector<int64_t> leads;
};

std::vector<Event> Parse(const std::string& data) {
  auto root = JsonObject::Parse(to_hstring(data));
  if (!root.GetNamedBoolean(L"complete")) throw hresult_invalid_argument();
  std::vector<Event> events;
  for (const auto& item : root.GetNamedArray(L"items")) {
    auto value = item.GetObject();
    Event event{value.GetNamedString(L"key"),
                value.GetNamedString(L"title"),
                value.GetNamedString(L"text"),
                static_cast<int64_t>(value.GetNamedNumber(L"start")),
                static_cast<int64_t>(value.GetNamedNumber(L"end")),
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
  for (const auto& item : old) notifier.RemoveFromSchedule(item);
  std::vector<ScheduledToastNotification> added;
  try {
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
    for (const auto& toast : old) {
      try {
        notifier.AddToSchedule(toast);
      } catch (...) {
      }
    }
    throw;
  }
}

class Dispatch {
 public:
  Dispatch() {
    CLSID type{};
    check_hresult(CLSIDFromProgID(L"Outlook.Application", &type));
    check_hresult(CoCreateInstance(type, nullptr, CLSCTX_LOCAL_SERVER,
                                   IID_PPV_ARGS(object_.put())));
  }
  Dispatch(const _variant_t& value) {
    if (value.vt != VT_DISPATCH || !value.pdispVal)
      throw hresult_invalid_argument();
    object_.copy_from(value.pdispVal);
  }

  _variant_t operator()(const wchar_t* name,
                        std::initializer_list<_variant_t> args = {},
                        WORD flags = DISPATCH_METHOD |
                                     DISPATCH_PROPERTYGET) const {
    DISPID id{};
    auto member = const_cast<wchar_t*>(name);
    check_hresult(
        object_->GetIDsOfNames(IID_NULL, &member, 1, LOCALE_USER_DEFAULT, &id));
    std::vector<_variant_t> values(args);
    std::reverse(values.begin(), values.end());
    DISPPARAMS params{};
    params.cArgs = static_cast<UINT>(values.size());
    params.rgvarg = values.data();
    DISPID put = DISPID_PROPERTYPUT;
    if (flags == DISPATCH_PROPERTYPUT) {
      params.cNamedArgs = 1;
      params.rgdispidNamedArgs = &put;
    }
    _variant_t result;
    check_hresult(object_->Invoke(id, IID_NULL, LOCALE_USER_DEFAULT, flags,
                                  &params, &result, nullptr, nullptr));
    return result;
  }

  void Set(const wchar_t* name, const _variant_t& value) const {
    (*this)(name, {value}, DISPATCH_PROPERTYPUT);
  }

 private:
  com_ptr<IDispatch> object_;
};

_variant_t LocalDate(int64_t seconds) {
  FILETIME file = clock::to_file_time(clock::from_time_t(seconds));
  SYSTEMTIME utc{}, local{};
  DATE date{};
  if (!FileTimeToSystemTime(&file, &utc) ||
      !SystemTimeToTzSpecificLocalTime(nullptr, &utc, &local) ||
      !SystemTimeToVariantTime(&local, &date))
    throw hresult_invalid_argument();
  return _variant_t(date, VT_DATE);
}

void SyncOutlook(const std::vector<Event>& events) {
  HKEY profiles{};
  if (RegOpenKeyExW(HKEY_CURRENT_USER,
                    L"Software\\Microsoft\\Office\\16.0\\Outlook\\Profiles", 0,
                    KEY_READ, &profiles) != ERROR_SUCCESS)
    return;
  DWORD count{};
  RegQueryInfoKeyW(profiles, nullptr, nullptr, nullptr, &count, nullptr,
                   nullptr, nullptr, nullptr, nullptr, nullptr, nullptr);
  RegCloseKey(profiles);
  if (!count) return;
  Dispatch outlook;
  Dispatch session = outlook(L"GetNamespace", {L"MAPI"});
  Dispatch calendar = session(L"GetDefaultFolder", {9L});
  Dispatch folders = calendar(L"Folders");
  _variant_t folder;
  try {
    folder = folders(L"Item", {L"号外"});
  } catch (const hresult_error&) {
    if (events.empty()) return;
    folder = folders(L"Add", {L"号外", 9L});
  }
  Dispatch items = Dispatch(folder)(L"Items");
  std::map<std::wstring, Dispatch> existing;
  for (long i = static_cast<long>(items(L"Count")); i > 0; --i) {
    Dispatch item = items(L"Item", {i});
    Dispatch props = item(L"UserProperties");
    auto marker = props(L"Find", {L"HaowaiEvent"});
    if (marker.vt != VT_DISPATCH || !marker.pdispVal) continue;
    auto key = Dispatch(marker)(L"Value");
    if (key.vt == VT_BSTR && key.bstrVal) existing.emplace(key.bstrVal, item);
  }
  for (const auto& event : events) {
    auto found = existing.find(event.key.c_str());
    Dispatch item =
        found == existing.end() ? Dispatch(items(L"Add", {1L})) : found->second;
    if (found == existing.end()) {
      Dispatch props = item(L"UserProperties");
      Dispatch marker = props(L"Add", {L"HaowaiEvent", 1L, false});
      marker.Set(L"Value", event.key.c_str());
    } else {
      existing.erase(found);
    }
    item.Set(L"Subject", event.title.c_str());
    item.Set(L"Body", event.label.c_str());
    item.Set(L"Start", LocalDate(event.start));
    item.Set(L"End", LocalDate(event.end));
    item.Set(L"BusyStatus", 0L);
    item.Set(L"ReminderSet", false);
    item(L"Save");
  }
  for (const auto& entry : existing) entry.second(L"Delete");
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
    return Notifier().Setting() == NotificationSetting::Enabled;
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
    constexpr auto registry = L"Software\\com.yyn123\\haowai";
    DWORD previous = 0, size = sizeof(previous);
    RegGetValueW(HKEY_CURRENT_USER, registry, L"Calendar", RRF_RT_REG_DWORD,
                 nullptr, &previous, &size);
    if (previous || !events.empty()) {
      DWORD enabled = 1;
      RegSetKeyValueW(HKEY_CURRENT_USER, registry, L"Calendar", REG_DWORD,
                      &enabled, sizeof(enabled));
      try {
        SyncOutlook(events);
      } catch (...) {
        return -2;
      }
      if (events.empty())
        RegDeleteKeyValueW(HKEY_CURRENT_USER, registry, L"Calendar");
    }
    return static_cast<int>(events.size());
  } catch (...) {
    return -3;
  }
}
