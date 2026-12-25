#include "platform_bridge.h"

#include <dpapi.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <shellapi.h>
#include <shlwapi.h>
#include <wincodec.h>
#include <wtsapi32.h>

#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Security.Credentials.h>
#include <winrt/Windows.Security.Cryptography.h>
#include <winrt/Windows.Storage.Streams.h>

#include <array>
#include <fstream>
#include <memory>
#include <string>
#include <thread>
#include <vector>

#include "resource.h"

#ifndef WDA_EXCLUDEFROMCAPTURE
#define WDA_EXCLUDEFROMCAPTURE 0x00000011
#endif

namespace {

namespace WSC = winrt::Windows::Security::Credentials;
namespace WSCrypto = winrt::Windows::Security::Cryptography;

constexpr UINT kTrayMessage = WM_APP + 42;
constexpr UINT kCompleteMessage = WM_APP + 41;
constexpr wchar_t kCredentialName[] = L"Jidar Vault";
constexpr wchar_t kHelloFile[] = L"winhello.dat";

std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> g_channel;
HWND g_window = nullptr;
bool g_tray_added = false;
bool g_tray_enabled = false;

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

/// Decodes an image (for example HEIC/HEIF when the Windows HEIF extensions are
/// installed) to PNG bytes with the Windows Imaging Component. Returns an empty
/// vector when the codec is not available on this machine.
std::vector<uint8_t> DecodeImageToPng(const std::vector<uint8_t>& input) {
  std::vector<uint8_t> out;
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

bool DpapiProtect(const std::string& data, const std::string& entropy,
                  std::vector<uint8_t>* out) {
  DATA_BLOB input{static_cast<DWORD>(data.size()),
                  reinterpret_cast<BYTE*>(const_cast<char*>(data.data()))};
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
                    std::string* out) {
  DATA_BLOB input{static_cast<DWORD>(data.size()),
                  reinterpret_cast<BYTE*>(const_cast<uint8_t*>(data.data()))};
  DATA_BLOB extra{static_cast<DWORD>(entropy.size()),
                  reinterpret_cast<BYTE*>(const_cast<char*>(entropy.data()))};
  DATA_BLOB output{};
  if (!CryptUnprotectData(&input, nullptr, &extra, nullptr, nullptr,
                          CRYPTPROTECT_UI_FORBIDDEN, &output)) {
    return false;
  }
  out->assign(reinterpret_cast<char*>(output.pbData), output.cbData);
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
  if (!g_window) return;
  auto* completion = new Completion{std::move(result), std::move(value), error};
  PostMessage(g_window, kCompleteMessage, 0, reinterpret_cast<LPARAM>(completion));
}

void SendEvent(const char* event) {
  if (!g_channel) return;
  g_channel->InvokeMethod(
      "nativeEvent",
      std::make_unique<flutter::EncodableValue>(std::string(event)));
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
  if (!g_tray_added) return;
  NOTIFYICONDATAW nid{};
  nid.cbSize = sizeof(nid);
  nid.hWnd = g_window;
  nid.uID = 1;
  Shell_NotifyIconW(NIM_DELETE, &nid);
  g_tray_added = false;
}

void ShowBalloon(const std::string& title, const std::string& body) {
  if (!g_window) return;
  bool was_added = g_tray_added;
  AddTrayIcon(g_window);
  NOTIFYICONDATAW nid{};
  nid.cbSize = sizeof(nid);
  nid.hWnd = g_window;
  nid.uID = 1;
  nid.uFlags = NIF_INFO;
  nid.dwInfoFlags = NIIF_INFO;
  std::wstring wide_title = Utf8ToWide(title);
  std::wstring wide_body = Utf8ToWide(body);
  wcsncpy_s(nid.szInfoTitle, wide_title.c_str(), _TRUNCATE);
  wcsncpy_s(nid.szInfo, wide_body.c_str(), _TRUNCATE);
  Shell_NotifyIconW(NIM_MODIFY, &nid);
  if (!was_added && !g_tray_enabled) {
    RemoveTrayIcon();
  }
}

// Runs only on a worker thread that has initialised a multi-threaded WinRT
// apartment: C++/WinRT asserts when an async operation is blocked on an STA.
bool HelloAvailableBlocking() {
  return WSC::KeyCredentialManager::IsSupportedAsync().get();
}

void HelloAvailableWorker(
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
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
    std::string vault_path, std::string secret_hex, std::string entropy) {
  try {
    winrt::init_apartment(winrt::apartment_type::multi_threaded);
    auto created = WSC::KeyCredentialManager::RequestCreateAsync(
                       kCredentialName, WSC::KeyCredentialCreationOption::ReplaceExisting)
                       .get();
    if (created.Status() != WSC::KeyCredentialStatus::Success) {
      PostCompletion(std::move(result),
                     std::make_unique<flutter::EncodableValue>(false),
                     "Windows Hello is not set up on this account");
      return;
    }
    std::vector<uint8_t> blob;
    if (!DpapiProtect(secret_hex, entropy, &blob) ||
        !WriteBytes(HelloPath(vault_path), blob)) {
      PostCompletion(std::move(result),
                     std::make_unique<flutter::EncodableValue>(false),
                     "Could not store the Windows Hello key");
      return;
    }
    PostCompletion(std::move(result),
                   std::make_unique<flutter::EncodableValue>(true), "");
  } catch (const std::exception& e) {
    PostCompletion(std::move(result),
                   std::make_unique<flutter::EncodableValue>(false), e.what());
  } catch (...) {
    PostCompletion(std::move(result),
                   std::make_unique<flutter::EncodableValue>(false),
                   "Windows Hello failed");
  }
}

void HelloUnlockWorker(
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result,
    std::string vault_path, std::string entropy) {
  try {
    winrt::init_apartment(winrt::apartment_type::multi_threaded);
    std::vector<uint8_t> blob;
    if (!ReadBytes(HelloPath(vault_path), &blob)) {
      PostCompletion(std::move(result), nullptr,
                     "Windows Hello is not enrolled for this vault");
      return;
    }
    std::string secret;
    if (!DpapiUnprotect(blob, entropy, &secret)) {
      PostCompletion(std::move(result), nullptr,
                     "The stored Windows Hello key cannot be read for this user");
      return;
    }
    std::array<uint8_t, 32> challenge{};
    for (size_t i = 0; i < challenge.size(); i++) {
      challenge[i] = static_cast<uint8_t>(rand() & 0xFF);
    }
    auto buffer = WSCrypto::CryptographicBuffer::CreateFromByteArray(
        winrt::array_view<const uint8_t>(challenge.data(), challenge.data() + challenge.size()));
    auto opened = WSC::KeyCredentialManager::OpenAsync(kCredentialName).get();
    if (opened.Status() != WSC::KeyCredentialStatus::Success) {
      PostCompletion(std::move(result), nullptr,
                     "The Windows Hello credential is not available");
      return;
    }
    auto signed_result = opened.Credential().RequestSignAsync(buffer).get();
    if (signed_result.Status() != WSC::KeyCredentialStatus::Success) {
      PostCompletion(std::move(result), nullptr,
                     "Windows Hello verification was cancelled or failed");
      return;
    }
    PostCompletion(std::move(result),
                   std::make_unique<flutter::EncodableValue>(secret), "");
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

}  // namespace

namespace platform_bridge {

void Register(flutter::FlutterEngine* engine, HWND window) {
  g_window = window;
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
            std::wstring path = HelloPath(GetString(map, "vaultPath"));
            DWORD attrs = GetFileAttributesW(path.c_str());
            result->Success(flutter::EncodableValue(
                attrs != INVALID_FILE_ATTRIBUTES &&
                (attrs & FILE_ATTRIBUTE_DIRECTORY) == 0));
          } else if (method == "helloEnroll") {
            std::string vault_path = GetString(map, "vaultPath");
            std::string secret = GetString(map, "secretHex");
            std::string entropy = GetString(map, "entropy");
            std::thread(HelloEnrollWorker, std::move(result),
                        std::move(vault_path), std::move(secret),
                        std::move(entropy))
                .detach();
          } else if (method == "helloUnlock") {
            std::string vault_path = GetString(map, "vaultPath");
            std::string entropy = GetString(map, "entropy");
            std::thread(HelloUnlockWorker, std::move(result),
                        std::move(vault_path), std::move(entropy))
                .detach();
          } else if (method == "helloRemove") {
            std::wstring path = HelloPath(GetString(map, "vaultPath"));
            DeleteFileW(path.c_str());
            result->Success();
          } else if (method == "decodeImageToPng") {
            std::vector<uint8_t> bytes;
            auto it = map.find(flutter::EncodableValue(std::string("bytes")));
            if (it != map.end()) {
              if (auto* raw = std::get_if<std::vector<uint8_t>>(&it->second)) {
                bytes = *raw;
              }
            }
            std::thread(DecodeImageWorker, std::move(result), std::move(bytes))
                .detach();
          } else if (method == "setCaptureProtection") {
            bool enabled = GetBool(map, "enabled");
            BOOL ok = SetWindowDisplayAffinity(
                g_window, enabled ? WDA_EXCLUDEFROMCAPTURE : WDA_NONE);
            result->Success(flutter::EncodableValue(ok != FALSE));
          } else if (method == "showToast") {
            ShowBalloon(GetString(map, "title"), GetString(map, "body"));
            result->Success();
          } else if (method == "setTrayEnabled") {
            g_tray_enabled = GetBool(map, "enabled");
            if (g_tray_enabled) {
              AddTrayIcon(g_window);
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

  WTSRegisterSessionNotification(window, NOTIFY_FOR_THIS_SESSION);
}

bool HandleMessage(HWND window, UINT message, WPARAM wparam, LPARAM lparam,
                   LRESULT* result) {
  switch (message) {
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
      if (lparam == WM_LBUTTONDBLCLK || lparam == WM_LBUTTONUP) {
        ShowWindow(window, SW_SHOW);
        SetForegroundWindow(window);
      }
      *result = 0;
      return true;
    }
    case WM_WTSSESSION_CHANGE: {
      if (wparam == WTS_SESSION_LOCK) {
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
        ShowWindow(window, SW_HIDE);
        *result = 0;
        return true;
      }
      return false;
    }
    case WM_DESTROY: {
      RemoveTrayIcon();
      WTSUnRegisterSessionNotification(window);
      return false;
    }
    default:
      return false;
  }
}

void Shutdown() {
  RemoveTrayIcon();
  if (g_window) {
    WTSUnRegisterSessionNotification(g_window);
  }
  g_channel.reset();
  g_window = nullptr;
}

}  // namespace platform_bridge
