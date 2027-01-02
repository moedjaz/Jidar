#include "platform_bridge.h"

#include <dpapi.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <flutter_plugin_registrar.h>
#include <flutter_texture_registrar.h>
#include <shellapi.h>
#include <shlwapi.h>
#include <wincodec.h>
#include <wtsapi32.h>

#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Security.Credentials.h>
#include <winrt/Windows.Security.Cryptography.h>
#include <winrt/Windows.Storage.Streams.h>

#include <array>
#include <atomic>
#include <cctype>
#include <bcrypt.h>
#include <fstream>
#include <memory>
#include <string>
#include <thread>
#include <vector>

#include "resource.h"
#include "video_media.h"

#ifndef WDA_EXCLUDEFROMCAPTURE
#define WDA_EXCLUDEFROMCAPTURE 0x00000011
#endif

namespace {

namespace WSC = winrt::Windows::Security::Credentials;
namespace WSCrypto = winrt::Windows::Security::Cryptography;

constexpr UINT kTrayMessage = WM_APP + 42;
constexpr UINT kCompleteMessage = WM_APP + 41;
constexpr UINT_PTR kVideoTimerId = 0x4A56;
constexpr UINT_PTR kTrayCleanupTimerId = 0x4A57;
constexpr UINT kTrayCleanupDelayMs = 12000;
constexpr wchar_t kHelloFile[] = L"winhello.dat";
constexpr size_t kMaxVaultPathLength = 1024;
constexpr size_t kMaxImageInputBytes = 64 * 1024 * 1024;
constexpr UINT kMaxImageDimension = 8192;
constexpr int kMaxConcurrentWorkers = 4;

std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> g_channel;
std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> g_video_channel;
std::atomic<HWND> g_window{nullptr};
bool g_tray_added = false;
bool g_tray_enabled = false;
bool g_temp_tray_icon = false;
bool g_hide_notice_shown = false;
std::atomic<int> g_workers{0};

/// Windows Hello credentials are created per vault so two vaults never share one.
std::wstring HelloCredentialName(const std::string& vault_path) {
  uint64_t hash = 1469598103934665603ULL;
  for (unsigned char c : vault_path) {
    hash ^= c;
    hash *= 1099511628211ULL;
  }
  wchar_t suffix[24] = {};
  swprintf_s(suffix, L"%016llx", static_cast<unsigned long long>(hash));
  return std::wstring(L"Jidar Vault ") + suffix;
}

/// Rejects empty, relative, traversing or absurdly long vault paths from Dart.
bool ValidVaultPath(const std::string& vault_path) {
  if (vault_path.empty() || vault_path.size() > kMaxVaultPathLength) return false;
  for (unsigned char c : vault_path) {
    if (c < 0x20) return false;
  }
  if (vault_path.find("..") != std::string::npos) return false;
  bool absolute = (vault_path.size() >= 2 && vault_path[1] == ':') ||
                  (vault_path.size() >= 2 && vault_path[0] == '\\\\' && vault_path[1] == '\\\\') ||
                  vault_path[0] == '/' || vault_path[0] == '\\';
  return absolute;
}

bool GetBytes(const flutter::EncodableMap& args, const char* key,
              std::vector<uint8_t>* out) {
  auto it = args.find(flutter::EncodableValue(std::string(key)));
  if (it == args.end()) return false;
  if (auto* value = std::get_if<std::vector<uint8_t>>(&it->second)) {
    *out = *value;
    return true;
  }
  return false;
}

void Zeroize(std::vector<uint8_t>* bytes) {
  if (!bytes->empty()) {
    SecureZeroMemory(bytes->data(), bytes->size());
    bytes->clear();
  }
}

struct Completion {
  std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result;
  std::unique_ptr<flutter::EncodableValue> value;
  std::string error;
};

std::wstring Utf8ToWide(const std::string& input) {
  if (input.empty()) return std::wstring();
  int size = MultiByteToWideChar(CP_UTF8, 0, input.c_str(), -1, nullptr, 0);
  std::wstring out(size > 0 ? size - 1 : 0, L'\0');
  if (size > 0) {
    MultiByteToWideChar(CP_UTF8, 0, input.c_str(), -1, out.data(), size);
  }
  return out;
}

std::string GetString(const flutter::EncodableMap& args, const char* key) {
  auto it = args.find(flutter::EncodableValue(std::string(key)));
  if (it == args.end()) return std::string();
  if (auto* value = std::get_if<std::string>(&it->second)) return *value;
  return std::string();
}

bool GetBool(const flutter::EncodableMap& args, const char* key) {
  auto it = args.find(flutter::EncodableValue(std::string(key)));
  if (it == args.end()) return false;
  if (auto* value = std::get_if<bool>(&it->second)) return *value;
  return false;
}

int64_t GetInt(const flutter::EncodableMap& args, const char* key) {
  auto it = args.find(flutter::EncodableValue(std::string(key)));
  if (it == args.end()) return 0;
  if (auto* value = std::get_if<int32_t>(&it->second)) return *value;
  if (auto* value = std::get_if<int64_t>(&it->second)) return *value;
  if (auto* value = std::get_if<double>(&it->second)) return static_cast<int64_t>(*value);
  return 0;
}

bool IsHttpUrl(const std::string& url) {
  if (url.empty() || url.size() > 4096) return false;
  for (unsigned char c : url) {
    if (c < 0x20 || c == 0x7F) return false;
  }
  std::string lower = url;
  for (char& c : lower) c = static_cast<char>(tolower(static_cast<unsigned char>(c)));
  return lower.rfind("https://", 0) == 0 || lower.rfind("http://", 0) == 0;
}

bool OpenWithShell(const std::wstring& target) {
  if (target.empty()) return false;
  HINSTANCE result =
      ShellExecuteW(nullptr, L"open", target.c_str(), nullptr, nullptr, SW_SHOWNORMAL);
  return reinterpret_cast<INT_PTR>(result) > 32;
}

/// Decodes an image (for example HEIC/HEIF when the Windows HEIF extensions are
/// installed) to PNG bytes with the Windows Imaging Component. Returns an empty
/// vector when the codec is not available on this machine.
std::vector<uint8_t> DecodeImageToPng(const std::vector<uint8_t>& input) {
  std::vector<uint8_t> out;
  if (input.empty() || input.size() > kMaxImageInputBytes) return out;
  try {
    winrt::init_apartment(winrt::apartment_type::multi_threaded);
  } catch (...) {
    // COM may already be initialised on this thread; WIC still works.
  }
  IWICImagingFactory* factory = nullptr;
  if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(&factory))) ||
      !factory) {
    return out;
  }
  IStream* input_stream =
      SHCreateMemStream(input.data(), static_cast<UINT>(input.size()));
  if (!input_stream) {
    factory->Release();
    return out;
  }
  IWICBitmapDecoder* decoder = nullptr;
  HRESULT hr = factory->CreateDecoderFromStream(
      input_stream, nullptr, WICDecodeMetadataCacheOnLoad, &decoder);
  if (SUCCEEDED(hr) && decoder) {
    IWICBitmapFrameDecode* frame = nullptr;
    hr = decoder->GetFrame(0, &frame);
    if (SUCCEEDED(hr) && frame) {
      UINT source_width = 0, source_height = 0;
      frame->GetSize(&source_width, &source_height);
      if (source_width == 0 || source_height == 0 ||
          source_width > kMaxImageDimension || source_height > kMaxImageDimension) {
        frame->Release();
        decoder->Release();
        input_stream->Release();
        factory->Release();
        return out;
      }
      IWICFormatConverter* converter = nullptr;
      hr = factory->CreateFormatConverter(&converter);
      if (SUCCEEDED(hr) && converter) {
        hr = converter->Initialize(frame, GUID_WICPixelFormat32bppBGRA,
                                   WICBitmapDitherTypeNone, nullptr, 0.0,
                                   WICBitmapPaletteTypeCustom);
        if (SUCCEEDED(hr)) {
          UINT width = 0, height = 0;
          converter->GetSize(&width, &height);
          IStream* output_stream = nullptr;
          if (SUCCEEDED(CreateStreamOnHGlobal(nullptr, TRUE, &output_stream)) &&
              output_stream && width > 0 && height > 0) {
            IWICBitmapEncoder* encoder = nullptr;
            if (SUCCEEDED(factory->CreateEncoder(GUID_ContainerFormatPng, nullptr,
                                                 &encoder)) &&
                encoder) {
              if (SUCCEEDED(encoder->Initialize(output_stream, WICBitmapEncoderNoCache))) {
                IWICBitmapFrameEncode* out_frame = nullptr;
                if (SUCCEEDED(encoder->CreateNewFrame(&out_frame, nullptr)) && out_frame) {
                  out_frame->Initialize(nullptr);
                  out_frame->SetSize(width, height);
                  WICPixelFormatGUID format = GUID_WICPixelFormat32bppBGRA;
                  out_frame->SetPixelFormat(&format);
                  if (SUCCEEDED(out_frame->WriteSource(converter, nullptr)) &&
                      SUCCEEDED(out_frame->Commit()) && SUCCEEDED(encoder->Commit())) {
                    STATSTG stat{};
                    if (SUCCEEDED(output_stream->Stat(&stat, STATFLAG_NONAME)) &&
                        stat.cbSize.QuadPart > 0) {
                      HGLOBAL global = nullptr;
                      if (SUCCEEDED(GetHGlobalFromStream(output_stream, &global)) &&
                          global) {
                        void* data = GlobalLock(global);
                        if (data) {
                          out.assign(static_cast<uint8_t*>(data),
                                     static_cast<uint8_t*>(data) +
                                         static_cast<size_t>(stat.cbSize.QuadPart));
                          GlobalUnlock(global);
                        }
                      }
                    }
                  }
                  out_frame->Release();
                }
              }
              encoder->Release();
            }
            output_stream->Release();
          }
        }
        converter->Release();
      }
      frame->Release();
    }
    decoder->Release();
  }
  input_stream->Release();
  factory->Release();
  return out;
}

