#include "video_media.h"

#include <evr.h>
#include <mfapi.h>
#include <mferror.h>
#include <mfidl.h>
#include <mfobjects.h>
#include <mfreadwrite.h>
#include <shlwapi.h>
#include <wincodec.h>
#include <wrl/client.h>

#include <algorithm>
#include <cstdio>
#include <cstring>
#include <mutex>

namespace video_media {

namespace {

using Microsoft::WRL::ComPtr;

constexpr size_t kMaxVideoThumbnailInputBytes = 64 * 1024 * 1024;
constexpr UINT kMaxThumbnailDimension = 8192;
constexpr DWORD kFirstVideoStream =
    static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM);
const GUID kVideoRenderService = {0x1092a86c, 0xab1a, 0x459a,
                                 {0xa3, 0x36, 0x83, 0x1f, 0xbc, 0x4d, 0x11, 0xff}};

struct PlayerState {
  HWND owner = nullptr;
  HWND host = nullptr;
  ComPtr<IMFMediaSession> session;
  ComPtr<IMFMediaSource> source;
  ComPtr<IMFPresentationDescriptor> presentation;
  ComPtr<IMFClock> clock;
  ComPtr<IMFVideoDisplayControl> display;
  std::string state = "idle";
  std::string error;
  std::string last_sent_state;
  std::string last_sent_error;
  int64_t duration_ms = 0;
  int64_t last_sent_position = -1;
  int64_t last_seek_ms = 0;
  bool topology_started = false;
  bool pause_when_started = false;
  bool want_paused = false;
  RECT rect{0, 0, 0, 0};
  bool rect_valid = false;
  uint64_t last_emit_tick = 0;
  EventSink sink;
};

PlayerState g_player;
std::once_flag g_mf_once;
bool g_mf_ready = false;
bool g_window_class_registered = false;

std::wstring Utf8ToWide(const std::string& input) {
  if (input.empty()) return std::wstring();
  int size = MultiByteToWideChar(CP_UTF8, 0, input.c_str(), -1, nullptr, 0);
  std::wstring out(size > 0 ? size - 1 : 0, L'\0');
  if (size > 0) {
    MultiByteToWideChar(CP_UTF8, 0, input.c_str(), -1, out.data(), size);
  }
  return out;
}

std::string FormatMediaError(HRESULT hr) {
  char buffer[160];
  snprintf(buffer, sizeof(buffer),
           "Windows could not play this video (error 0x%08X). The format or codec may be unsupported.",
           static_cast<unsigned int>(hr));
  return std::string(buffer);
}

bool EncodePngFromBgra(const uint8_t* pixels, UINT width, UINT height,
                       UINT stride, std::vector<uint8_t>* out) {
  IWICImagingFactory* factory = nullptr;
  if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(&factory))) ||
      !factory) {
    return false;
  }
  bool encoded = false;
  IWICBitmap* bitmap = nullptr;
  if (SUCCEEDED(factory->CreateBitmapFromMemory(
          width, height, GUID_WICPixelFormat32bppBGRA, stride,
          stride * height, const_cast<BYTE*>(pixels), &bitmap)) &&
      bitmap) {
    IStream* output = nullptr;
    if (SUCCEEDED(CreateStreamOnHGlobal(nullptr, TRUE, &output)) && output) {
      IWICBitmapEncoder* encoder = nullptr;
      if (SUCCEEDED(factory->CreateEncoder(GUID_ContainerFormatPng, nullptr, &encoder)) &&
          encoder) {
        if (SUCCEEDED(encoder->Initialize(output, WICBitmapEncoderNoCache))) {
          IWICBitmapFrameEncode* frame = nullptr;
          if (SUCCEEDED(encoder->CreateNewFrame(&frame, nullptr)) && frame) {
            frame->Initialize(nullptr);
            frame->SetSize(width, height);
            WICPixelFormatGUID format = GUID_WICPixelFormat32bppBGRA;
            frame->SetPixelFormat(&format);
            if (SUCCEEDED(frame->WriteSource(bitmap, nullptr)) &&
                SUCCEEDED(frame->Commit()) && SUCCEEDED(encoder->Commit())) {
              STATSTG stat{};
              if (SUCCEEDED(output->Stat(&stat, STATFLAG_NONAME)) &&
                  stat.cbSize.QuadPart > 0) {
                HGLOBAL global = nullptr;
                if (SUCCEEDED(GetHGlobalFromStream(output, &global)) && global) {
                  void* data = GlobalLock(global);
                  if (data) {
                    out->assign(static_cast<uint8_t*>(data),
                                static_cast<uint8_t*>(data) +
                                    static_cast<size_t>(stat.cbSize.QuadPart));
                    GlobalUnlock(global);
                    encoded = true;
                  }
                }
              }
            }
            frame->Release();
          }
        }
        encoder->Release();
      }
      output->Release();
    }
    bitmap->Release();
  }
  factory->Release();
  return encoded;
}

