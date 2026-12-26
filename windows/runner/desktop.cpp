#include "desktop.h"

#include <commdlg.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <shellapi.h>
#include <shlobj.h>

#include <algorithm>
#include <filesystem>
#include <fstream>
#include <stdexcept>
#include <thread>

#include "calendar.h"
#include "resource.h"
#include "utils.h"

namespace {
using Value = flutter::EncodableValue;
using Map = flutter::EncodableMap;
using List = flutter::EncodableList;
using Result = flutter::MethodResult<Value>;
using Path = std::filesystem::path;

constexpr wchar_t kSettings[] = L"Software\\com.yyn123\\haowai";
constexpr UINT kCalendarDone = WM_APP + 8;
std::unique_ptr<Result> calendar_reply;
constexpr UINT kTrayMessage = WM_APP + 7;
const UINT taskbar_created = RegisterWindowMessageW(L"TaskbarCreated");
bool close_to_tray = false;
bool tray_added = false;
bool exiting = false;
bool close_after_schedule = false;

NOTIFYICONDATAW Tray(HWND window) {
  NOTIFYICONDATAW data{};
  data.cbSize = sizeof(data);
  data.uID = 1;
  data.hWnd = window;
  data.uFlags = NIF_MESSAGE | NIF_TIP | NIF_ICON;
  data.uCallbackMessage = kTrayMessage;
  data.hIcon =
      LoadIcon(GetModuleHandle(nullptr), MAKEINTRESOURCE(IDI_APP_ICON));
  wcscpy_s(data.szTip, L"号外");
  return data;
}

bool ShowTray(HWND hwnd, bool show) {
  if (tray_added != show) {
    auto data = Tray(hwnd);
    tray_added = Shell_NotifyIconW(show ? NIM_ADD : NIM_DELETE, &data) && show;
  }
  return tray_added;
}

void ShowApp(HWND hwnd) {
  ShowWindow(hwnd, IsIconic(hwnd) ? SW_RESTORE : SW_SHOW);
  SetForegroundWindow(hwnd);
}

void SavePlacement(HWND hwnd) {
  WINDOWPLACEMENT pos{};
  pos.length = sizeof(pos);
  if (!GetWindowPlacement(hwnd, &pos) || pos.showCmd == SW_HIDE) return;
  if (pos.showCmd != SW_SHOWMAXIMIZED) {
    pos.showCmd =
        (pos.flags & WPF_RESTORETOMAXIMIZED) ? SW_SHOWMAXIMIZED : SW_SHOWNORMAL;
  }
  pos.flags = 0;
  RegSetKeyValueW(HKEY_CURRENT_USER, kSettings, L"Placement", REG_BINARY, &pos,
                  sizeof(pos));
}

std::string DeviceId() {
  GUID id{};
  DWORD size = sizeof(id);
  if (RegGetValueW(HKEY_CURRENT_USER, kSettings, L"Device", RRF_RT_REG_BINARY,
                   nullptr, &id, &size) != ERROR_SUCCESS ||
      size != sizeof(id)) {
    if (FAILED(CoCreateGuid(&id)) ||
        RegSetKeyValueW(HKEY_CURRENT_USER, kSettings, L"Device", REG_BINARY,
                        &id, sizeof(id)) != ERROR_SUCCESS)
      return {};
  }
  wchar_t guid[40]{};
  StringFromGUID2(id, guid, 40);
  auto hex = Utf8FromUtf16(guid).substr(1, 36);
  hex.erase(std::remove(hex.begin(), hex.end(), '-'), hex.end());
  for (auto& ch : hex) ch = static_cast<char>(tolower(ch));
  return hex;
}

std::wstring Wide(const std::string& value) {
  if (value.empty()) return {};
  const int size = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
                                       value.c_str(), -1, nullptr, 0);
  if (!size) throw std::runtime_error("文件名无效");
  std::wstring text(size, 0);
  MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, value.c_str(), -1,
                      text.data(), size);
  text.pop_back();
  return text;
}