bool DpapiProtect(const std::vector<uint8_t>& data, const std::string& entropy,
                  std::vector<uint8_t>* out) {
  DATA_BLOB input{static_cast<DWORD>(data.size()),
                  reinterpret_cast<BYTE*>(const_cast<uint8_t*>(data.data()))};
  DATA_BLOB extra{static_cast<DWORD>(entropy.size()),
                  reinterpret_cast<BYTE*>(const_cast<char*>(entropy.data()))};
  DATA_BLOB output{};
  if (!CryptProtectData(&input, L"Jidar Windows Hello", &extra, nullptr, nullptr,
                        CRYPTPROTECT_UI_FORBIDDEN, &output)) {
    return false;
  }
  out->assign(output.pbData, output.pbData + output.cbData);
  LocalFree(output.pbData);
  return true;
}

bool DpapiUnprotect(const std::vector<uint8_t>& data, const std::string& entropy,
                    std::vector<uint8_t>* out) {
  DATA_BLOB input{static_cast<DWORD>(data.size()),
                  reinterpret_cast<BYTE*>(const_cast<uint8_t*>(data.data()))};
  DATA_BLOB extra{static_cast<DWORD>(entropy.size()),
                  reinterpret_cast<BYTE*>(const_cast<char*>(entropy.data()))};
  DATA_BLOB output{};
  if (!CryptUnprotectData(&input, nullptr, &extra, nullptr, nullptr,
                          CRYPTPROTECT_UI_FORBIDDEN, &output)) {
    return false;
  }
  out->assign(output.pbData, output.pbData + output.cbData);
  SecureZeroMemory(output.pbData, output.cbData);
  LocalFree(output.pbData);
  return true;
}

