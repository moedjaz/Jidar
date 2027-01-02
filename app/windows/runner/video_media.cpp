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
#include <cmath>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <new>
#include <unordered_set>

namespace video_media {

namespace {

using Microsoft::WRL::ComPtr;

constexpr size_t kMaxVideoThumbnailInputBytes = 64 * 1024 * 1024;
constexpr UINT kMaxThumbnailDimension = 8192;
constexpr double kMaxTextureWidth = 1280.0;
constexpr double kMaxTextureHeight = 720.0;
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
  LONGLONG last_image_ts = -1;
  int render_width = 0;
  int render_height = 0;
  double aspect_ratio = 0.0;
  int surface_left = 0;
  int surface_top = 0;
  int surface_width = 0;
  int surface_height = 0;
  uint64_t last_emit_tick = 0;
  EventSink sink;
};

struct TextureSnapshot {
  std::vector<uint8_t> pixels;
  FlutterDesktopPixelBuffer buffer{};
};

PlayerState g_player;
std::once_flag g_mf_once;
bool g_mf_ready = false;
bool g_window_class_registered = false;

std::mutex g_texture_mutex;
FlutterDesktopTextureRegistrarRef g_texture_registrar = nullptr;
int64_t g_texture_id = -1;
std::vector<uint8_t> g_texture_pixels;
int g_texture_width = 0;
int g_texture_height = 0;
bool g_texture_has_frame = false;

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

void SampleBgra(const uint8_t* data, int width, int height, int stride,
                double* non_black_ratio, int* distinct_colors) {
  *non_black_ratio = 0.0;
  *distinct_colors = 0;
  if (!data || width <= 0 || height <= 0 || stride < width * 4) return;
  const int step_x = (std::max)(1, width / 40);
  const int step_y = (std::max)(1, height / 40);
  std::unordered_set<uint32_t> colors;
  int samples = 0;
  int non_black = 0;
  for (int y = 0; y < height; y += step_y) {
    for (int x = 0; x < width; x += step_x) {
      const uint8_t* px = data + static_cast<size_t>(y) * stride +
                          static_cast<size_t>(x) * 4;
      const uint32_t rgb = (static_cast<uint32_t>(px[2]) << 16) |
                           (static_cast<uint32_t>(px[1]) << 8) | px[0];
      ++samples;
      if (rgb != 0) ++non_black;
      colors.insert(rgb);
    }
  }
  *non_black_ratio =
      samples > 0 ? static_cast<double>(non_black) / samples : 0.0;
  *distinct_colors = static_cast<int>(colors.size());
}

void ReleaseSnapshot(void* context) {
  delete static_cast<TextureSnapshot*>(context);
}

const FlutterDesktopPixelBuffer* CopyPixelBuffer(size_t width, size_t height,
                                                 void* user_data) {
  (void)width;
  (void)height;
  (void)user_data;
  std::lock_guard<std::mutex> lock(g_texture_mutex);
  if (!g_texture_has_frame || g_texture_width <= 0 || g_texture_height <= 0) {
    return nullptr;
  }
  auto* snapshot = new (std::nothrow) TextureSnapshot();
  if (!snapshot) return nullptr;
  snapshot->pixels = g_texture_pixels;
  snapshot->buffer.buffer = snapshot->pixels.data();
  snapshot->buffer.width = static_cast<size_t>(g_texture_width);
  snapshot->buffer.height = static_cast<size_t>(g_texture_height);
  snapshot->buffer.release_callback = &ReleaseSnapshot;
  snapshot->buffer.release_context = snapshot;
  return &snapshot->buffer;
}

void ClearPublishedFrame() {
  std::lock_guard<std::mutex> lock(g_texture_mutex);
  g_texture_pixels.clear();
  g_texture_width = 0;
  g_texture_height = 0;
  g_texture_has_frame = false;
}

void MarkTextureFrameAvailable() {
  if (g_texture_registrar && g_texture_id >= 0) {
    FlutterDesktopTextureRegistrarMarkExternalTextureFrameAvailable(
        g_texture_registrar, g_texture_id);
  }
}

void PublishCurrentImage(const BITMAPINFOHEADER& bih, const BYTE* dib,
                         DWORD cb, LONGLONG ts) {
  const int width = bih.biWidth;
  const int height = bih.biHeight < 0 ? -bih.biHeight : bih.biHeight;
  const int bytes_per_pixel = bih.biBitCount / 8;
  if (width <= 0 || height <= 0 || width > 4096 || height > 4096) return;
  if (bih.biBitCount != 24 && bih.biBitCount != 32) return;
  const size_t source_stride =
      (static_cast<size_t>(width) * bytes_per_pixel + 3) & ~static_cast<size_t>(3);
  if (source_stride * static_cast<size_t>(height) > cb) return;
  std::vector<uint8_t> pixels(static_cast<size_t>(width) * height * 4);
  const bool bottom_up = bih.biHeight > 0;
  for (int y = 0; y < height; ++y) {
    const int source_y = bottom_up ? height - 1 - y : y;
    const uint8_t* source = dib + source_stride * static_cast<size_t>(source_y);
    uint8_t* destination = pixels.data() + static_cast<size_t>(y) * width * 4;
    for (int x = 0; x < width; ++x) {
      destination[x * 4 + 0] = source[x * bytes_per_pixel + 0];
      destination[x * 4 + 1] = source[x * bytes_per_pixel + 1];
      destination[x * 4 + 2] = source[x * bytes_per_pixel + 2];
      destination[x * 4 + 3] = 0xFF;
    }
  }
  {
    std::lock_guard<std::mutex> lock(g_texture_mutex);
    g_texture_pixels.swap(pixels);
    g_texture_width = width;
    g_texture_height = height;
    g_texture_has_frame = true;
  }
  g_player.last_image_ts = ts;
  MarkTextureFrameAvailable();
}

void CaptureCurrentFrame() {
  if (!g_player.display) return;
  BITMAPINFOHEADER bih{};
  bih.biSize = sizeof(bih);
  BYTE* dib = nullptr;
  DWORD cb = 0;
  LONGLONG ts = 0;
  const HRESULT hr = g_player.display->GetCurrentImage(&bih, &dib, &cb, &ts);
  if (FAILED(hr) || !dib) {
    if (dib) CoTaskMemFree(dib);
    return;
  }
  if (ts == g_player.last_image_ts) {
    CoTaskMemFree(dib);
    return;
  }
  PublishCurrentImage(bih, dib, cb, ts);
  CoTaskMemFree(dib);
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

void ResetFrameState() {
  ClearPublishedFrame();
  g_player.last_image_ts = -1;
  g_player.render_width = 0;
  g_player.render_height = 0;
  g_player.aspect_ratio = 0.0;
}

void StopInternal(bool destroy_host) {
  ReleaseSession();
  ResetFrameState();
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
  return CreateWindowExW(0, L"JidarVideoHost", L"",
                         WS_CHILD | WS_CLIPCHILDREN | WS_CLIPSIBLINGS,
                         0, 0, 1, 1, owner, nullptr, GetModuleHandleW(nullptr),
                         nullptr);
}

/// Resizes the hidden renderer window and places the EVR video inside it at a
/// bounded resolution. The decoded frame is published as a Flutter texture, so
/// the renderer window itself is never shown: on Windows the Flutter view's
/// GPU surface composites above child windows, which hid the old child HWND
/// video surface (audio played while the picture stayed black).
void ConfigureRenderSize(int native_width, int native_height) {
  if (native_width <= 0 || native_height <= 0) return;
  const double scale = (std::min)(
      1.0, (std::min)(kMaxTextureWidth / native_width,
                      kMaxTextureHeight / native_height));
  const int width = (std::max)(2, static_cast<int>(lround(native_width * scale)));
  const int height = (std::max)(2, static_cast<int>(lround(native_height * scale)));
  g_player.render_width = width;
  g_player.render_height = height;
  g_player.aspect_ratio =
      static_cast<double>(native_width) / static_cast<double>(native_height);
  if (g_player.host) {
    SetWindowPos(g_player.host, nullptr, 0, 0, width, height,
                 SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_HIDEWINDOW);
  }
  if (g_player.display) {
    RECT destination{0, 0, width, height};
    g_player.display->SetAspectRatioMode(MFVideoARMode_PreservePicture);
    g_player.display->SetVideoPosition(nullptr, &destination);
    g_player.display->RepaintVideo();
  }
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

void SetTextureRegistrar(FlutterDesktopTextureRegistrarRef registrar) {
  g_texture_registrar = registrar;
}

int64_t EnsureTexture() {
  if (g_texture_id >= 0) return g_texture_id;
  if (!g_texture_registrar) return -1;
  FlutterDesktopTextureInfo info{};
  info.type = kFlutterDesktopPixelBufferTexture;
  info.pixel_buffer_config.callback = &CopyPixelBuffer;
  info.pixel_buffer_config.user_data = nullptr;
  g_texture_id = FlutterDesktopTextureRegistrarRegisterExternalTexture(
      g_texture_registrar, &info);
  return g_texture_id;
}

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
  ResetFrameState();
  g_player.surface_left = 0;
  g_player.surface_top = 0;
  g_player.surface_width = 0;
  g_player.surface_height = 0;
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
  ShowWindow(g_player.host, SW_HIDE);
  EnsureTexture();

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
  g_player.state = "opening";
  Emit(true);
  return true;
}

void SetRect(int left, int top, int width, int height) {
  g_player.surface_left = left;
  g_player.surface_top = top;
  g_player.surface_width = width > 0 ? width : 0;
  g_player.surface_height = height > 0 ? height : 0;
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
  g_player.last_image_ts = -1;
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
            SIZE native_size{0, 0};
            SIZE aspect_size{0, 0};
            if (SUCCEEDED(g_player.display->GetNativeVideoSize(
                    &native_size, &aspect_size)) &&
                native_size.cx > 0 && native_size.cy > 0) {
              ConfigureRenderSize(native_size.cx, native_size.cy);
            } else {
              ConfigureRenderSize(640, 360);
            }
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
  if (g_player.state == "playing" || g_player.state == "paused" ||
      g_player.state == "ended") {
    CaptureCurrentFrame();
  }
  Emit(false);
}

double AspectRatio() { return g_player.aspect_ratio; }

Diagnostics GetDiagnostics() {
  Diagnostics diagnostics;
  diagnostics.texture_id = g_texture_id;
  diagnostics.render_width = g_player.render_width;
  diagnostics.render_height = g_player.render_height;
  diagnostics.aspect_ratio = g_player.aspect_ratio;
  diagnostics.surface_rect_valid =
      g_player.surface_width > 0 && g_player.surface_height > 0;
  diagnostics.surface_width = g_player.surface_width;
  diagnostics.surface_height = g_player.surface_height;
  {
    std::lock_guard<std::mutex> lock(g_texture_mutex);
    diagnostics.has_frame = g_texture_has_frame;
    diagnostics.frame_width = g_texture_width;
    diagnostics.frame_height = g_texture_height;
    if (g_texture_has_frame && g_texture_width > 0 && g_texture_height > 0) {
      SampleBgra(g_texture_pixels.data(), g_texture_width, g_texture_height,
                 g_texture_width * 4, &diagnostics.frame_non_black_ratio,
                 &diagnostics.frame_distinct_colors);
    }
  }
  if (!g_player.owner) return diagnostics;
  DWORD affinity = 0;
  if (GetWindowDisplayAffinity(g_player.owner, &affinity)) {
    diagnostics.capture_protected = affinity != 0;
  }
  if (diagnostics.capture_protected || !diagnostics.surface_rect_valid) {
    return diagnostics;
  }
  if (!IsWindowVisible(g_player.owner)) return diagnostics;
  RECT window_rect{};
  if (!GetWindowRect(g_player.owner, &window_rect)) return diagnostics;
  const int window_width = window_rect.right - window_rect.left;
  const int window_height = window_rect.bottom - window_rect.top;
  if (window_width <= 0 || window_height <= 0 || window_width > 8192 ||
      window_height > 8192) {
    return diagnostics;
  }
  POINT client_origin{0, 0};
  if (!ClientToScreen(g_player.owner, &client_origin)) return diagnostics;
  const int surface_x =
      client_origin.x + g_player.surface_left - window_rect.left;
  const int surface_y =
      client_origin.y + g_player.surface_top - window_rect.top;
  const int surface_width = g_player.surface_width;
  const int surface_height = g_player.surface_height;

  BITMAPINFO info{};
  info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  info.bmiHeader.biWidth = window_width;
  info.bmiHeader.biHeight = -window_height;
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 32;
  info.bmiHeader.biCompression = BI_RGB;
  void* bits = nullptr;
  HDC screen_dc = GetDC(nullptr);
  HDC memory_dc = CreateCompatibleDC(screen_dc);
  HBITMAP bitmap =
      CreateDIBSection(memory_dc, &info, DIB_RGB_COLORS, &bits, nullptr, 0);
  if (memory_dc && bitmap && bits) {
    HGDIOBJ previous = SelectObject(memory_dc, bitmap);
    const BOOL printed = PrintWindow(g_player.owner, memory_dc, 2);
    if (printed) {
      const int left = (std::max)(0, surface_x);
      const int top = (std::max)(0, surface_y);
      const int right = (std::min)(window_width, surface_x + surface_width);
      const int bottom = (std::min)(window_height, surface_y + surface_height);
      if (right > left && bottom > top) {
        const uint8_t* pixels = static_cast<const uint8_t*>(bits) +
                                static_cast<size_t>(top) * window_width * 4 +
                                static_cast<size_t>(left) * 4;
        diagnostics.captured = true;
        SampleBgra(pixels, right - left, bottom - top, window_width * 4,
                   &diagnostics.captured_non_black_ratio,
                   &diagnostics.captured_distinct_colors);
      }
    }
    SelectObject(memory_dc, previous);
  }
  if (bitmap) DeleteObject(bitmap);
  if (memory_dc) DeleteDC(memory_dc);
  if (screen_dc) ReleaseDC(nullptr, screen_dc);
  return diagnostics;
}

void Shutdown() {
  StopInternal(true);
  if (g_texture_registrar && g_texture_id >= 0) {
    FlutterDesktopTextureRegistrarUnregisterExternalTexture(
        g_texture_registrar, g_texture_id, nullptr, nullptr);
    g_texture_id = -1;
  }
  g_texture_registrar = nullptr;
  g_player.sink = nullptr;
  if (g_mf_ready) {
    MFShutdown();
    g_mf_ready = false;
  }
}

}  // namespace video_media