std::wstring SafeName(std::wstring name) {
  for (auto& ch : name) {
    if (ch < 32 || wcschr(L"<>:\"/\\|?*", ch)) ch = L'_';
  }
  while (!name.empty() && (name.back() == L' ' || name.back() == L'.')) {
    name.pop_back();
  }
  if (name.empty()) throw std::runtime_error("文件名无效");
  return name;
}

constexpr wchar_t kImage[] = L"图片\0*.png;*.jpg;*.jpeg;*.webp;*.gif;*.bmp\0";
constexpr wchar_t kText[] = L"文本\0*.txt\0";
constexpr wchar_t kAll[] = L"所有文件\0*.*\0";

std::vector<Path> Dialog(HWND owner, const wchar_t* filter,
                         const std::wstring& name = {}, bool multiple = false) {
  std::vector<wchar_t> buffer(65536);
  if (name.size() > 255) throw std::runtime_error("文件名过长");
  std::copy(name.begin(), name.end(), buffer.begin());
  OPENFILENAMEW dialog{};
  dialog.lStructSize = sizeof(dialog);
  dialog.hwndOwner = owner;
  dialog.lpstrFilter = filter;
  dialog.lpstrFile = buffer.data();
  dialog.nMaxFile = static_cast<DWORD>(buffer.size());
  dialog.Flags = OFN_EXPLORER | OFN_NOCHANGEDIR | OFN_PATHMUSTEXIST |
                 (multiple ? OFN_ALLOWMULTISELECT : 0);
  if (name.empty()) {
    dialog.Flags |= OFN_FILEMUSTEXIST;
    if (GetOpenFileNameW(&dialog)) {
      const wchar_t* part = buffer.data() + wcslen(buffer.data()) + 1;
      if (multiple && *part) {
        std::vector<Path> files;
        for (; *part; part += wcslen(part) + 1) {
          files.push_back(Path(buffer.data()) / part);
        }
        return files;
      }
      return {Path(buffer.data())};
    }
  } else {
    dialog.Flags |= OFN_OVERWRITEPROMPT;
    const auto dot = name.rfind(L'.');
    if (dot != std::wstring::npos) dialog.lpstrDefExt = name.c_str() + dot + 1;
    if (GetSaveFileNameW(&dialog)) return {Path(buffer.data())};
  }
  if (CommDlgExtendedError()) throw std::runtime_error("文件选择失败");
  return {};
}

std::vector<uint8_t> Read(const Path& file, size_t cap) {
  const auto size = std::filesystem::file_size(file);
  if (size > cap) throw std::runtime_error("文件太大");
  std::vector<uint8_t> bytes(static_cast<size_t>(size));
  std::ifstream input(file, std::ios::binary);
  if (!input.read(reinterpret_cast<char*>(bytes.data()), bytes.size())) {
    throw std::runtime_error("文件读取失败");
  }
  return bytes;
}

template <typename T>
void Write(const Path& file, const T& data) {
  std::ofstream out(file, std::ios::binary);
  out.write(reinterpret_cast<const char*>(data.data()), data.size());
  out.close();
  if (!out) throw std::runtime_error("保存失败");
}

bool Launch(HWND owner, const std::wstring& path) {
  return reinterpret_cast<INT_PTR>(ShellExecuteW(
             owner, L"open", path.c_str(), nullptr, nullptr, SW_SHOWNORMAL)) >
         32;
}

bool Attachment(HWND owner, const Path& source, const std::wstring& name,
                bool save) {
  Path target;
  if (save) {
    auto selection = Dialog(owner, kAll, name);
    if (selection.empty()) return false;
    target = selection.front();
  } else {
    auto ext = Path(name).extension().wstring();
    for (auto& ch : ext) ch = static_cast<wchar_t>(towlower(ch));
    const std::wstring safe =
        L"|.pdf|.txt|.csv|.docx|.xlsx|.pptx|.png|.jpg|.jpeg|.gif|.bmp|"
        L".webp|.mp3|.wav|.mp4|.mov|.zip|.7z|.rar|";
    if (ext.empty() || safe.find(L"|" + ext + L"|") == std::wstring::npos) {
      throw std::runtime_error("此类型的附件仅支持另存为");
    }
    const Path directory = source.parent_path() / L"preview";
    std::filesystem::create_directories(directory);
    target = directory / (source.filename().wstring() + ext);
  }
  if (!CopyFileW(source.c_str(), target.c_str(), FALSE)) {
    throw std::runtime_error("附件保存失败");
  }
  std::ofstream zone(Path(target.wstring() + L":Zone.Identifier"));
  zone << "[ZoneTransfer]\nZoneId=3\n";
  zone.close();
  if (!save && !Launch(owner, target.wstring())) {
    throw std::runtime_error("没有可打开此附件的应用");
  }
  return true;
}

