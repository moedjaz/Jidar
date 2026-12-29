import 'package:material_ui/material_ui.dart';

/// Jidar's identity is built from three colours only: white, gold and black.
const Color jidarWhite = Color(0xFFFFFFFF);
const Color jidarBlack = Color(0xFF000000);

/// Metallic gold used as the accent on dark surfaces.
const Color jidarGold = Color(0xFFD4AF37);

/// Lighter gold for accents and selected states on near-black surfaces.
const Color jidarGoldLight = Color(0xFFE6C766);

/// Deep gold for text, icons and fills on white. It clears 4.5:1 against both
/// white (4.58:1) and black (4.59:1), so it works as text on white and as a
/// fill carrying black text.
const Color jidarGoldDark = Color(0xFF947015);

const Color _transparent = Color(0x00000000);

/// Neutral shading built from black at low opacity over white.
Color _lightShade(double alpha) =>
    Color.alphaBlend(jidarBlack.withValues(alpha: alpha), jidarWhite);

/// Neutral shading built from white at low opacity over black.
Color _darkShade(double alpha) =>
    Color.alphaBlend(jidarWhite.withValues(alpha: alpha), jidarBlack);

/// A gold shade: gold at low opacity over [base].
Color _goldTint(double alpha, {required Color base}) =>
    Color.alphaBlend(jidarGold.withValues(alpha: alpha), base);

ColorScheme _lightScheme() {
  final primaryContainer = _goldTint(0.22, base: jidarWhite);
  final secondaryContainer = _goldTint(0.26, base: jidarWhite);
  final tertiaryContainer = _goldTint(0.16, base: jidarWhite);
  final errorContainer = _goldTint(0.30, base: jidarWhite);
  return ColorScheme(
    brightness: Brightness.light,
    primary: jidarGoldDark,
    onPrimary: jidarBlack,
    primaryContainer: primaryContainer,
    onPrimaryContainer: jidarBlack,
    primaryFixed: primaryContainer,
    primaryFixedDim: secondaryContainer,
    onPrimaryFixed: jidarBlack,
    onPrimaryFixedVariant: jidarGoldDark,
    secondary: jidarGoldDark,
    onSecondary: jidarBlack,
    secondaryContainer: secondaryContainer,
    onSecondaryContainer: jidarBlack,
    secondaryFixed: primaryContainer,
    secondaryFixedDim: secondaryContainer,
    onSecondaryFixed: jidarBlack,
    onSecondaryFixedVariant: jidarGoldDark,
    tertiary: jidarGoldDark,
    onTertiary: jidarBlack,
    tertiaryContainer: tertiaryContainer,
    onTertiaryContainer: jidarBlack,
    tertiaryFixed: tertiaryContainer,
    tertiaryFixedDim: secondaryContainer,
    onTertiaryFixed: jidarBlack,
    onTertiaryFixedVariant: jidarGoldDark,
    error: jidarGoldDark,
    onError: jidarBlack,
    errorContainer: errorContainer,
    onErrorContainer: jidarBlack,
    surface: jidarWhite,
    onSurface: jidarBlack,
    surfaceDim: _lightShade(0.06),
    surfaceBright: jidarWhite,
    surfaceContainerLowest: jidarWhite,
    surfaceContainerLow: jidarWhite,
    surfaceContainer: _lightShade(0.02),
    surfaceContainerHigh: _lightShade(0.035),
    surfaceContainerHighest: _lightShade(0.055),
    onSurfaceVariant: _lightShade(0.64),
    outline: _lightShade(0.45),
    outlineVariant: _goldTint(0.40, base: jidarWhite),
    shadow: jidarBlack,
    scrim: jidarBlack,
    inverseSurface: jidarBlack,
    onInverseSurface: jidarWhite,
    inversePrimary: jidarGold,
    surfaceTint: _transparent,
  );
}

