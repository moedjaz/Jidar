import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodChannel;

/// Bridge to the native Windows runner (`jidar/platform`). Every call is a safe
/// no-op on other platforms and in tests where no plugin is registered.
class PlatformBridge {
  static const MethodChannel _channel = MethodChannel('jidar/platform');
  static void Function(String event)? onEvent;
  static bool _handlerInstalled = false;

  static bool get supported => Platform.isWindows;

  static void ensureInitialized() {
    if (_handlerInstalled || !supported) return;
    _handlerInstalled = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'nativeEvent') {
        final event = call.arguments;
        if (event is String) onEvent?.call(event);
      }
      return null;
    });
  }

  static Future<bool> helloAvailable() async {
    if (!supported) return false;
    try {
      return await _channel.invokeMethod<bool>('helloAvailable').timeout(const Duration(seconds: 3)) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> helloHasKey(String vaultPath) async {
    if (!supported) return false;
    try {
      return await _channel.invokeMethod<bool>('helloHasKey', {'vaultPath': vaultPath}).timeout(const Duration(seconds: 3)) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Creates the Windows Hello credential and stores the DPAPI-protected secret.
  /// The secret is passed as bytes so the caller can zeroize its copy.
  static Future<bool> helloEnroll(
    String vaultPath,
    Uint8List secret,
    String entropy,
  ) async {
    if (!supported) return false;
    try {
      return await _channel.invokeMethod<bool>('helloEnroll', {
            'vaultPath': vaultPath,
            'secret': secret,
            'entropy': entropy,
          }).timeout(const Duration(seconds: 60)) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Asks Windows Hello for user presence and returns the protected secret bytes.
  static Future<Uint8List?> helloUnlock(String vaultPath, String entropy) async {
    if (!supported) return null;
    try {
      return await _channel.invokeMethod<Uint8List>('helloUnlock', {
        'vaultPath': vaultPath,
        'entropy': entropy,
      }).timeout(const Duration(seconds: 120));
    } catch (_) {
      return null;
    }
  }

  static Future<void> helloRemove(String vaultPath) async {
    if (!supported) return;
    try {
      await _channel.invokeMethod<void>('helloRemove', {'vaultPath': vaultPath});
    } catch (_) {}
  }

  /// Decodes an image (HEIC/HEIF when the Windows HEIF extensions are installed)
  /// to PNG bytes using the Windows Imaging Component. Null when unsupported.
  static Future<Uint8List?> decodeImageToPng(Uint8List bytes) async {
    if (!supported) return null;
    try {
      return await _channel
          .invokeMethod<Uint8List>('decodeImageToPng', {'bytes': bytes})
          .timeout(const Duration(seconds: 20));
    } catch (_) {
      return null;
    }
  }

  /// Extracts the first frame of a video file as PNG using Media Foundation.
  /// Returns null when the format or codec is unavailable on this PC.
  static Future<Uint8List?> extractVideoThumbnail(Uint8List bytes) async {
    if (!supported) return null;
    try {
      final png = await _channel
          .invokeMethod<Uint8List>('extractVideoThumbnail', {'bytes': bytes})
          .timeout(const Duration(seconds: 20));
      return png == null || png.isEmpty ? null : png;
    } catch (_) {
      return null;
    }
  }

  /// Hands an http/https URL to the system browser through the shell.
  static Future<bool> openExternalUrl(String url) async {
    if (!supported) return false;
    try {
      return await _channel
              .invokeMethod<bool>('openExternalUrl', {'url': url})
              .timeout(const Duration(seconds: 10)) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Opens one of Jidar's decrypted playback temp files with the default app.
  static Future<bool> openFile(String path) async {
    if (!supported) return false;
    try {
      return await _channel
              .invokeMethod<bool>('openFile', {'path': path})
              .timeout(const Duration(seconds: 10)) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Excludes the window from screen capture (Windows 10 2004+).
  static Future<bool> setCaptureProtection(bool enabled) async {
    if (!supported) return false;
    try {
      return await _channel.invokeMethod<bool>('setCaptureProtection', {'enabled': enabled}).timeout(const Duration(seconds: 3)) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> showToast(String title, String body) async {
    if (!supported) return;
    try {
      await _channel.invokeMethod<void>('showToast', {'title': title, 'body': body});
    } catch (_) {}
  }

  static Future<void> setTrayEnabled(bool enabled) async {
    if (!supported) return;
    try {
      await _channel.invokeMethod<void>('setTrayEnabled', {'enabled': enabled});
    } catch (_) {}
  }

  /// Stable DPAPI entropy string for a vault directory.
  static String entropyFor(String vaultPath) => 'jidar-windows-hello-v1:$vaultPath';
}