std::vector<uint8_t> ExtractVideoThumbnailPngImpl(const std::vector<uint8_t>& input) {
  std::vector<uint8_t> out;
  if (input.empty() || input.size() > kMaxVideoThumbnailInputBytes) return out;
  if (!EnsureMediaFoundation()) return out;
  ComPtr<IStream> stream;
  stream.Attach(SHCreateMemStream(input.data(), static_cast<UINT>(input.size())));
  if (!stream) return out;
  ComPtr<IMFByteStream> byte_stream;
  if (FAILED(MFCreateMFByteStreamOnStream(stream.Get(), &byte_stream)) ||
      !byte_stream) {
    return out;
  }

  ComPtr<IMFAttributes> attributes;
  if (SUCCEEDED(MFCreateAttributes(&attributes, 1))) {
    attributes->SetUINT32(MF_SOURCE_READER_ENABLE_VIDEO_PROCESSING, TRUE);
  }
  ComPtr<IMFSourceReader> reader;
  HRESULT hr = MFCreateSourceReaderFromByteStream(
      byte_stream.Get(), attributes.Get(), &reader);
  if (FAILED(hr) || !reader) return out;

  ComPtr<IMFMediaType> requested;
  if (FAILED(MFCreateMediaType(&requested)) || !requested) return out;
  requested->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
  requested->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_RGB32);
  hr = reader->SetCurrentMediaType(kFirstVideoStream, nullptr, requested.Get());
  if (FAILED(hr)) return out;

  ComPtr<IMFSample> sample;
  for (int attempt = 0; attempt < 8 && !sample; ++attempt) {
    DWORD flags = 0;
    ComPtr<IMFSample> current;
    hr = reader->ReadSample(kFirstVideoStream, 0, nullptr, &flags, nullptr,
                            &current);
    if (FAILED(hr)) return out;
    if (flags & MF_SOURCE_READERF_ENDOFSTREAM) break;
    if (current) sample = current;
  }
  if (!sample) return out;

  ComPtr<IMFMediaType> actual;
  if (FAILED(reader->GetCurrentMediaType(kFirstVideoStream, &actual)) ||
      !actual) {
    return out;
  }
  UINT32 width = 0, height = 0;
  if (FAILED(MFGetAttributeSize(actual.Get(), MF_MT_FRAME_SIZE, &width, &height))) {
    return out;
  }
  if (width == 0 || height == 0 || width > kMaxThumbnailDimension ||
      height > kMaxThumbnailDimension) {
    return out;
  }
  INT32 stride = static_cast<INT32>(width * 4);
  UINT32 raw_stride = 0;
  if (SUCCEEDED(actual->GetUINT32(MF_MT_DEFAULT_STRIDE, &raw_stride))) {
    stride = static_cast<INT32>(raw_stride);
  }
  int abs_stride = stride < 0 ? -stride : stride;
  if (abs_stride < static_cast<int>(width * 4)) {
    abs_stride = static_cast<int>(width * 4);
  }

  ComPtr<IMFMediaBuffer> buffer;
  if (FAILED(sample->ConvertToContiguousBuffer(&buffer)) || !buffer) return out;
  BYTE* data = nullptr;
  DWORD max_len = 0, current_len = 0;
  if (FAILED(buffer->Lock(&data, &max_len, &current_len)) || !data) return out;
  const size_t usable = current_len > 0 ? current_len : max_len;
  if (usable < static_cast<size_t>(abs_stride) * height) {
    buffer->Unlock();
    return out;
  }
  std::vector<uint8_t> bgra(static_cast<size_t>(width) * height * 4);
  for (UINT y = 0; y < height; ++y) {
    const UINT source_y = stride < 0 ? height - 1 - y : y;
    const uint8_t* source = data + static_cast<size_t>(source_y) * abs_stride;
    uint8_t* destination = bgra.data() + static_cast<size_t>(y) * width * 4;
    memcpy(destination, source, static_cast<size_t>(width) * 4);
    for (UINT x = 0; x < width; ++x) {
      destination[x * 4 + 3] = 0xFF;
    }
  }
  buffer->Unlock();
  EncodePngFromBgra(bgra.data(), width, height, width * 4, &out);
  return out;
}