ColorScheme _darkScheme() {
  const surface = Color(0xFF0B0B0B);
  final primaryContainer = _goldTint(0.26, base: surface);
  final secondaryContainer = _goldTint(0.22, base: surface);
  final tertiaryContainer = _goldTint(0.16, base: surface);
  final errorContainer = _goldTint(0.24, base: surface);
  return ColorScheme(
    brightness: Brightness.dark,
    primary: jidarGold,
    onPrimary: jidarBlack,
    primaryContainer: primaryContainer,
    onPrimaryContainer: jidarGoldLight,
    primaryFixed: primaryContainer,
    primaryFixedDim: secondaryContainer,
    onPrimaryFixed: jidarGoldLight,
    onPrimaryFixedVariant: jidarGoldLight,
    secondary: jidarGold,
    onSecondary: jidarBlack,
    secondaryContainer: secondaryContainer,
    onSecondaryContainer: jidarGoldLight,
    secondaryFixed: primaryContainer,
    secondaryFixedDim: secondaryContainer,
    onSecondaryFixed: jidarGoldLight,
    onSecondaryFixedVariant: jidarGoldLight,
    tertiary: jidarGold,
    onTertiary: jidarBlack,
    tertiaryContainer: tertiaryContainer,
    onTertiaryContainer: jidarGoldLight,
    tertiaryFixed: tertiaryContainer,
    tertiaryFixedDim: secondaryContainer,
    onTertiaryFixed: jidarGoldLight,
    onTertiaryFixedVariant: jidarGoldLight,
    error: jidarGold,
    onError: jidarBlack,
    errorContainer: errorContainer,
    onErrorContainer: jidarGoldLight,
    surface: surface,
    onSurface: jidarWhite,
    surfaceDim: const Color(0xFF050505),
    surfaceBright: _darkShade(0.14),
    surfaceContainerLowest: const Color(0xFF050505),
    surfaceContainerLow: _darkShade(0.055),
    surfaceContainer: _darkShade(0.08),
    surfaceContainerHigh: _darkShade(0.105),
    surfaceContainerHighest: _darkShade(0.14),
    onSurfaceVariant: _darkShade(0.72),
    outline: _darkShade(0.42),
    outlineVariant: _goldTint(0.40, base: surface),
    shadow: jidarBlack,
    scrim: jidarBlack,
    inverseSurface: jidarWhite,
    onInverseSurface: jidarBlack,
    inversePrimary: jidarGoldDark,
    surfaceTint: _transparent,
  );
}

