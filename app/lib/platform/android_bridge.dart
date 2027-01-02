import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodChannel;

/// Bridge to Jidar's Android activity (`jidar/android`). Safe no-ops elsewhere.
class AndroidBridge {
  static const MethodChannel _channel = MethodChannel('jidar/android');
  static const Duration _timeout = Duration(seconds: 3);

  static bool get supported => Platform.isAndroid;

  /// Called when another app shares text into Jidar while it is running.
  static void Function(String text)? onSharedText;

  /// Native lifecycle events from the activity (`screenOff`).
  static void Function(String event)? onEvent;
  static bool _handlerInstalled = false;

  static void ensureInitialized() {
    if (_handlerInstalled || !supported) return;
    _handlerInstalled = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'sharedText') {
        final text = call.arguments;
        if (text is String) onSharedText?.call(text);
      } else if (call.method == 'nativeEvent') {
        final event = call.arguments;
        if (event is String) onEvent?.call(event);
      }
      return null;
    });
  }

  static Future<bool> biometricAvailable() async {
    if (!supported) return false;
    try {
      return await _channel.invokeMethod<bool>('biometricAvailable').timeout(_timeout) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> biometricHasKey(String vaultKey) async {
    if (!supported) return false;
    try {
      return await _channel
              .invokeMethod<bool>('biometricHasKey', {'vaultKey': vaultKey})
              .timeout(_timeout) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Shows the BiometricPrompt and encrypts [secret] with the Android
  /// Keystore key (StrongBox where available). The secret is passed as bytes so
  /// the caller can zeroize its copy.
  static Future<bool> biometricEnroll(String vaultKey, Uint8List secret) async {
    if (!supported) return false;
    try {
      return await _channel.invokeMethod<bool>('biometricEnroll', {
            'vaultKey': vaultKey,
            'secret': secret,
          }).timeout(const Duration(seconds: 120)) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Prompts for biometrics and returns the decrypted 32-byte secret bytes.
  static Future<Uint8List?> biometricUnlock(String vaultKey) async {
    if (!supported) return null;
    try {
      return await _channel
          .invokeMethod<Uint8List>('biometricUnlock', {'vaultKey': vaultKey})
          .timeout(const Duration(seconds: 120));
    } catch (_) {
      return null;
    }
  }

  static Future<void> biometricRemove(String vaultKey) async {
    if (!supported) return;
    try {
      await _channel.invokeMethod<void>('biometricRemove', {'vaultKey': vaultKey});
    } catch (_) {}
  }

  static Future<void> notify(String title, String body) async {
    if (!supported) return;
    try {
      await _channel.invokeMethod<void>('notify', {'title': title, 'body': body});
    } catch (_) {}
  }

  /// Tells the activity that a system file picker is being opened, so the
  /// immediate user-leave hint caused by the picker itself is not treated as
  /// backgrounding.
  static Future<void> pickerStarted() async {
    if (!supported) return;
    try {
      await _channel.invokeMethod<void>('pickerStarted');
    } catch (_) {}
  }

  static Future<void> requestNotificationPermission() async {
    if (!supported) return;
    try {
      await _channel.invokeMethod<void>('requestNotificationPermission');
    } catch (_) {}
  }

  /// Hands an http/https URL to the system browser.
  static Future<bool> openExternalUrl(String url) async {
    if (!supported) return false;
    try {
      return await _channel.invokeMethod<bool>('openExternalUrl', {'url': url}).timeout(_timeout) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Opens one of Jidar's decrypted playback temp files with the default app.
  static Future<bool> openFile(String path, String mimeType) async {
    if (!supported) return false;
    try {
      return await _channel.invokeMethod<bool>('openFile', {
            'path': path,
            'mimeType': mimeType,
          }).timeout(_timeout) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Returns and clears a link shared to Jidar through the Android share sheet.
  static Future<String?> takeSharedText() async {
    if (!supported) return null;
    try {
      return await _channel.invokeMethod<String>('takeSharedText').timeout(_timeout);
    } catch (_) {
      return null;
    }
  }
}