int64_t CurrentPositionMs() {
  if (!g_player.clock && g_player.session) {
    g_player.session->GetClock(&g_player.clock);
  }
  if (!g_player.clock) return 0;
  LONGLONG clock_time = 0;
  LONGLONG system_time = 0;
  if (FAILED(g_player.clock->GetCorrelatedTime(0, &clock_time, &system_time))) {
    return 0;
  }
  int64_t position = clock_time > 0 ? clock_time / 10000 : 0;
  if (g_player.duration_ms > 0) {
    position = (std::min)(position, g_player.duration_ms);
  }
  return position;
}

bool SurfaceVisible() {
  return g_player.rect_valid &&
         (g_player.state == "playing" || g_player.state == "paused" ||
          g_player.state == "ended");
}

void ApplyRect() {
  if (!g_player.host) return;
  if (!g_player.rect_valid) {
    ShowWindow(g_player.host, SW_HIDE);
    return;
  }
  const int left = g_player.rect.left;
  const int top = g_player.rect.top;
  const int width = g_player.rect.right - g_player.rect.left;
  const int height = g_player.rect.bottom - g_player.rect.top;
  if (width <= 0 || height <= 0) {
    ShowWindow(g_player.host, SW_HIDE);
    return;
  }
  const bool visible = SurfaceVisible();
  const UINT flags = SWP_NOACTIVATE | SWP_NOOWNERZORDER |
                     (visible ? SWP_SHOWWINDOW : SWP_HIDEWINDOW);
  SetWindowPos(g_player.host, HWND_TOP, left, top, width, height, flags);
  if (visible && g_player.display) {
    g_player.display->RepaintVideo();
  }
}

void Emit(bool force) {
  if (!g_player.sink) return;
  const uint64_t now = GetTickCount64();
  int64_t position = CurrentPositionMs();
  if (g_player.state == "ended" && g_player.duration_ms > 0) {
    position = g_player.duration_ms;
  }
  const bool same_state = g_player.state == g_player.last_sent_state;
  const bool same_error = g_player.error == g_player.last_sent_error;
  if (!force && same_state && same_error) {
    if (g_player.state != "playing" &&
        position == g_player.last_sent_position) {
      return;
    }
    if (g_player.state == "playing" && now - g_player.last_emit_tick < 150) {
      return;
    }
  }
  g_player.last_sent_state = g_player.state;
  g_player.last_sent_error = g_player.error;
  g_player.last_sent_position = position;
  g_player.last_emit_tick = now;
  g_player.sink(g_player.state, position, g_player.duration_ms, g_player.error);
}