void Handle(HWND hwnd, const flutter::MethodCall<Value>& call,
            std::unique_ptr<Result> result) {
  const auto& method = call.method_name();
  const Map empty;
  const Map* params =
      call.arguments() ? std::get_if<Map>(call.arguments()) : nullptr;
  const auto& args = params ? *params : empty;
  auto str = [&](const char* key) {
    return std::get<std::string>(args.at(Value(key)));
  };
  try {
    if (method == "deviceId") {
      result->Success(Value(DeviceId()));
    } else if (method == "closeToTray") {
      result->Success(Value(close_to_tray));
    } else if (method == "setCloseToTray") {
      close_to_tray = std::get<bool>(args.at(Value("value")));
      DWORD value = close_to_tray;
      RegSetKeyValueW(HKEY_CURRENT_USER, kSettings, L"CloseToTray", REG_DWORD,
                      &value, sizeof(value));
      ShowTray(hwnd, close_to_tray);
      result->Success();
    } else if (method == "openUrl") {
      auto url = str("url");
      result->Success(Value(
          (url.rfind("https://", 0) == 0 || url.rfind("http://", 0) == 0) &&
          Launch(hwnd, Wide(url))));
    } else if (method == "pickFiles") {
      List files;
      for (const auto& path : Dialog(hwnd, kAll, {}, true)) {
        files.emplace_back(Utf8FromUtf16(path.c_str()));
      }
      result->Success(Value(files));
    } else if (method == "openFile" || method == "saveFile") {
      result->Success(
          Value(Attachment(hwnd, Wide(str("path")), SafeName(Wide(str("name"))),
                           method == "saveFile")));
    } else if (method == "pickImage" || method == "importText") {
      bool image = method == "pickImage";
      auto files = Dialog(hwnd, image ? kImage : kText);
      if (files.empty()) return result->Success();
      auto bytes = Read(files.front(), (image ? 5 : 4) * 1024 * 1024);
      if (image) return result->Success(Value(std::move(bytes)));
      std::string text(bytes.begin(), bytes.end());
      if (text.rfind("\xef\xbb\xbf", 0) == 0) text.erase(0, 3);
      result->Success(Value(text));
    } else if (method == "saveImage" || method == "exportText") {
      const bool image = method == "saveImage";
      auto files =
          Dialog(hwnd, image ? kAll : kText, SafeName(Wide(str("filename"))));
      if (files.empty()) return result->Success(Value("cancelled"));
      if (image) {
        Write(files.front(),
              std::get<std::vector<uint8_t>>(args.at(Value("bytes"))));
      } else {
        Write(files.front(), str("content"));
      }
      result->Success(Value("ok"));
    } else if (method == "calendarPermission") {
      result->Success(Value(CalendarPermission()));
    } else if (method == "calendarRequestPermission") {
      result->Success(Value(CalendarPermission() ? "granted" : "denied"));
    } else if (method == "calendarOpenSettings") {
      Launch(hwnd, L"ms-settings:notifications");
      result->Success();
    } else if (method == "calendarSync") {
      if (calendar_reply) return result->Success(Value(-3));
      std::thread worker([hwnd, json = str("json")] {
        int code = -3;
        if (SUCCEEDED(CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED))) {
          code = SyncCalendar(json);
          CoUninitialize();
        }
        PostMessage(hwnd, kCalendarDone, 0, code);
      });
      calendar_reply = std::move(result);
      worker.detach();
    } else if (method == "notify") {
      Notify(str("title"), str("body"));
      result->Success();
    } else {
      result->NotImplemented();
    }
  } catch (const std::filesystem::filesystem_error&) {
    result->Error("file", "文件操作失败");
  } catch (const std::runtime_error& e) {
    result->Error("file", e.what());
  } catch (...) {
    result->Error("native", "操作失败");
  }
}
}  // namespace

