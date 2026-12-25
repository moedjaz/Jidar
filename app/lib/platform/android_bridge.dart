import 'dart:io';

import 'package:flutter/services.dart' show MethodChannel;

/// Bridge to Jidar's Android activity (`jidar/android`). Safe no-ops elsewhere.
class AndroidBridge {
  static const MethodChannel _channel = MethodChannel('jidar/android');
  static const Duration _timeout = Duration(seconds: 3);

  static bool get supported => Platform.isAndroid;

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

  /// Shows the BiometricPrompt and encrypts [secretHex] with the Android
  /// Keystore key (StrongBox where available).
  static Future<bool> biometricEnroll(String vaultKey, String secretHex) async {
    if (!supported) return false;
    try {
      return await _channel.invokeMethod<bool>('biometricEnroll', {
            'vaultKey': vaultKey,
            'secretHex': secretHex,
          }).timeout(const Duration(seconds: 120)) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Prompts for biometrics and returns the decrypted 32-byte secret as hex.
  static Future<String?> biometricUnlock(String vaultKey) async {
    if (!supported) return null;
    try {
      return await _channel
          .invokeMethod<String>('biometricUnlock', {'vaultKey': vaultKey})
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

  static Future<void> requestNotificationPermission() async {
    if (!supported) return;
    try {
      await _channel.invokeMethod<void>('requestNotificationPermission');
    } catch (_) {}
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