void DestroyHostWindow() {
  if (g_player.host) {
    DestroyWindow(g_player.host);
    g_player.host = nullptr;
  }
}

void ReleaseSession() {
  if (g_player.session) {
    g_player.session->Stop();
    g_player.session->Shutdown();
    g_player.session.Reset();
  }
  g_player.display.Reset();
  g_player.clock.Reset();
  g_player.presentation.Reset();
  g_player.source.Reset();
  g_player.topology_started = false;
}

void StopInternal(bool destroy_host) {
  ReleaseSession();
  g_player.state = "idle";
  g_player.error.clear();
  g_player.duration_ms = 0;
  g_player.pause_when_started = false;
  g_player.want_paused = false;
  g_player.last_seek_ms = 0;
  g_player.last_sent_state.clear();
  g_player.last_sent_error.clear();
  g_player.last_sent_position = -1;
  g_player.last_emit_tick = 0;
  if (destroy_host) {
    DestroyHostWindow();
  } else if (g_player.host) {
    ShowWindow(g_player.host, SW_HIDE);
  }
}

void Fail(HRESULT hr) {
  g_player.error = FormatMediaError(hr);
  g_player.state = "error";
  ReleaseSession();
  ApplyRect();
  Emit(true);
}

void StartAt(int64_t position_ms) {
  if (!g_player.session) return;
  PROPVARIANT start;
  PropVariantInit(&start);
  if (position_ms > 0) {
    start.vt = VT_I8;
    start.hVal.QuadPart = position_ms * 10000;
  } else {
    start.vt = VT_EMPTY;
  }
  const HRESULT hr = g_player.session->Start(nullptr, &start);
  PropVariantClear(&start);
  if (FAILED(hr)) {
    Fail(hr);
  }
}

HWND CreateHostWindow(HWND owner) {
  if (!g_window_class_registered) {
    WNDCLASSEXW wc{};
    wc.cbSize = sizeof(wc);
    wc.lpfnWndProc = DefWindowProcW;
    wc.hInstance = GetModuleHandleW(nullptr);
    wc.hbrBackground = CreateSolidBrush(RGB(0, 0, 0));
    wc.lpszClassName = L"JidarVideoHost";
    if (RegisterClassExW(&wc) || GetLastError() == ERROR_CLASS_ALREADY_EXISTS) {
      g_window_class_registered = true;
    }
  }
  if (!g_window_class_registered) return nullptr;
  return CreateWindowExW(0, L"JidarVideoHost", L"", WS_CHILD | WS_CLIPCHILDREN | WS_CLIPSIBLINGS,
                         0, 0, 1, 1, owner, nullptr, GetModuleHandleW(nullptr), nullptr);
}

bool AddStreamOutput(IMFTopology* topology, IMFStreamDescriptor* descriptor,
                     int stream_index, bool video, std::string* error) {
  ComPtr<IMFTopologyNode> source_node;
  HRESULT hr = MFCreateTopologyNode(MF_TOPOLOGY_SOURCESTREAM_NODE, &source_node);
  if (FAILED(hr)) {
    if (error) *error = FormatMediaError(hr);
    return false;
  }
  source_node->SetUnknown(MF_TOPONODE_SOURCE, g_player.source.Get());
  source_node->SetUnknown(MF_TOPONODE_PRESENTATION_DESCRIPTOR,
                          g_player.presentation.Get());
  source_node->SetUnknown(MF_TOPONODE_STREAM_DESCRIPTOR, descriptor);
  topology->AddNode(source_node.Get());

  ComPtr<IMFActivate> activate;
  if (video) {
    hr = MFCreateVideoRendererActivate(g_player.host, &activate);
  } else {
    hr = MFCreateAudioRendererActivate(&activate);
  }
  if (FAILED(hr) || !activate) {
    if (error) *error = FormatMediaError(FAILED(hr) ? hr : E_FAIL);
    return false;
  }
  ComPtr<IMFTopologyNode> output_node;
  hr = MFCreateTopologyNode(MF_TOPOLOGY_OUTPUT_NODE, &output_node);
  if (FAILED(hr)) {
    if (error) *error = FormatMediaError(hr);
    return false;
  }
  output_node->SetObject(activate.Get());
  output_node->SetUINT32(MF_TOPONODE_STREAMID, 0);
  output_node->SetUINT32(MF_TOPONODE_NOSHUTDOWN_ON_REMOVE, FALSE);
  topology->AddNode(output_node.Get());
  hr = source_node->ConnectOutput(0, output_node.Get(), 0);
  if (FAILED(hr)) {
    if (error) *error = FormatMediaError(hr);
    return false;
  }
  (void)stream_index;
  return true;
}

}  // namespace