void RegisterDesktop(HWND hwnd, flutter::BinaryMessenger* messenger) {
  DWORD value = 0;
  DWORD size = sizeof(value);
  RegGetValueW(HKEY_CURRENT_USER, kSettings, L"CloseToTray", RRF_RT_REG_DWORD,
               nullptr, &value, &size);
  close_to_tray = value != 0;
  ShowTray(hwnd, close_to_tray);
  for (auto name : {"haowai/native", "board/files"}) {
    flutter::MethodChannel<Value> channel(
        messenger, name, &flutter::StandardMethodCodec::GetInstance());
    channel.SetMethodCallHandler([hwnd](const auto& call, auto result) {
      Handle(hwnd, call, std::move(result));
    });
  }
}

void RestoreDesktop(HWND hwnd) {
  WINDOWPLACEMENT pos{};
  DWORD size = sizeof(pos);
  if (RegGetValueW(HKEY_CURRENT_USER, kSettings, L"Placement",
                   RRF_RT_REG_BINARY, nullptr, &pos, &size) == ERROR_SUCCESS &&
      size == sizeof(pos) && pos.length == sizeof(pos) &&
      (pos.showCmd == SW_SHOWMAXIMIZED || pos.showCmd == SW_SHOWNORMAL)) {
    SetWindowPlacement(hwnd, &pos);
  } else {
    ShowWindow(hwnd, SW_SHOWNORMAL);
  }
}

std::optional<LRESULT> DesktopMessage(HWND hwnd, UINT message, WPARAM,
                                      LPARAM lparam) {
  if (message == kCalendarDone) {
    if (auto result = std::move(calendar_reply))
      result->Success(Value(static_cast<int>(lparam)));
    if (close_after_schedule) {
      close_after_schedule = false;
      PostMessage(hwnd, WM_CLOSE, 0, 0);
    }
    return 0;
  }
  if (message == WM_GETMINMAXINFO) {
    auto info = reinterpret_cast<MINMAXINFO*>(lparam);
    const int dpi = static_cast<int>(GetDpiForWindow(hwnd));
    info->ptMinTrackSize = {MulDiv(520, dpi, 96), MulDiv(480, dpi, 96)};
    return 0;
  }
  if (message == WM_CLOSE) {
    SavePlacement(hwnd);
    if (!exiting && close_to_tray && ShowTray(hwnd, true)) {
      ShowWindow(hwnd, SW_HIDE);
      return 0;
    }
    if (calendar_reply) {
      close_after_schedule = true;
      return 0;
    }
  }
  if (message == WM_EXITSIZEMOVE || message == WM_QUERYENDSESSION) {
    SavePlacement(hwnd);
  }
  if (message == WM_DESTROY) {
    calendar_reply.reset();
    ShowTray(hwnd, false);
  }
  if (message == taskbar_created && close_to_tray) {
    tray_added = false;
    if (!ShowTray(hwnd, true)) ShowApp(hwnd);
  }
  if (message == kTrayMessage) {
    if (lparam == WM_LBUTTONUP) ShowApp(hwnd);
    if (lparam == WM_RBUTTONUP) {
      POINT point{};
      GetCursorPos(&point);
      HMENU menu = CreatePopupMenu();
      AppendMenuW(menu, MF_STRING, 1, L"打开号外");
      AppendMenuW(menu, MF_STRING, 2, L"退出");
      SetForegroundWindow(hwnd);
      const int selected = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON,
                                          point.x, point.y, 0, hwnd, nullptr);
      DestroyMenu(menu);
      if (selected == 1) ShowApp(hwnd);
      if (selected == 2) {
        exiting = true;
        PostMessage(hwnd, WM_CLOSE, 0, 0);
      }
    }
    return 0;
  }
  return std::nullopt;
}
