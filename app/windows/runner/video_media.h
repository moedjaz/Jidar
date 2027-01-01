#ifndef RUNNER_VIDEO_MEDIA_H_
#define RUNNER_VIDEO_MEDIA_H_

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

/// Starts Media Foundation once for the process.
bool EnsureMediaFoundation();

/// Decodes the first video frame of an MP4/MOV/AVI/WMV byte stream to PNG.
/// Returns an empty vector when the format or codec is unavailable.
std::vector<uint8_t> ExtractVideoThumbnailPng(const std::vector<uint8_t>& input);

/// Registers the channel callback that receives playback state updates.
void SetEventSink(EventSink sink);

/// Opens and starts a loopback video stream in a native child window owned by
/// `owner`. Returns false with `error` when the source cannot be opened.
bool Open(HWND owner, const std::string& url, std::string* error);

/// Places the native video surface at the given physical client rectangle.
void SetRect(int left, int top, int width, int height);

bool Play(std::string* error);
bool Pause(std::string* error);
bool Seek(int64_t position_ms, std::string* error);

/// Stops playback, destroys the native surface and emits no further events.
void Stop();

/// Drains Media Foundation events and emits throttled state/position updates.
void Pump();

/// Releases Media Foundation resources at process shutdown.
void Shutdown();

}  // namespace video_media

#endif  // RUNNER_VIDEO_MEDIA_H_
