#ifndef RUNNER_VIDEO_MEDIA_H_
#define RUNNER_VIDEO_MEDIA_H_

#include <flutter_texture_registrar.h>
#include <windows.h>

#include <cstdint>
#include <functional>
#include <string>
#include <vector>

namespace video_media {

using EventSink = std::function<void(const std::string& state,
                                     int64_t position_ms,
                                     int64_t duration_ms,
                                     const std::string& error)>;

/// Measurements of the decoded frame, the registered Flutter texture and (when
/// capture protection is off) the pixels visible in the app window.
struct Diagnostics {
  int64_t texture_id = -1;
  bool has_frame = false;
  int frame_width = 0;
  int frame_height = 0;
  double frame_non_black_ratio = 0.0;
  int frame_distinct_colors = 0;
  int render_width = 0;
  int render_height = 0;
  double aspect_ratio = 0.0;
  bool surface_rect_valid = false;
  int surface_width = 0;
  int surface_height = 0;
  bool capture_protected = false;
  bool captured = false;
  double captured_non_black_ratio = 0.0;
  int captured_distinct_colors = 0;
};

/// Starts Media Foundation once for the process.
bool EnsureMediaFoundation();

/// Decodes the first video frame of an MP4/MOV/AVI/WMV byte stream to PNG.
/// Returns an empty vector when the format or codec is unavailable.
std::vector<uint8_t> ExtractVideoThumbnailPng(const std::vector<uint8_t>& input);

/// Registers the channel callback that receives playback state updates.
void SetEventSink(EventSink sink);

/// Supplies the engine texture registrar used to publish decoded frames.
void SetTextureRegistrar(FlutterDesktopTextureRegistrarRef registrar);

/// Registers (once) the pixel-buffer texture used to display video frames and
/// returns its id, or -1 when no registrar is available.
int64_t EnsureTexture();

/// Opens and starts a loopback video stream. Frames are decoded by Media
/// Foundation and published to the Flutter texture rather than drawn into a
/// native window. Returns false with `error` when the source cannot be opened.
bool Open(HWND owner, const std::string& url, std::string* error);

/// Records where Flutter placed the video surface (physical pixels relative to
/// the view client area) for diagnostics.
void SetRect(int left, int top, int width, int height);

bool Play(std::string* error);
bool Pause(std::string* error);
bool Seek(int64_t position_ms, std::string* error);

/// Stops playback, clears the published frame and emits no further events.
void Stop();

/// Drains Media Foundation events, publishes new frames and emits throttled
/// state/position updates.
void Pump();

/// Native-to-display aspect ratio of the open video, or 0 when unknown.
double AspectRatio();

/// Collects texture, frame and window-pixel measurements for testing.
Diagnostics GetDiagnostics();

/// Releases Media Foundation resources at process shutdown.
void Shutdown();

}  // namespace video_media

#endif  // RUNNER_VIDEO_MEDIA_H_
