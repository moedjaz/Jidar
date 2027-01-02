#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <cstdint>
#include <cstring>
#include <cwchar>
#include <string>
#include <vector>

#include "flutter_window.h"
#include "platform_bridge.h"
#include "utils.h"

namespace {

constexpr wchar_t kWindowClassName[] = L"FLUTTER_RUNNER_WIN32_WINDOW";
constexpr wchar_t kWindowTitle[] = L"Jidar";

std::wstring CurrentExePath() {
  std::vector<wchar_t> buffer(32768, L'\0');
  const DWORD length = ::GetModuleFileNameW(
      nullptr, buffer.data(), static_cast<DWORD>(buffer.size()));
  return std::wstring(buffer.data(), length);
}

// Resolve substituted drives, symlinks and case so two spellings of the same
// executable (for example U:\ vs C:\...) compare equal.
std::wstring CanonicalPath(const std::wstring& path) {
  HANDLE file = ::CreateFileW(
      path.c_str(), FILE_READ_ATTRIBUTES,
      FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr,
      OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return path;
  std::vector<wchar_t> buffer(32768, L'\0');
  const DWORD length = ::GetFinalPathNameByHandleW(
      file, buffer.data(), static_cast<DWORD>(buffer.size()),
      FILE_NAME_NORMALIZED | VOLUME_NAME_DOS);
  ::CloseHandle(file);
  if (length == 0 || length >= buffer.size()) return path;
  std::wstring result(buffer.data(), length);
  if (result.rfind(L"\\\\?\\", 0) == 0) result = result.substr(4);
  return result;
}

// One instance per executable: a debug test build and the installed app stay
// independent, while launching the same jidar.exe twice reuses its window.
std::wstring InstanceMutexName() {
  std::wstring path = CanonicalPath(CurrentExePath());
  for (auto& ch : path) {
    if (ch >= L'A' && ch <= L'Z') ch = static_cast<wchar_t>(ch - L'A' + L'a');
  }
  uint64_t hash = 1469598103934665603ULL;
  for (wchar_t ch : path) {
    hash ^= static_cast<uint16_t>(ch);
    hash *= 1099511628211ULL;
  }
  wchar_t name[64] = {};
  swprintf_s(name, L"Local\\Jidar.SingleInstance.%016llx",
             static_cast<unsigned long long>(hash));
  return std::wstring(name);
}

struct FindWindowData {
  std::wstring exe_path;
  HWND found = nullptr;
};

BOOL CALLBACK FindExistingWindowCallback(HWND window, LPARAM lparam) {
  auto* data = reinterpret_cast<FindWindowData*>(lparam);
  wchar_t class_name[128] = {};
  if (::GetClassNameW(window, class_name, 128) == 0 ||
      wcscmp(class_name, kWindowClassName) != 0) {
    return TRUE;
  }
  wchar_t title[64] = {};
  if (::GetWindowTextW(window, title, 64) == 0 ||
      wcscmp(title, kWindowTitle) != 0) {
    return TRUE;
  }
  DWORD process_id = 0;
  ::GetWindowThreadProcessId(window, &process_id);
  if (process_id == 0) return TRUE;
  HANDLE process = ::OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, process_id);
  if (!process) return TRUE;
  std::vector<wchar_t> path(32768, L'\0');
  DWORD size = static_cast<DWORD>(path.size());
  const bool ok = ::QueryFullProcessImageNameW(process, 0, path.data(), &size) != FALSE;
  ::CloseHandle(process);
  if (ok && _wcsicmp(CanonicalPath(std::wstring(path.data(), size)).c_str(),
                     data->exe_path.c_str()) == 0) {
    data->found = window;
    return FALSE;
  }
  return TRUE;
}

// A second launch must not spawn another process or tray icon. Ask the
// existing window to show itself (even when hidden in the tray) and exit.
void FocusExistingWindow() {
  FindWindowData data;
  data.exe_path = CanonicalPath(CurrentExePath());
  for (int attempt = 0; attempt < 40 && !data.found; ++attempt) {
    ::EnumWindows(FindExistingWindowCallback, reinterpret_cast<LPARAM>(&data));
    if (!data.found) ::Sleep(50);
  }
  if (data.found) {
    DWORD process_id = 0;
    ::GetWindowThreadProcessId(data.found, &process_id);
    if (process_id != 0) ::AllowSetForegroundWindow(process_id);
    ::PostMessageW(data.found, platform_bridge::kRestoreWindowMessage, 0, 0);
  }
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Single-instance guard: keep the mutex handle open for the process lifetime.
  const std::wstring mutex_name = InstanceMutexName();
  HANDLE single_instance =
      ::CreateMutexW(nullptr, TRUE, mutex_name.c_str());
  if (single_instance && ::GetLastError() == ERROR_ALREADY_EXISTS) {
    FocusExistingWindow();
    ::CloseHandle(single_instance);
    return EXIT_SUCCESS;
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"Jidar", origin, size)) {
    if (single_instance) ::CloseHandle(single_instance);
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  if (single_instance) ::CloseHandle(single_instance);
  ::CoUninitialize();
  return EXIT_SUCCESS;
}
