import 'dart:io';

import 'package:material_ui/material_ui.dart';

/// Reads and writes the non-secret appearance preference outside the vault so
/// the unlock screen and onboarding use the chosen theme on launch.
abstract class AppearanceStore {
  ThemeMode load();

  void save(ThemeMode mode);
}

class FileAppearanceStore implements AppearanceStore {
  FileAppearanceStore(this.path);

  final String path;

  static const String _light = 'light';
  static const String _dark = 'dark';
  static const String _system = 'system';

  @override
  ThemeMode load() {
    try {
      final file = File(path);
      if (!file.existsSync()) return ThemeMode.system;
      switch (file.readAsStringSync().trim().toLowerCase()) {
        case _light:
          return ThemeMode.light;
        case _dark:
          return ThemeMode.dark;
        default:
          return ThemeMode.system;
      }
    } catch (_) {
      return ThemeMode.system;
    }
  }

  @override
  void save(ThemeMode mode) {
    try {
      final file = File(path);
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(
        mode == ThemeMode.light
            ? _light
            : mode == ThemeMode.dark
                ? _dark
                : _system,
        flush: true,
      );
    } catch (_) {
      // A read-only support directory must not break switching the theme.
    }
  }
}