ThemeData buildJidarTheme(Brightness brightness) {
  final isDark = brightness == Brightness.dark;
  final scheme = isDark ? _darkScheme() : _lightScheme();
  final base = ThemeData(useMaterial3: true, colorScheme: scheme);
  final textTheme = base.textTheme.apply(
    bodyColor: scheme.onSurface,
    displayColor: scheme.onSurface,
  );
  final labelStyle = textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600);
  final cardShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(16),
    side: BorderSide(color: scheme.outlineVariant),
  );
  final dialogShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(20),
    side: BorderSide(color: scheme.outlineVariant),
  );
  final menuShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(12),
    side: BorderSide(color: scheme.outlineVariant),
  );

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    canvasColor: scheme.surfaceContainerLow,
    cardColor: scheme.surfaceContainerLow,
    dividerColor: scheme.outlineVariant,
    shadowColor: jidarBlack,
    hintColor: scheme.onSurfaceVariant,
    focusColor: scheme.primary.withValues(alpha: 0.20),
    hoverColor: scheme.primary.withValues(alpha: 0.07),
    highlightColor: scheme.primary.withValues(alpha: 0.10),
    splashColor: scheme.primary.withValues(alpha: 0.12),
    disabledColor: scheme.onSurface.withValues(alpha: 0.38),
    unselectedWidgetColor: scheme.onSurfaceVariant,
    textTheme: textTheme,
    iconTheme: IconThemeData(color: scheme.onSurface),
    appBarTheme: AppBarThemeData(
      backgroundColor: scheme.surface,
      foregroundColor: scheme.onSurface,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: _transparent,
      shadowColor: jidarBlack,
      iconTheme: IconThemeData(color: scheme.onSurface),
      actionsIconTheme: IconThemeData(color: scheme.onSurface),
      titleTextStyle: textTheme.titleLarge?.copyWith(
        color: scheme.onSurface,
        fontWeight: FontWeight.w600,
      ),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: scheme.surfaceContainerLow,
      surfaceTintColor: _transparent,
      shadowColor: jidarBlack,
      shape: cardShape,
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: scheme.surfaceContainerHighest,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: scheme.primary, width: 2),
      ),
      disabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: scheme.error),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: scheme.error, width: 2),
      ),
      labelStyle: TextStyle(color: scheme.onSurfaceVariant),
      floatingLabelStyle: TextStyle(color: scheme.primary),
      hintStyle: TextStyle(color: scheme.onSurfaceVariant),
      helperStyle: TextStyle(color: scheme.onSurfaceVariant),
      errorStyle: TextStyle(color: scheme.error),
      prefixIconColor: scheme.onSurfaceVariant,
      suffixIconColor: scheme.onSurfaceVariant,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        disabledBackgroundColor: scheme.onSurface.withValues(alpha: 0.12),
        disabledForegroundColor: scheme.onSurface.withValues(alpha: 0.38),
        elevation: 0,
        textStyle: labelStyle,
        overlayColor: scheme.onPrimary.withValues(alpha: 0.12),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        foregroundColor: scheme.primary,
        disabledForegroundColor: scheme.onSurface.withValues(alpha: 0.38),
        side: BorderSide(color: scheme.primary.withValues(alpha: 0.7), width: 1.2),
        textStyle: labelStyle,
        overlayColor: scheme.primary.withValues(alpha: 0.08),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: scheme.primary,
        disabledForegroundColor: scheme.onSurface.withValues(alpha: 0.38),
        textStyle: labelStyle,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        overlayColor: scheme.primary.withValues(alpha: 0.08),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? scheme.onSurface.withValues(alpha: 0.38)
              : scheme.onSurface,
        ),
        overlayColor: WidgetStatePropertyAll(scheme.primary.withValues(alpha: 0.12)),
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? scheme.onSurface.withValues(alpha: 0.38)
              : states.contains(WidgetState.selected)
                  ? scheme.onSecondaryContainer
                  : scheme.onSurface,
        ),
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? scheme.secondaryContainer
              : _transparent,
        ),
        side: WidgetStateProperty.resolveWith(
          (states) => BorderSide(
            color: states.contains(WidgetState.selected)
                ? scheme.primary
                : scheme.outlineVariant,
          ),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        overlayColor: WidgetStatePropertyAll(scheme.primary.withValues(alpha: 0.08)),
        textStyle: WidgetStatePropertyAll(labelStyle),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled)) {
          return scheme.onSurface.withValues(alpha: 0.38);
        }
        return states.contains(WidgetState.selected) ? scheme.onPrimary : scheme.outline;
      }),
      trackColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled)) {
          return scheme.surfaceContainerHighest.withValues(alpha: 0.5);
        }
        return states.contains(WidgetState.selected)
            ? scheme.primary
            : scheme.surfaceContainerHighest;
      }),
      trackOutlineColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? scheme.primary
            : scheme.outlineVariant,
      ),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected) ? scheme.primary : _transparent,
      ),
      checkColor: WidgetStatePropertyAll(scheme.onPrimary),
      side: BorderSide(color: scheme.outline, width: 1.5),
      overlayColor: WidgetStatePropertyAll(scheme.primary.withValues(alpha: 0.12)),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: scheme.surfaceContainerHighest,
      selectedColor: scheme.secondaryContainer,
      secondarySelectedColor: scheme.secondaryContainer,
      disabledColor: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
      checkmarkColor: scheme.onSecondaryContainer,
      shadowColor: _transparent,
      surfaceTintColor: _transparent,
      elevation: 0,
      pressElevation: 0,
      side: BorderSide(color: scheme.outlineVariant),
      shape: const StadiumBorder(),
      iconTheme: IconThemeData(color: scheme.onSurfaceVariant, size: 18),
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, thickness: 1),
    listTileTheme: ListTileThemeData(
      textColor: scheme.onSurface,
      iconColor: scheme.onSurfaceVariant,
      selectedColor: scheme.primary,
      tileColor: _transparent,
      selectedTileColor: _transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: scheme.primary,
      linearTrackColor: scheme.surfaceContainerHighest,
      circularTrackColor: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
      refreshBackgroundColor: scheme.surface,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      surfaceTintColor: _transparent,
      elevation: 0,
      shadowColor: jidarBlack,
      indicatorColor: scheme.primaryContainer,
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return textTheme.labelMedium?.copyWith(
          color: selected ? scheme.primary : scheme.onSurfaceVariant,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
        );
      }),
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected)
              ? scheme.primary
              : scheme.onSurfaceVariant,
          size: 24,
        ),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      surfaceTintColor: _transparent,
      elevation: 6,
      shadowColor: jidarBlack,
      shape: dialogShape,
      iconColor: scheme.primary,
      titleTextStyle: textTheme.titleLarge?.copyWith(
        color: scheme.onSurface,
        fontWeight: FontWeight.w600,
      ),
      contentTextStyle: textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      modalBackgroundColor: scheme.surfaceContainerLow,
      surfaceTintColor: _transparent,
      elevation: 0,
      modalElevation: 0,
      shadowColor: jidarBlack,
      modalBarrierColor: jidarBlack.withValues(alpha: isDark ? 0.6 : 0.42),
      dragHandleColor: scheme.outline,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: scheme.surfaceContainerLow,
      surfaceTintColor: _transparent,
      elevation: 6,
      shadowColor: jidarBlack,
      shape: menuShape,
      textStyle: textTheme.bodyMedium?.copyWith(color: scheme.onSurface),
      labelTextStyle: WidgetStatePropertyAll(
        textTheme.bodyMedium?.copyWith(color: scheme.onSurface),
      ),
      iconColor: scheme.onSurface,
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(scheme.surfaceContainerLow),
        surfaceTintColor: const WidgetStatePropertyAll(_transparent),
        shadowColor: const WidgetStatePropertyAll(jidarBlack),
        elevation: const WidgetStatePropertyAll(6),
        side: WidgetStatePropertyAll(BorderSide(color: scheme.outlineVariant)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
    ),
    dropdownMenuTheme: DropdownMenuThemeData(
      textStyle: textTheme.bodyMedium?.copyWith(color: scheme.onSurface),
      menuStyle: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(scheme.surfaceContainerLow),
        surfaceTintColor: const WidgetStatePropertyAll(_transparent),
        side: WidgetStatePropertyAll(BorderSide(color: scheme.outlineVariant)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: jidarBlack,
      contentTextStyle: textTheme.bodyMedium?.copyWith(color: jidarWhite),
      actionTextColor: jidarGold,
      disabledActionTextColor: _darkShade(0.38),
      closeIconColor: jidarWhite,
      elevation: 4,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: jidarGold.withValues(alpha: 0.6)),
      ),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: jidarBlack,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: jidarGold.withValues(alpha: 0.6)),
      ),
      textStyle: textTheme.bodySmall?.copyWith(color: jidarWhite),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStatePropertyAll(scheme.outline),
      trackColor: const WidgetStatePropertyAll(_transparent),
      radius: const Radius.circular(8),
    ),
    dataTableTheme: DataTableThemeData(
      headingRowColor: WidgetStatePropertyAll(scheme.surfaceContainerHigh),
      dataRowColor: WidgetStatePropertyAll(scheme.surfaceContainerLow),
      headingTextStyle: textTheme.labelLarge?.copyWith(
        color: scheme.onSurface,
        fontWeight: FontWeight.w700,
      ),
      dataTextStyle: textTheme.bodyMedium?.copyWith(color: scheme.onSurface),
      dividerThickness: 1,
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: scheme.primary,
      selectionColor: scheme.primary.withValues(alpha: 0.28),
      selectionHandleColor: scheme.primary,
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

const Color _jidarFallbackColour = Color(0xFF3F6B5C);

IconData jidarIcon(String name) => jidarIcons[name] ?? Icons.shield_outlined;

/// A foreground colour that stays readable on top of [background]. Uses pure
/// white or pure black, whichever has more contrast with the user's colour.
Color onJidarColour(Color background) {
  final luminance = background.computeLuminance();
  final onWhite = (jidarWhite.computeLuminance() + 0.05) / (luminance + 0.05);
  final onBlack = (luminance + 0.05) / (jidarBlack.computeLuminance() + 0.05);
  return onWhite >= onBlack ? jidarWhite : jidarBlack;
}

Color jidarColour(String hex) {
  final cleaned = hex.replaceFirst('#', '');
  final value = int.tryParse(cleaned, radix: 16);
  if (value == null || cleaned.length != 6) return _jidarFallbackColour;
  return Color(0xFF000000 | value);
}