std::wstring HelloPath(const std::string& vault_path) {
  std::wstring path = Utf8ToWide(vault_path);
  if (!path.empty() && path.back() != L'\\' && path.back() != L'/') {
    path.push_back(L'\\');
  }
  path += kHelloFile;
  return path;
}

bool WriteBytes(const std::wstring& path, const std::vector<uint8_t>& bytes) {
  std::ofstream file(path, std::ios::binary | std::ios::trunc);
  if (!file) return false;
  file.write(reinterpret_cast<const char*>(bytes.data()),
             static_cast<std::streamsize>(bytes.size()));
  return file.good();
}

bool ReadBytes(const std::wstring& path, std::vector<uint8_t>* bytes) {
  std::ifstream file(path, std::ios::binary);
  if (!file) return false;
  bytes->assign(std::istreambuf_iterator<char>(file), std::istreambuf_iterator<char>());
  return true;
}

void PostCompletion(
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result,
    std::unique_ptr<flutter::EncodableValue> value, const std::string& error) {
  HWND window = g_window.load();
  if (!window) {
    result.reset();
    return;
  }
  auto* completion = new Completion{std::move(result), std::move(value), error};
  if (!PostMessage(window, kCompleteMessage, 0, reinterpret_cast<LPARAM>(completion))) {
    delete completion;
  }
}

void SendEvent(const char* event) {
  if (!g_channel) return;
  g_channel->InvokeMethod(
      "nativeEvent",
      std::make_unique<flutter::EncodableValue>(std::string(event)));
}

/// Reserves a worker slot so a burst of calls cannot spawn unbounded threads.
bool TryEnterWorker() {
  int current = g_workers.load();
  while (current < kMaxConcurrentWorkers) {
    if (g_workers.compare_exchange_weak(current, current + 1)) return true;
  }
  return false;
}

/// Each native worker holds one slot for its lifetime.
struct WorkerSlot {
  bool ok;
  WorkerSlot() : ok(TryEnterWorker()) {}
  ~WorkerSlot() {
    if (ok) g_workers.fetch_sub(1);
  }
};

/// Returns false (after answering the call) when Jidar is already busy.
bool AdmitWorker(std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>* result,
                 WorkerSlot* slot) {
  if (slot->ok) return true;
  (*result)->Error("busy", "Jidar is busy, try again");
  return false;
}