bool EnsureMediaFoundation() {
  std::call_once(g_mf_once, []() {
    g_mf_ready = SUCCEEDED(MFStartup(MF_VERSION));
  });
  return g_mf_ready;
}

std::vector<uint8_t> ExtractVideoThumbnailPng(const std::vector<uint8_t>& input) {
  try {
    return ExtractVideoThumbnailPngImpl(input);
  } catch (...) {
    return {};
  }
}

void SetEventSink(EventSink sink) { g_player.sink = std::move(sink); }

bool Open(HWND owner, const std::string& url, std::string* error) {
  if (url.rfind("http://127.0.0.1:", 0) != 0) {
    if (error) *error = "Video streams must use a loopback URL.";
    return false;
  }
  if (!EnsureMediaFoundation()) {
    if (error) *error = "Windows Media Foundation is not available.";
    return false;
  }
  ReleaseSession();
  g_player.state = "idle";
  g_player.error.clear();
  g_player.duration_ms = 0;
  g_player.last_seek_ms = 0;
  g_player.topology_started = false;
  g_player.pause_when_started = false;
  g_player.want_paused = false;
  g_player.last_sent_state.clear();
  g_player.last_sent_error.clear();
  g_player.last_sent_position = -1;

  g_player.owner = owner;
  if (!g_player.host) {
    g_player.host = CreateHostWindow(owner);
  }
  if (!g_player.host) {
    if (error) *error = "Could not create the video surface.";
    return false;
  }

  ComPtr<IMFSourceResolver> resolver;
  HRESULT hr = MFCreateSourceResolver(&resolver);
  if (FAILED(hr)) {
    if (error) *error = FormatMediaError(hr);
    return false;
  }
  const std::wstring wide_url = Utf8ToWide(url);
  MF_OBJECT_TYPE object_type = MF_OBJECT_INVALID;
  ComPtr<IUnknown> source_unknown;
  hr = resolver->CreateObjectFromURL(
      wide_url.c_str(), MF_RESOLUTION_MEDIASOURCE, nullptr, &object_type,
      &source_unknown);
  if (FAILED(hr) || !source_unknown) {
    if (error) *error = FormatMediaError(FAILED(hr) ? hr : E_FAIL);
    return false;
  }
  hr = source_unknown.As(&g_player.source);
  if (FAILED(hr) || !g_player.source) {
    if (error) *error = FormatMediaError(FAILED(hr) ? hr : E_FAIL);
    return false;
  }
  hr = g_player.source->CreatePresentationDescriptor(&g_player.presentation);
  if (FAILED(hr) || !g_player.presentation) {
    if (error) *error = FormatMediaError(FAILED(hr) ? hr : E_FAIL);
    ReleaseSession();
    return false;
  }
  UINT64 duration = 0;
  if (SUCCEEDED(g_player.presentation->GetUINT64(MF_PD_DURATION, &duration))) {
    g_player.duration_ms = static_cast<int64_t>(duration / 10000);
  }

  DWORD stream_count = 0;
  hr = g_player.presentation->GetStreamDescriptorCount(&stream_count);
  if (FAILED(hr)) {
    if (error) *error = FormatMediaError(hr);
    ReleaseSession();
    return false;
  }
  int video_index = -1;
  int audio_index = -1;
  for (DWORD i = 0; i < stream_count; ++i) {
    BOOL selected = FALSE;
    ComPtr<IMFStreamDescriptor> descriptor;
    if (FAILED(g_player.presentation->GetStreamDescriptorByIndex(i, &selected, &descriptor)) ||
        !descriptor) {
      continue;
    }
    ComPtr<IMFMediaTypeHandler> handler;
    if (FAILED(descriptor->GetMediaTypeHandler(&handler)) || !handler) continue;
    GUID major = GUID_NULL;
    if (FAILED(handler->GetMajorType(&major))) continue;
    if (IsEqualGUID(major, MFMediaType_Video) && video_index < 0) {
      video_index = static_cast<int>(i);
    } else if (IsEqualGUID(major, MFMediaType_Audio) && audio_index < 0) {
      audio_index = static_cast<int>(i);
    }
  }
  if (video_index < 0) {
    if (error) {
      *error =
          "This file has no video stream that Windows Media Foundation can play.";
    }
    ReleaseSession();
    return false;
  }
  for (DWORD i = 0; i < stream_count; ++i) {
    if (static_cast<int>(i) == video_index || static_cast<int>(i) == audio_index) {
      g_player.presentation->SelectStream(i);
    } else {
      g_player.presentation->DeselectStream(i);
    }
  }

  ComPtr<IMFTopology> topology;
  hr = MFCreateTopology(&topology);
  if (FAILED(hr) || !topology) {
    if (error) *error = FormatMediaError(FAILED(hr) ? hr : E_FAIL);
    ReleaseSession();
    return false;
  }
  for (int index : {video_index, audio_index}) {
    if (index < 0) continue;
    BOOL selected = FALSE;
    ComPtr<IMFStreamDescriptor> descriptor;
    hr = g_player.presentation->GetStreamDescriptorByIndex(
        static_cast<DWORD>(index), &selected, &descriptor);
    if (FAILED(hr) || !descriptor) {
      if (error) *error = FormatMediaError(FAILED(hr) ? hr : E_FAIL);
      ReleaseSession();
      return false;
    }
    if (!AddStreamOutput(topology.Get(), descriptor.Get(), index,
                         index == video_index, error)) {
      ReleaseSession();
      return false;
    }
  }

  hr = MFCreateMediaSession(nullptr, &g_player.session);
  if (FAILED(hr) || !g_player.session) {
    if (error) *error = FormatMediaError(FAILED(hr) ? hr : E_FAIL);
    ReleaseSession();
    return false;
  }
  hr = g_player.session->SetTopology(0, topology.Get());
  if (FAILED(hr)) {
    if (error) *error = FormatMediaError(hr);
    ReleaseSession();
    return false;
  }
  // Keep the native surface hidden while opening; it is shown once playback
  // starts and the Flutter side has reported the video rectangle.
  ShowWindow(g_player.host, SW_HIDE);
  g_player.state = "opening";
  Emit(true);
  return true;
}

