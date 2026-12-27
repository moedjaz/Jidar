import 'package:material_ui/material_ui.dart';

const Color jidarSeed = Color(0xFF3F6B5C);

ThemeData buildJidarTheme(Brightness brightness) {
  final scheme = ColorScheme.fromSeed(seedColor: jidarSeed, brightness: brightness);
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    cardTheme: CardThemeData(
      elevation: 0,
      color: scheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerHighest,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide.none,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
  );
}

const Map<String, IconData> jidarIcons = {
  'shield': Icons.shield_outlined,
  'book': Icons.menu_book_outlined,
  'briefcase': Icons.business_center_outlined,
  'home': Icons.home_outlined,
  'code': Icons.code,
  'wallet': Icons.account_balance_wallet_outlined,
  'lock': Icons.lock_outline,
  'key': Icons.key_outlined,
  'star': Icons.star_outline,
  'folder': Icons.folder_outlined,
  'note': Icons.sticky_note_2_outlined,
  'link': Icons.link_outlined,
};

const List<String> jidarIconNames = [
  'shield',
  'book',
  'briefcase',
  'home',
  'code',
  'wallet',
  'lock',
  'key',
  'star',
  'folder',
  'note',
  'link',
];

const List<String> jidarColours = [
  '#3F6B5C',
  '#5C6BC0',
  '#B07D3C',
  '#8E5AA8',
  '#C2453D',
  '#3C8FA8',
  '#6E7B3C',
  '#A8577B',
];

IconData jidarIcon(String name) => jidarIcons[name] ?? Icons.shield_outlined;

/// A foreground colour that stays readable on top of [background].
Color onJidarColour(Color background) =>
    ThemeData.estimateBrightnessForColor(background) == Brightness.dark
        ? Colors.white
        : Colors.black87;

Color jidarColour(String hex) {
  final cleaned = hex.replaceFirst('#', '');
  final value = int.tryParse(cleaned, radix: 16);
  if (value == null || cleaned.length != 6) return jidarSeed;
  return Color(0xFF000000 | value);
}