void AddTrayIcon(HWND window) {
  if (g_tray_added) return;
  NOTIFYICONDATAW nid{};
  nid.cbSize = sizeof(nid);
  nid.hWnd = window;
  nid.uID = 1;
  nid.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
  nid.uCallbackMessage = kTrayMessage;
  nid.hIcon = LoadIconW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON));
  wcscpy_s(nid.szTip, L"Jidar");
  g_tray_added = Shell_NotifyIconW(NIM_ADD, &nid) != FALSE;
}

void RemoveTrayIcon() {
  HWND window = g_window.load();
  if (window) ::KillTimer(window, kTrayCleanupTimerId);
  g_temp_tray_icon = false;
  if (!g_tray_added) return;
  NOTIFYICONDATAW nid{};
  nid.cbSize = sizeof(nid);
  nid.hWnd = window;
  nid.uID = 1;
  Shell_NotifyIconW(NIM_DELETE, &nid);
  g_tray_added = false;
}

void ShowBalloon(const std::string& title, const std::string& body) {
  HWND window = g_window.load();
  if (!window) return;
  bool was_added = g_tray_added;
  AddTrayIcon(window);
  NOTIFYICONDATAW nid{};
  nid.cbSize = sizeof(nid);
  nid.hWnd = window;
  nid.uID = 1;
  nid.uFlags = NIF_INFO;
  nid.dwInfoFlags = NIIF_INFO;
  std::wstring wide_title = Utf8ToWide(title);
  std::wstring wide_body = Utf8ToWide(body);
  wcsncpy_s(nid.szInfoTitle, wide_title.c_str(), _TRUNCATE);
  wcsncpy_s(nid.szInfo, wide_body.c_str(), _TRUNCATE);
  Shell_NotifyIconW(NIM_MODIFY, &nid);
  if (!was_added && !g_tray_enabled) {
    // The tray icon only exists while the balloon is visible; it is removed on
    // timeout/click or after a short delay so it never lingers in the tray.
    g_temp_tray_icon = true;
    ::SetTimer(window, kTrayCleanupTimerId, kTrayCleanupDelayMs, nullptr);
  }
}

void RestoreWindow(HWND window) {
  if (!window) return;
  if (::IsIconic(window)) {
    ::ShowWindow(window, SW_RESTORE);
  } else if (!::IsWindowVisible(window)) {
    ::ShowWindow(window, SW_SHOW);
  }
  ::SetForegroundWindow(window);
}

void ShowTrayMenu(HWND window) {
  HMENU menu = ::CreatePopupMenu();
  if (!menu) return;
  ::AppendMenuW(menu, MF_STRING, 1, L"Open Jidar");
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  ::AppendMenuW(menu, MF_STRING, 2, L"Quit Jidar");
  POINT pt{};
  ::GetCursorPos(&pt);
  ::SetForegroundWindow(window);
  const int command = ::TrackPopupMenuEx(
      menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON, pt.x, pt.y, window,
      nullptr);
  ::DestroyMenu(menu);
  ::PostMessageW(window, WM_NULL, 0, 0);
  if (command == 1) {
    RestoreWindow(window);
  } else if (command == 2) {
    g_tray_enabled = false;
    RemoveTrayIcon();
    ::PostMessageW(window, WM_CLOSE, 0, 0);
  }
}

// Runs only on a worker thread that has initialised a multi-threaded WinRT
// apartment: C++/WinRT asserts when an async operation is blocked on an STA.
bool HelloAvailableBlocking() {
  return WSC::KeyCredentialManager::IsSupportedAsync().get();
}

void HelloAvailableWorker(
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  WorkerSlot slot;
  if (!AdmitWorker(&result, &slot)) return;
  bool available = false;
  try {
    winrt::init_apartment(winrt::apartment_type::multi_threaded);
    available = HelloAvailableBlocking();
  } catch (...) {
    available = false;
  }
  PostCompletion(std::move(result),
                 std::make_unique<flutter::EncodableValue>(available), "");
}

void HelloEnrollWorker(
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result,
    std::string vault_path, std::vector<uint8_t> secret, std::string entropy) {
  WorkerSlot slot;
  if (!AdmitWorker(&result, &slot)) {
    Zeroize(&secret);
    return;
  }
  const std::wstring credential = HelloCredentialName(vault_path);
  try {
    winrt::init_apartment(winrt::apartment_type::multi_threaded);
    auto created = WSC::KeyCredentialManager::RequestCreateAsync(
                       credential, WSC::KeyCredentialCreationOption::ReplaceExisting)
                       .get();
    if (created.Status() != WSC::KeyCredentialStatus::Success) {
      Zeroize(&secret);
      PostCompletion(std::move(result),
                     std::make_unique<flutter::EncodableValue>(false),
                     "Windows Hello is not set up on this account");
      return;
    }
    std::vector<uint8_t> blob;
    if (secret.empty() || !DpapiProtect(secret, entropy, &blob) ||
        !WriteBytes(HelloPath(vault_path), blob)) {
      // Do not leave a credential behind when the secret could not be stored.
      WSC::KeyCredentialManager::DeleteAsync(credential).get();
      Zeroize(&secret);
      PostCompletion(std::move(result),
                     std::make_unique<flutter::EncodableValue>(false),
                     "Could not store the Windows Hello key");
      return;
    }
    Zeroize(&secret);
    PostCompletion(std::move(result),
                   std::make_unique<flutter::EncodableValue>(true), "");
  } catch (const std::exception& e) {
    Zeroize(&secret);
    PostCompletion(std::move(result),
                   std::make_unique<flutter::EncodableValue>(false), e.what());
  } catch (...) {
    Zeroize(&secret);
    PostCompletion(std::move(result),
                   std::make_unique<flutter::EncodableValue>(false),
                   "Windows Hello failed");
  }
}