void SetRect(int left, int top, int width, int height) {
  if (width <= 0 || height <= 0) {
    g_player.rect_valid = false;
  } else {
    g_player.rect.left = (std::max)(0, left);
    g_player.rect.top = (std::max)(0, top);
    g_player.rect.right = g_player.rect.left + width;
    g_player.rect.bottom = g_player.rect.top + height;
    g_player.rect_valid = true;
  }
  ApplyRect();
}

bool Play(std::string* error) {
  if (!g_player.session) {
    if (error) *error = "No video is open.";
    return false;
  }
  if (g_player.state == "error") {
    if (error) *error = g_player.error;
    return false;
  }
  if (g_player.state == "ended") {
    const int64_t start = g_player.last_seek_ms;
    g_player.want_paused = false;
    g_player.pause_when_started = false;
    g_player.last_seek_ms = 0;
    StartAt(start);
    return true;
  }
  if (g_player.state == "paused") {
    g_player.want_paused = false;
    g_player.pause_when_started = false;
    StartAt(0);
    if (g_player.state == "error" && error) *error = g_player.error;
    return g_player.state != "error";
  }
  g_player.want_paused = false;
  g_player.pause_when_started = false;
  return true;
}

bool Pause(std::string* error) {
  if (!g_player.session) {
    if (error) *error = "No video is open.";
    return false;
  }
  if (g_player.state == "error") {
    if (error) *error = g_player.error;
    return false;
  }
  g_player.want_paused = true;
  if (g_player.state == "opening") {
    g_player.pause_when_started = true;
    return true;
  }
  if (g_player.state == "playing") {
    const HRESULT hr = g_player.session->Pause();
    if (FAILED(hr)) {
      if (error) *error = FormatMediaError(hr);
      Fail(hr);
      return false;
    }
  }
  return true;
}

