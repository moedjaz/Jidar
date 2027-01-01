import 'dart:io';
import 'dart:math';

import 'package:path_provider/path_provider.dart';

import 'android_bridge.dart';
import 'platform_bridge.dart';

/// App-private temporary files used only by the "open with default player"
/// fallback. Files are deleted on dialog close, on lock and at next startup.
class VideoTempFiles {
  static final Set<String> _tracked = {};
  static final Random _random = Random.secure();

  /// Overrides the cache root in tests; null uses path_provider.
  static Directory? debugCacheDirectory;

  static Directory? _resolvedDirectory;

  static Future<Directory?> _directory() async {
    try {
      final override = debugCacheDirectory;
      final base = override ?? _resolvedDirectory ?? await getApplicationCacheDirectory();
      final dir = Directory('${base.path}${Platform.pathSeparator}playback');
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }
      if (override == null) _resolvedDirectory = base;
      return dir;
    } catch (_) {
      return null;
    }
  }

  static String _randomPrefix() {
    final buffer = StringBuffer();
    for (var i = 0; i < 8; i++) {
      buffer.write(_random.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  static String _safeName(String name) {
    final cleaned = name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final trimmed = cleaned.length > 80 ? cleaned.substring(cleaned.length - 80) : cleaned;
    return trimmed.isEmpty ? 'video.bin' : trimmed;
  }

  /// Decrypts [fileName] into a fresh app-private temp path through [exportFile].
  /// Returns null when no private directory is available or decryption fails.
  static Future<String?> prepare({
    required Future<void> Function(String destination) exportFile,
    required String fileName,
  }) async {
    final dir = await _directory();
    if (dir == null) return null;
    final path =
        '${dir.path}${Platform.pathSeparator}${_randomPrefix()}-${_safeName(fileName)}';
    try {
      await exportFile(path);
    } catch (_) {
      try {
        final file = File(path);
        if (file.existsSync()) file.deleteSync();
      } catch (_) {}
      return null;
    }
    _tracked.add(path);
    return path;
  }

  /// Hands a prepared temp file to the platform's default video player.
  static Future<bool> openExternally(String path, String mimeType) async {
    if (Platform.isWindows) {
      return PlatformBridge.openFile(path);
    }
    if (Platform.isAndroid) {
      return AndroidBridge.openFile(path, mimeType);
    }
    return false;
  }

  /// Deletes one prepared file as soon as the dialog closes or fails to open.
  static Future<void> release(String? path) async {
    if (path == null) return;
    _tracked.remove(path);
    try {
      final file = File(path);
      if (file.existsSync()) {
        file.deleteSync();
      }
    } catch (_) {}
  }

  static void _deleteTracked() {
    final paths = _tracked.toList();
    _tracked.clear();
    for (final path in paths) {
      try {
        final file = File(path);
        if (file.existsSync()) {
          file.deleteSync();
        }
      } catch (_) {}
    }
  }

  static void _deleteIn(Directory dir) {
    try {
      for (final entity in dir.listSync()) {
        try {
          entity.deleteSync(recursive: true);
        } catch (_) {}
      }
    } catch (_) {}
  }

  /// Removes every tracked temp file. Called on lock; never waits on
  /// path_provider when nothing has been written yet.
  static Future<void> cleanupAll() async {
    _deleteTracked();
    final override = debugCacheDirectory;
    final known = override ?? _resolvedDirectory;
    if (known == null) return;
    final dir = await _directory();
    if (dir != null) _deleteIn(dir);
  }

  /// Clears files left behind by a crash or a previous run at startup.
  static Future<void> cleanupStale() async {
    _deleteTracked();
    final dir = await _directory();
    if (dir != null) _deleteIn(dir);
  }
}