void HelloUnlockWorker(
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result,
    std::string vault_path, std::string entropy) {
  WorkerSlot slot;
  if (!AdmitWorker(&result, &slot)) return;
  const std::wstring credential = HelloCredentialName(vault_path);
  try {
    winrt::init_apartment(winrt::apartment_type::multi_threaded);
    // Prove user presence first; the DPAPI secret is only unwrapped afterwards.
    std::array<uint8_t, 32> challenge{};
    if (BCryptGenRandom(nullptr, challenge.data(),
                        static_cast<ULONG>(challenge.size()),
                        BCRYPT_USE_SYSTEM_PREFERRED_RNG) != 0) {
      PostCompletion(std::move(result), nullptr,
                     "Could not create a Windows Hello challenge");
      return;
    }
    auto buffer = WSCrypto::CryptographicBuffer::CreateFromByteArray(
        winrt::array_view<const uint8_t>(challenge.data(), challenge.data() + challenge.size()));
    auto opened = WSC::KeyCredentialManager::OpenAsync(credential).get();
    if (opened.Status() != WSC::KeyCredentialStatus::Success) {
      PostCompletion(std::move(result), nullptr,
                     "The Windows Hello credential is not available");
      return;
    }
    auto signed_result = opened.Credential().RequestSignAsync(buffer).get();
    if (signed_result.Status() != WSC::KeyCredentialStatus::Success ||
        !signed_result.Result() || signed_result.Result().Length() == 0) {
      PostCompletion(std::move(result), nullptr,
                     "Windows Hello verification was cancelled or failed");
      return;
    }
    std::vector<uint8_t> blob;
    if (!ReadBytes(HelloPath(vault_path), &blob)) {
      PostCompletion(std::move(result), nullptr,
                     "Windows Hello is not enrolled for this vault");
      return;
    }
    std::vector<uint8_t> secret;
    if (!DpapiUnprotect(blob, entropy, &secret) || secret.size() != 32) {
      PostCompletion(std::move(result), nullptr,
                     "The stored Windows Hello key cannot be read for this user");
      return;
    }
    PostCompletion(std::move(result),
                   std::make_unique<flutter::EncodableValue>(secret), "");
    Zeroize(&secret);
  } catch (const std::exception& e) {
    PostCompletion(std::move(result), nullptr, e.what());
  } catch (...) {
    PostCompletion(std::move(result), nullptr, "Windows Hello failed");
  }
}

void DecodeImageWorker(
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result,
    std::vector<uint8_t> bytes) {
  std::vector<uint8_t> png;
  WorkerSlot slot;
  if (!AdmitWorker(&result, &slot)) return;
  try {
    png = DecodeImageToPng(bytes);
  } catch (...) {
    png.clear();
  }
  if (png.empty()) {
    PostCompletion(std::move(result),
                   std::make_unique<flutter::EncodableValue>(), "");
  } else {
    PostCompletion(std::move(result),
                   std::make_unique<flutter::EncodableValue>(png), "");
  }
}

void ExtractVideoThumbnailWorker(
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result,
    std::vector<uint8_t> bytes) {
  WorkerSlot slot;
  if (!AdmitWorker(&result, &slot)) return;
  std::vector<uint8_t> png;
  try {
    winrt::init_apartment(winrt::apartment_type::multi_threaded);
  } catch (...) {
  }
  try {
    png = video_media::ExtractVideoThumbnailPng(bytes);
  } catch (...) {
    png.clear();
  }
  Zeroize(&bytes);
  if (png.empty()) {
    PostCompletion(std::move(result),
                   std::make_unique<flutter::EncodableValue>(), "");
  } else {
    PostCompletion(std::move(result),
                   std::make_unique<flutter::EncodableValue>(png), "");
  }
}

}  // namespace