bool Seek(int64_t position_ms, std::string* error) {
  if (!g_player.session) {
    if (error) *error = "No video is open.";
    return false;
  }
  if (g_player.state == "error") {
    if (error) *error = g_player.error;
    return false;
  }
  if (position_ms < 0) position_ms = 0;
  if (g_player.duration_ms > 0 && position_ms > g_player.duration_ms) {
    position_ms = g_player.duration_ms;
  }
  g_player.last_seek_ms = position_ms;
  const bool keep_paused =
      g_player.want_paused || g_player.state == "paused" || g_player.state == "ended";
  g_player.want_paused = keep_paused;
  g_player.pause_when_started = keep_paused;
  if (g_player.state == "ended") {
    g_player.state = "opening";
  }
  StartAt(position_ms);
  return true;
}

void Stop() { StopInternal(true); }

void Pump() {
  if (!g_player.session) return;
  for (int i = 0; i < 32; ++i) {
    ComPtr<IMFMediaEvent> event;
    const HRESULT hr = g_player.session->GetEvent(MF_EVENT_FLAG_NO_WAIT, &event);
    if (FAILED(hr) || !event) break;
    MediaEventType type = MEUnknown;
    event->GetType(&type);
    HRESULT status = S_OK;
    event->GetStatus(&status);
    if (FAILED(status)) {
      Fail(status);
      return;
    }
    switch (type) {
      case MESessionTopologySet:
        break;
      case MESessionTopologyStatus: {
        UINT32 topology_status = 0;
        if (SUCCEEDED(event->GetUINT32(MF_EVENT_TOPOLOGY_STATUS, &topology_status)) &&
            topology_status == MF_TOPOSTATUS_READY && !g_player.topology_started) {
          g_player.topology_started = true;
          MFGetService(g_player.session.Get(), kVideoRenderService,
                       IID_PPV_ARGS(&g_player.display));
          if (g_player.display) {
            g_player.display->SetAspectRatioMode(MFVideoARMode_PreservePicture);
          }
          StartAt(0);
        }
        break;
      }
      case MESessionStarted:
        g_player.state = "playing";
        if (g_player.pause_when_started) {
          g_player.pause_when_started = false;
          g_player.want_paused = true;
          g_player.session->Pause();
        }
        g_player.last_seek_ms = 0;
        ApplyRect();
        break;
      case MESessionPaused:
        g_player.state = "paused";
        break;
      case MESessionEnded:
        g_player.state = "ended";
        g_player.want_paused = true;
        break;
      case MESessionStopped:
        if (g_player.state != "idle" && g_player.state != "error") {
          g_player.state = "paused";
        }
        break;
      case MEError:
        Fail(status == S_OK ? E_FAIL : status);
        return;
      default:
        break;
    }
  }
  Emit(false);
}

void Shutdown() {
  StopInternal(true);
  g_player.sink = nullptr;
  if (g_mf_ready) {
    MFShutdown();
    g_mf_ready = false;
  }
}

}  // namespace video_media
