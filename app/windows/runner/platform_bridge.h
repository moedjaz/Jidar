#ifndef RUNNER_PLATFORM_BRIDGE_H_
#define RUNNER_PLATFORM_BRIDGE_H_

#include <flutter/flutter_engine.h>
#include <windows.h>

namespace platform_bridge {

// Posted to the running window by a second launch so it restores itself
// instead of starting another process.
constexpr UINT kRestoreWindowMessage = WM_APP + 43;

// Registers the `jidar/platform` method channel and session/power listeners.
void Register(flutter::FlutterEngine* engine, HWND window);

// Handles bridge-owned window messages. Returns true when the message was
// consumed (for example close-to-tray).
bool HandleMessage(HWND window, UINT message, WPARAM wparam, LPARAM lparam,
                   LRESULT* result);

// Removes the tray icon and session notification registration.
void Shutdown();

}  // namespace platform_bridge

#endif  // RUNNER_PLATFORM_BRIDGE_H_