namespace platform_bridge {

void Register(flutter::FlutterEngine* engine, HWND window) {
  g_window = window;
  video_media::EnsureMediaFoundation();
  // Screen-capture protection is on from window creation, before any recovery
  // phrase or vault content can be shown. The user can turn it off in Settings.
  SetWindowDisplayAffinity(window, WDA_EXCLUDEFROMCAPTURE);
  g_channel = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      engine->messenger(), "jidar/platform",
      &flutter::StandardMethodCodec::GetInstance());

  g_channel->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
        const flutter::EncodableMap empty;
        const auto& map = args ? *args : empty;
        const std::string method = call.method_name();

        try {
          if (method == "helloAvailable") {
            std::thread(HelloAvailableWorker, std::move(result)).detach();
          } else if (method == "helloHasKey") {
            const std::string vault_path = GetString(map, "vaultPath");
            if (!ValidVaultPath(vault_path)) {
              result->Success(flutter::EncodableValue(false));
              return;
            }
            std::wstring path = HelloPath(vault_path);
            DWORD attrs = GetFileAttributesW(path.c_str());
            result->Success(flutter::EncodableValue(
                attrs != INVALID_FILE_ATTRIBUTES &&
                (attrs & FILE_ATTRIBUTE_DIRECTORY) == 0));
          } else if (method == "helloEnroll") {
            std::string vault_path = GetString(map, "vaultPath");
            std::vector<uint8_t> secret;
            std::string entropy = GetString(map, "entropy");
            if (!ValidVaultPath(vault_path) || !GetBytes(map, "secret", &secret)) {
              result->Error("invalid_arguments", "Invalid Windows Hello enrolment request");
              return;
            }
            std::thread(HelloEnrollWorker, std::move(result),
                        std::move(vault_path), std::move(secret),
                        std::move(entropy))
                .detach();
          } else if (method == "helloUnlock") {
            std::string vault_path = GetString(map, "vaultPath");
            std::string entropy = GetString(map, "entropy");
            if (!ValidVaultPath(vault_path)) {
              result->Error("invalid_arguments", "Invalid vault path");
              return;
            }
            std::thread(HelloUnlockWorker, std::move(result),
                        std::move(vault_path), std::move(entropy))
                .detach();
          } else if (method == "helloRemove") {
            const std::string vault_path = GetString(map, "vaultPath");
            if (ValidVaultPath(vault_path)) {
              std::wstring path = HelloPath(vault_path);
              DeleteFileW(path.c_str());
              const std::wstring credential = HelloCredentialName(vault_path);
              std::thread([credential]() {
                try {
                  winrt::init_apartment(winrt::apartment_type::multi_threaded);
                  WSC::KeyCredentialManager::DeleteAsync(credential).get();
                } catch (...) {
                }
              }).detach();
            }
            result->Success();
          } else if (method == "decodeImageToPng") {
            std::vector<uint8_t> bytes;
            GetBytes(map, "bytes", &bytes);
            std::thread(DecodeImageWorker, std::move(result), std::move(bytes))
                .detach();
          } else if (method == "extractVideoThumbnail") {
            std::vector<uint8_t> bytes;
            GetBytes(map, "bytes", &bytes);
            std::thread(ExtractVideoThumbnailWorker, std::move(result),
                        std::move(bytes))
                .detach();
          } else if (method == "openExternalUrl") {
            const std::string url = GetString(map, "url");
            if (!IsHttpUrl(url)) {
              result->Error("invalid_arguments", "Only http and https links can be opened");
              return;
            }
            const bool ok = OpenWithShell(Utf8ToWide(url));
            result->Success(flutter::EncodableValue(ok));
          } else if (method == "openFile") {
            const std::string path = GetString(map, "path");
            if (!ValidVaultPath(path)) {
              result->Error("invalid_arguments", "Invalid file path");
              return;
            }
            const std::wstring wide = Utf8ToWide(path);
            const DWORD attrs = GetFileAttributesW(wide.c_str());
            if (attrs == INVALID_FILE_ATTRIBUTES ||
                (attrs & FILE_ATTRIBUTE_DIRECTORY) != 0) {
              result->Error("invalid_arguments", "File not found");
              return;
            }
            const bool ok = OpenWithShell(wide);
            result->Success(flutter::EncodableValue(ok));
          } else if (method == "setCaptureProtection") {
            bool enabled = GetBool(map, "enabled");
            BOOL ok = SetWindowDisplayAffinity(
                g_window.load(), enabled ? WDA_EXCLUDEFROMCAPTURE : WDA_NONE);
            result->Success(flutter::EncodableValue(ok != FALSE));
          } else if (method == "showToast") {
            ShowBalloon(GetString(map, "title"), GetString(map, "body"));
            result->Success();
          } else if (method == "setTrayEnabled") {
            g_tray_enabled = GetBool(map, "enabled");
            HWND window = g_window.load();
            if (g_tray_enabled) {
              g_temp_tray_icon = false;
              if (window) ::KillTimer(window, kTrayCleanupTimerId);
              AddTrayIcon(window);
            } else {
              RemoveTrayIcon();
            }
            result->Success();
          } else {
            result->NotImplemented();
          }
        } catch (...) {
          result->Error("bridge_error", "Platform bridge call failed");
        }
      });

  if (FlutterDesktopPluginRegistrarRef video_registrar =
          engine->GetRegistrarForPlugin("jidar_video")) {
    video_media::SetTextureRegistrar(
        FlutterDesktopRegistrarGetTextureRegistrar(video_registrar));
  }

  g_video_channel = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      engine->messenger(), "jidar/video",
      &flutter::StandardMethodCodec::GetInstance());
  g_video_channel->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
        const flutter::EncodableMap empty;
        const auto& map = args ? *args : empty;
        const std::string method = call.method_name();
        try {
          if (method == "videoGetTextureId") {
            result->Success(flutter::EncodableValue(video_media::EnsureTexture()));
          } else if (method == "videoDiagnostics") {
            const video_media::Diagnostics diagnostics =
                video_media::GetDiagnostics();
            flutter::EncodableMap out;
            out[flutter::EncodableValue("textureId")] =
                flutter::EncodableValue(diagnostics.texture_id);
            out[flutter::EncodableValue("hasFrame")] =
                flutter::EncodableValue(diagnostics.has_frame);
            out[flutter::EncodableValue("frameWidth")] =
                flutter::EncodableValue(diagnostics.frame_width);
            out[flutter::EncodableValue("frameHeight")] =
                flutter::EncodableValue(diagnostics.frame_height);
            out[flutter::EncodableValue("frameNonBlackRatio")] =
                flutter::EncodableValue(diagnostics.frame_non_black_ratio);
            out[flutter::EncodableValue("frameDistinctColors")] =
                flutter::EncodableValue(diagnostics.frame_distinct_colors);
            out[flutter::EncodableValue("renderWidth")] =
                flutter::EncodableValue(diagnostics.render_width);
            out[flutter::EncodableValue("renderHeight")] =
                flutter::EncodableValue(diagnostics.render_height);
            out[flutter::EncodableValue("aspectRatio")] =
                flutter::EncodableValue(diagnostics.aspect_ratio);
            out[flutter::EncodableValue("surfaceRectValid")] =
                flutter::EncodableValue(diagnostics.surface_rect_valid);
            out[flutter::EncodableValue("surfaceWidth")] =
                flutter::EncodableValue(diagnostics.surface_width);
            out[flutter::EncodableValue("surfaceHeight")] =
                flutter::EncodableValue(diagnostics.surface_height);
            out[flutter::EncodableValue("captureProtected")] =
                flutter::EncodableValue(diagnostics.capture_protected);
            out[flutter::EncodableValue("captured")] =
                flutter::EncodableValue(diagnostics.captured);
            out[flutter::EncodableValue("capturedNonBlackRatio")] =
                flutter::EncodableValue(diagnostics.captured_non_black_ratio);
            out[flutter::EncodableValue("capturedDistinctColors")] =
                flutter::EncodableValue(diagnostics.captured_distinct_colors);
            result->Success(flutter::EncodableValue(out));
          } else if (method == "videoOpen") {
            std::string error;
            if (!video_media::Open(g_window.load(), GetString(map, "url"), &error)) {
              result->Error("video_open_failed",
                            error.empty() ? "Could not open the video" : error);
              return;
            }
            if (HWND window = g_window.load()) {
              SetTimer(window, kVideoTimerId, 40, nullptr);
            }
            result->Success();
          } else if (method == "videoSetRect") {
            video_media::SetRect(static_cast<int>(GetInt(map, "left")),
                                 static_cast<int>(GetInt(map, "top")),
                                 static_cast<int>(GetInt(map, "width")),
                                 static_cast<int>(GetInt(map, "height")));
            result->Success();
          } else if (method == "videoPlay") {
            std::string error;
            if (!video_media::Play(&error)) {
              result->Error("video_error", error);
            } else {
              result->Success();
            }
          } else if (method == "videoPause") {
            std::string error;
            if (!video_media::Pause(&error)) {
              result->Error("video_error", error);
            } else {
              result->Success();
            }
          } else if (method == "videoSeek") {
            std::string error;
            if (!video_media::Seek(GetInt(map, "positionMs"), &error)) {
              result->Error("video_error", error);
            } else {
              result->Success();
            }
          } else if (method == "videoStop") {
            video_media::Stop();
            if (HWND window = g_window.load()) {
              KillTimer(window, kVideoTimerId);
            }
            result->Success();
          } else {
            result->NotImplemented();
          }
        } catch (...) {
          result->Error("bridge_error", "Video bridge call failed");
        }
      });
  video_media::SetEventSink(
      [](const std::string& state, int64_t position_ms, int64_t duration_ms,
         const std::string& error) {
        if (!g_video_channel) return;
        flutter::EncodableMap event;
        event[flutter::EncodableValue("state")] = flutter::EncodableValue(state);
        event[flutter::EncodableValue("positionMs")] =
            flutter::EncodableValue(position_ms);
        event[flutter::EncodableValue("durationMs")] =
            flutter::EncodableValue(duration_ms);
        event[flutter::EncodableValue("error")] = flutter::EncodableValue(error);
        event[flutter::EncodableValue("aspectRatio")] =
            flutter::EncodableValue(video_media::AspectRatio());
        g_video_channel->InvokeMethod(
            "videoEvent",
            std::make_unique<flutter::EncodableValue>(event));
      });

  WTSRegisterSessionNotification(window, NOTIFY_FOR_THIS_SESSION);
}

bool HandleMessage(HWND window, UINT message, WPARAM wparam, LPARAM lparam,
                   LRESULT* result) {
  switch (message) {
    case kRestoreWindowMessage: {
      RestoreWindow(window);
      *result = 0;
      return true;
    }
    case WM_TIMER: {
      if (wparam == kVideoTimerId) {
        video_media::Pump();
        *result = 0;
        return true;
      }
      if (wparam == kTrayCleanupTimerId) {
        if (g_temp_tray_icon && !g_tray_enabled) RemoveTrayIcon();
        *result = 0;
        return true;
      }
      return false;
    }
    case kCompleteMessage: {
      std::unique_ptr<Completion> completion(
          reinterpret_cast<Completion*>(lparam));
      if (!completion || !completion->result) return true;
      if (!completion->error.empty()) {
        completion->result->Error("platform_error", completion->error);
      } else if (completion->value) {
        completion->result->Success(*completion->value);
      } else {
        completion->result->Success();
      }
      *result = 0;
      return true;
    }
    case kTrayMessage: {
      const UINT event = static_cast<UINT>(lparam);
      if (event == NIN_BALLOONSHOW || event == NIN_BALLOONHIDE ||
          event == NIN_BALLOONTIMEOUT || event == NIN_BALLOONUSERCLICK) {
        // Clicking or dismissing a notification is not a request to open the
        // window; only a tray icon click or a second launch restores it.
        if (g_temp_tray_icon &&
            (event == NIN_BALLOONTIMEOUT || event == NIN_BALLOONUSERCLICK)) {
          RemoveTrayIcon();
        }
        *result = 0;
        return true;
      }
      if (event == WM_LBUTTONUP || event == WM_LBUTTONDBLCLK) {
        if (g_tray_enabled) RestoreWindow(window);
        *result = 0;
        return true;
      }
      if (event == WM_RBUTTONUP || event == WM_CONTEXTMENU) {
        if (g_tray_enabled) ShowTrayMenu(window);
        *result = 0;
        return true;
      }
      *result = 0;
      return true;
    }
    case WM_WTSSESSION_CHANGE: {
      if (wparam == WTS_SESSION_LOCK) {
        video_media::Stop();
        KillTimer(window, kVideoTimerId);
        SendEvent("sessionLocked");
      } else if (wparam == WTS_SESSION_UNLOCK) {
        SendEvent("sessionUnlocked");
      }
      return false;
    }
    case WM_POWERBROADCAST: {
      if (wparam == PBT_APMSUSPEND) {
        SendEvent("suspended");
      } else if (wparam == PBT_APMRESUMEAUTOMATIC || wparam == PBT_APMRESUMESUSPEND) {
        SendEvent("resumed");
      }
      return false;
    }
    case WM_CLOSE: {
      if (g_tray_enabled) {
        video_media::Stop();
        KillTimer(window, kVideoTimerId);
        ShowWindow(window, SW_HIDE);
        if (!g_hide_notice_shown) {
          g_hide_notice_shown = true;
          ShowBalloon(
              "Jidar is still running",
              "Closing hides Jidar in the tray. Right-click its icon to quit.");
        }
        // Hiding to the tray locks the vault rather than leaving it open.
        SendEvent("trayHidden");
        *result = 0;
        return true;
      }
      RemoveTrayIcon();
      return false;
    }
    case WM_DESTROY: {
      video_media::Stop();
      KillTimer(window, kVideoTimerId);
      RemoveTrayIcon();
      WTSUnRegisterSessionNotification(window);
      return false;
    }
    default:
      return false;
  }
}

void Shutdown() {
  video_media::Stop();
  video_media::Shutdown();
  if (HWND window = g_window.load()) {
    KillTimer(window, kVideoTimerId);
    KillTimer(window, kTrayCleanupTimerId);
    WTSUnRegisterSessionNotification(window);
  }
  RemoveTrayIcon();
  g_video_channel.reset();
  g_channel.reset();
  g_window = nullptr;
}

}  // namespace platform_bridge
