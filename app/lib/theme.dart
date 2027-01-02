import 'package:material_ui/material_ui.dart';

/// Pure white and black stay available for user-supplied collection colours and
/// their contrast helper.
const Color jidarWhite = Color(0xFFFFFFFF);
const Color jidarBlack = Color(0xFF000000);

/// Warm identity palette: ivory and cream surfaces, muted browns, soft gold
/// accents and charcoal text.
const Color jidarWarmWhite = Color(0xFFFFFDF9);
const Color jidarIvory = Color(0xFFF8F3EC);
const Color jidarCream = Color(0xFFF2EBE0);
const Color jidarSand = Color(0xFFE5DAC7);
const Color jidarCharcoal = Color(0xFF241E18);
const Color jidarMutedBrown = Color(0xFF6A5C4E);
const Color jidarEspresso = Color(0xFF2B221A);

/// Soft gold used as the accent on dark surfaces.
const Color jidarGold = Color(0xFFD9B45C);

/// Lighter gold for accents and selected states on dark surfaces.
const Color jidarGoldLight = Color(0xFFE6C97F);

/// Deep antique gold for text, icons and fills on light surfaces. It clears
/// 4.5:1 against every light surface in the palette.
const Color jidarGoldDark = Color(0xFF7D5E1E);

const Color jidarTransparent = Color(0x00000000);

/// Consistent corner radii across cards, dialogs, inputs, buttons and chips.
const double jidarRadiusSm = 8;
const double jidarRadiusMd = 12;
const double jidarRadiusLg = 16;
const double jidarRadiusXl = 22;

const double jidarPagePadding = 24;
const double jidarSectionGap = 16;

/// Semantic surface, depth and chrome colours that do not map onto a single
/// Material colour role. Screens read these instead of hard-coding colours.
@immutable
class JidarTokens extends ThemeExtension<JidarTokens> {
  const JidarTokens({
    required this.workspace,
    required this.sidebar,
    required this.sidebarBorder,
    required this.card,
    required this.cardBorder,
    required this.cardHoverBorder,
    required this.cardShadow,
    required this.hoverSurface,
    required this.inputFill,
    required this.inputBorder,
    required this.focusGlow,
    required this.brandMarkBackground,
    required this.brandMarkHighlight,
    required this.brandMarkForeground,
    required this.brandRing,
    required this.brandShadow,
    required this.unlockGradientTop,
    required this.unlockGradientBottom,
    required this.unlockGlow,
    required this.unlockGlowWarm,
    required this.unlockPanel,
    required this.unlockPanelBorder,
    required this.unlockPanelShadow,
    required this.badgeBackground,
    required this.badgeForeground,
    required this.pdfPageBackground,
    required this.pdfMatchText,
    required this.pdfActiveMatchText,
    required this.pdfPageShadow,
    required this.toastBackground,
    required this.toastBorder,
    required this.toastForeground,
    required this.toastAction,
    required this.tooltipBackground,
    required this.tooltipBorder,
    required this.tooltipForeground,
    required this.keycapBackground,
    required this.keycapBorder,
    required this.navBarBackground,
    required this.navBarBorder,
  });

  final Color workspace;
  final Color sidebar;
  final Color sidebarBorder;
  final Color card;
  final Color cardBorder;
  final Color cardHoverBorder;
  final Color cardShadow;
  final Color hoverSurface;
  final Color inputFill;
  final Color inputBorder;
  final Color focusGlow;
  final Color brandMarkBackground;
  final Color brandMarkHighlight;
  final Color brandMarkForeground;
  final Color brandRing;
  final Color brandShadow;
  final Color unlockGradientTop;
  final Color unlockGradientBottom;
  final Color unlockGlow;
  final Color unlockGlowWarm;
  final Color unlockPanel;
  final Color unlockPanelBorder;
  final Color unlockPanelShadow;
  final Color badgeBackground;
  final Color badgeForeground;
  final Color pdfPageBackground;
  final Color pdfMatchText;
  final Color pdfActiveMatchText;
  final Color pdfPageShadow;
  final Color toastBackground;
  final Color toastBorder;
  final Color toastForeground;
  final Color toastAction;
  final Color tooltipBackground;
  final Color tooltipBorder;
  final Color tooltipForeground;
  final Color keycapBackground;
  final Color keycapBorder;
  final Color navBarBackground;
  final Color navBarBorder;

  static JidarTokens of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<JidarTokens>() ??
        (theme.brightness == Brightness.dark
            ? _darkTokens(theme.colorScheme)
            : _lightTokens(theme.colorScheme));
  }

  @override
  JidarTokens copyWith({
    Color? workspace,
    Color? sidebar,
    Color? sidebarBorder,
    Color? card,
    Color? cardBorder,
    Color? cardHoverBorder,
    Color? cardShadow,
    Color? hoverSurface,
    Color? inputFill,
    Color? inputBorder,
    Color? focusGlow,
    Color? brandMarkBackground,
    Color? brandMarkHighlight,
    Color? brandMarkForeground,
    Color? brandRing,
    Color? brandShadow,
    Color? unlockGradientTop,
    Color? unlockGradientBottom,
    Color? unlockGlow,
    Color? unlockGlowWarm,
    Color? unlockPanel,
    Color? unlockPanelBorder,
    Color? unlockPanelShadow,
    Color? badgeBackground,
    Color? badgeForeground,
    Color? pdfPageBackground,
    Color? pdfMatchText,
    Color? pdfActiveMatchText,
    Color? pdfPageShadow,
    Color? toastBackground,
    Color? toastBorder,
    Color? toastForeground,
    Color? toastAction,
    Color? tooltipBackground,
    Color? tooltipBorder,
    Color? tooltipForeground,
    Color? keycapBackground,
    Color? keycapBorder,
    Color? navBarBackground,
    Color? navBarBorder,
  }) {
    return JidarTokens(
      workspace: workspace ?? this.workspace,
      sidebar: sidebar ?? this.sidebar,
      sidebarBorder: sidebarBorder ?? this.sidebarBorder,
      card: card ?? this.card,
      cardBorder: cardBorder ?? this.cardBorder,
      cardHoverBorder: cardHoverBorder ?? this.cardHoverBorder,
      cardShadow: cardShadow ?? this.cardShadow,
      hoverSurface: hoverSurface ?? this.hoverSurface,
      inputFill: inputFill ?? this.inputFill,
      inputBorder: inputBorder ?? this.inputBorder,
      focusGlow: focusGlow ?? this.focusGlow,
      brandMarkBackground: brandMarkBackground ?? this.brandMarkBackground,
      brandMarkHighlight: brandMarkHighlight ?? this.brandMarkHighlight,
      brandMarkForeground: brandMarkForeground ?? this.brandMarkForeground,
      brandRing: brandRing ?? this.brandRing,
      brandShadow: brandShadow ?? this.brandShadow,
      unlockGradientTop: unlockGradientTop ?? this.unlockGradientTop,
      unlockGradientBottom: unlockGradientBottom ?? this.unlockGradientBottom,
      unlockGlow: unlockGlow ?? this.unlockGlow,
      unlockGlowWarm: unlockGlowWarm ?? this.unlockGlowWarm,
      unlockPanel: unlockPanel ?? this.unlockPanel,
      unlockPanelBorder: unlockPanelBorder ?? this.unlockPanelBorder,
      unlockPanelShadow: unlockPanelShadow ?? this.unlockPanelShadow,
      badgeBackground: badgeBackground ?? this.badgeBackground,
      badgeForeground: badgeForeground ?? this.badgeForeground,
      pdfPageBackground: pdfPageBackground ?? this.pdfPageBackground,
      pdfMatchText: pdfMatchText ?? this.pdfMatchText,
      pdfActiveMatchText: pdfActiveMatchText ?? this.pdfActiveMatchText,
      pdfPageShadow: pdfPageShadow ?? this.pdfPageShadow,
      toastBackground: toastBackground ?? this.toastBackground,
      toastBorder: toastBorder ?? this.toastBorder,
      toastForeground: toastForeground ?? this.toastForeground,
      toastAction: toastAction ?? this.toastAction,
      tooltipBackground: tooltipBackground ?? this.tooltipBackground,
      tooltipBorder: tooltipBorder ?? this.tooltipBorder,
      tooltipForeground: tooltipForeground ?? this.tooltipForeground,
      keycapBackground: keycapBackground ?? this.keycapBackground,
      keycapBorder: keycapBorder ?? this.keycapBorder,
      navBarBackground: navBarBackground ?? this.navBarBackground,
      navBarBorder: navBarBorder ?? this.navBarBorder,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is JidarTokens &&
        other.workspace == workspace &&
        other.sidebar == sidebar &&
        other.sidebarBorder == sidebarBorder &&
        other.card == card &&
        other.cardBorder == cardBorder &&
        other.cardHoverBorder == cardHoverBorder &&
        other.cardShadow == cardShadow &&
        other.hoverSurface == hoverSurface &&
        other.inputFill == inputFill &&
        other.inputBorder == inputBorder &&
        other.focusGlow == focusGlow &&
        other.brandMarkBackground == brandMarkBackground &&
        other.brandMarkHighlight == brandMarkHighlight &&
        other.brandMarkForeground == brandMarkForeground &&
        other.brandRing == brandRing &&
        other.brandShadow == brandShadow &&
        other.unlockGradientTop == unlockGradientTop &&
        other.unlockGradientBottom == unlockGradientBottom &&
        other.unlockGlow == unlockGlow &&
        other.unlockGlowWarm == unlockGlowWarm &&
        other.unlockPanel == unlockPanel &&
        other.unlockPanelBorder == unlockPanelBorder &&
        other.unlockPanelShadow == unlockPanelShadow &&
        other.badgeBackground == badgeBackground &&
        other.badgeForeground == badgeForeground &&
        other.pdfPageBackground == pdfPageBackground &&
        other.pdfMatchText == pdfMatchText &&
        other.pdfActiveMatchText == pdfActiveMatchText &&
        other.pdfPageShadow == pdfPageShadow &&
        other.toastBackground == toastBackground &&
        other.toastBorder == toastBorder &&
        other.toastForeground == toastForeground &&
        other.toastAction == toastAction &&
        other.tooltipBackground == tooltipBackground &&
        other.tooltipBorder == tooltipBorder &&
        other.tooltipForeground == tooltipForeground &&
        other.keycapBackground == keycapBackground &&
        other.keycapBorder == keycapBorder &&
        other.navBarBackground == navBarBackground &&
        other.navBarBorder == navBarBorder;
  }

  @override
  int get hashCode => Object.hashAll([
        workspace,
        sidebar,
        sidebarBorder,
        card,
        cardBorder,
        cardHoverBorder,
        cardShadow,
        hoverSurface,
        inputFill,
        inputBorder,
        focusGlow,
        brandMarkBackground,
        brandMarkHighlight,
        brandMarkForeground,
        brandRing,
        brandShadow,
        unlockGradientTop,
        unlockGradientBottom,
        unlockGlow,
        unlockGlowWarm,
        unlockPanel,
        unlockPanelBorder,
        unlockPanelShadow,
        badgeBackground,
        badgeForeground,
        pdfPageBackground,
        pdfMatchText,
        pdfActiveMatchText,
        pdfPageShadow,
        toastBackground,
        toastBorder,
        toastForeground,
        toastAction,
        tooltipBackground,
        tooltipBorder,
        tooltipForeground,
        keycapBackground,
        keycapBorder,
        navBarBackground,
        navBarBorder,
      ]);

  @override
  JidarTokens lerp(JidarTokens? other, double t) {
    if (other == null) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, t)!;
    return JidarTokens(
      workspace: mix(workspace, other.workspace),
      sidebar: mix(sidebar, other.sidebar),
      sidebarBorder: mix(sidebarBorder, other.sidebarBorder),
      card: mix(card, other.card),
      cardBorder: mix(cardBorder, other.cardBorder),
      cardHoverBorder: mix(cardHoverBorder, other.cardHoverBorder),
      cardShadow: mix(cardShadow, other.cardShadow),
      hoverSurface: mix(hoverSurface, other.hoverSurface),
      inputFill: mix(inputFill, other.inputFill),
      inputBorder: mix(inputBorder, other.inputBorder),
      focusGlow: mix(focusGlow, other.focusGlow),
      brandMarkBackground: mix(brandMarkBackground, other.brandMarkBackground),
      brandMarkHighlight: mix(brandMarkHighlight, other.brandMarkHighlight),
      brandMarkForeground: mix(brandMarkForeground, other.brandMarkForeground),
      brandRing: mix(brandRing, other.brandRing),
      brandShadow: mix(brandShadow, other.brandShadow),
      unlockGradientTop: mix(unlockGradientTop, other.unlockGradientTop),
      unlockGradientBottom: mix(unlockGradientBottom, other.unlockGradientBottom),
      unlockGlow: mix(unlockGlow, other.unlockGlow),
      unlockGlowWarm: mix(unlockGlowWarm, other.unlockGlowWarm),
      unlockPanel: mix(unlockPanel, other.unlockPanel),
      unlockPanelBorder: mix(unlockPanelBorder, other.unlockPanelBorder),
      unlockPanelShadow: mix(unlockPanelShadow, other.unlockPanelShadow),
      badgeBackground: mix(badgeBackground, other.badgeBackground),
      badgeForeground: mix(badgeForeground, other.badgeForeground),
      pdfPageBackground: mix(pdfPageBackground, other.pdfPageBackground),
      pdfMatchText: mix(pdfMatchText, other.pdfMatchText),
      pdfActiveMatchText: mix(pdfActiveMatchText, other.pdfActiveMatchText),
      pdfPageShadow: mix(pdfPageShadow, other.pdfPageShadow),
      toastBackground: mix(toastBackground, other.toastBackground),
      toastBorder: mix(toastBorder, other.toastBorder),
      toastForeground: mix(toastForeground, other.toastForeground),
      toastAction: mix(toastAction, other.toastAction),
      tooltipBackground: mix(tooltipBackground, other.tooltipBackground),
      tooltipBorder: mix(tooltipBorder, other.tooltipBorder),
      tooltipForeground: mix(tooltipForeground, other.tooltipForeground),
      keycapBackground: mix(keycapBackground, other.keycapBackground),
      keycapBorder: mix(keycapBorder, other.keycapBorder),
      navBarBackground: mix(navBarBackground, other.navBarBackground),
      navBarBorder: mix(navBarBorder, other.navBarBorder),
    );
  }
}

Color _blend(Color foreground, Color background, double alpha) =>
    Color.alphaBlend(foreground.withValues(alpha: alpha), background);

JidarTokens _lightTokens(ColorScheme scheme) {
  final card = scheme.surfaceContainerLowest;
  return JidarTokens(
    workspace: scheme.surface,
    sidebar: scheme.surfaceContainer,
    sidebarBorder: scheme.outlineVariant,
    card: card,
    cardBorder: scheme.outlineVariant,
    cardHoverBorder: _blend(scheme.primary, card, 0.55),
    cardShadow: const Color(0x1A2A1F14),
    hoverSurface: _blend(scheme.primary, card, 0.06),
    inputFill: scheme.surfaceContainerLow,
    inputBorder: scheme.outlineVariant,
    focusGlow: const Color(0x2E7D5E1E),
    brandMarkBackground: const Color(0xFFC9A24B),
    brandMarkHighlight: const Color(0xFFEAD498),
    brandMarkForeground: const Color(0xFF3A2B10),
    brandRing: const Color(0x66C9A24B),
    brandShadow: const Color(0x3D3A2B10),
    unlockGradientTop: const Color(0xFFFCF8F1),
    unlockGradientBottom: const Color(0xFFF0E5D3),
    unlockGlow: const Color(0x38D9B45C),
    unlockGlowWarm: const Color(0x24B48A5E),
    unlockPanel: card,
    unlockPanelBorder: const Color(0xFFEADFCE),
    unlockPanelShadow: const Color(0x292A1F14),
    badgeBackground: scheme.primaryContainer,
    badgeForeground: scheme.primary,
    pdfPageBackground: scheme.surfaceContainerHigh,
    pdfMatchText: const Color(0x73D9B45C),
    pdfActiveMatchText: const Color(0x99B3832A),
    pdfPageShadow: const Color(0x332A1F14),
    toastBackground: const Color(0xFF2B221A),
    toastBorder: const Color(0x66B9975A),
    toastForeground: const Color(0xFFF7F1E6),
    toastAction: const Color(0xFFE0C27A),
    tooltipBackground: const Color(0xFF2B221A),
    tooltipBorder: const Color(0x66B9975A),
    tooltipForeground: const Color(0xFFF7F1E6),
    keycapBackground: scheme.surfaceContainerHigh,
    keycapBorder: const Color(0xFFDCCFBB),
    navBarBackground: card,
    navBarBorder: scheme.outlineVariant,
  );
}

JidarTokens _darkTokens(ColorScheme scheme) {
  final card = scheme.surfaceContainerLow;
  return JidarTokens(
    workspace: scheme.surface,
    sidebar: scheme.surfaceContainer,
    sidebarBorder: scheme.outlineVariant,
    card: card,
    cardBorder: scheme.outlineVariant,
    cardHoverBorder: _blend(scheme.primary, card, 0.6),
    cardShadow: const Color(0x66090604),
    hoverSurface: _blend(scheme.primary, card, 0.08),
    inputFill: scheme.surfaceContainerHigh,
    inputBorder: scheme.outlineVariant,
    focusGlow: const Color(0x40D9B45C),
    brandMarkBackground: const Color(0xFF2E2415),
    brandMarkHighlight: const Color(0xFF4A3A1D),
    brandMarkForeground: const Color(0xFFE6C97F),
    brandRing: const Color(0x66D9B45C),
    brandShadow: const Color(0x66090604),
    unlockGradientTop: const Color(0xFF1C1610),
    unlockGradientBottom: const Color(0xFF0F0C09),
    unlockGlow: const Color(0x2ED9B45C),
    unlockGlowWarm: const Color(0x24B48A5E),
    unlockPanel: const Color(0xFF1F1913),
    unlockPanelBorder: const Color(0xFF3B3126),
    unlockPanelShadow: const Color(0x66090604),
    badgeBackground: scheme.primaryContainer,
    badgeForeground: const Color(0xFFE6C97F),
    pdfPageBackground: const Color(0xFF0F0C09),
    pdfMatchText: const Color(0x66D9B45C),
    pdfActiveMatchText: const Color(0x99E0C27A),
    pdfPageShadow: const Color(0x66090604),
    toastBackground: const Color(0xFF332A20),
    toastBorder: const Color(0x66D9B45C),
    toastForeground: const Color(0xFFF6EFE4),
    toastAction: const Color(0xFFE0C27A),
    tooltipBackground: const Color(0xFF2E251C),
    tooltipBorder: const Color(0x66D9B45C),
    tooltipForeground: const Color(0xFFF6EFE4),
    keycapBackground: scheme.surfaceContainerHigh,
    keycapBorder: scheme.outlineVariant,
    navBarBackground: card,
    navBarBorder: scheme.outlineVariant,
  );
}

ColorScheme _lightScheme() {
  final primaryContainer = _blend(jidarGold, jidarWarmWhite, 0.24);
  final secondaryContainer = _blend(const Color(0xFFD9B45C), jidarWarmWhite, 0.20);
  final tertiaryContainer = _blend(const Color(0xFFB48A5E), jidarWarmWhite, 0.16);
  final errorContainer = _blend(const Color(0xFFC2574A), jidarWarmWhite, 0.18);
  return ColorScheme(
    brightness: Brightness.light,
    primary: jidarGoldDark,
    onPrimary: const Color(0xFFFFFDF8),
    primaryContainer: primaryContainer,
    onPrimaryContainer: const Color(0xFF3E2E0F),
    primaryFixed: primaryContainer,
    primaryFixedDim: secondaryContainer,
    onPrimaryFixed: const Color(0xFF3E2E0F),
    onPrimaryFixedVariant: jidarGoldDark,
    secondary: const Color(0xFF6E523C),
    onSecondary: const Color(0xFFFFFDF8),
    secondaryContainer: secondaryContainer,
    onSecondaryContainer: const Color(0xFF382A12),
    secondaryFixed: primaryContainer,
    secondaryFixedDim: secondaryContainer,
    onSecondaryFixed: const Color(0xFF382A12),
    onSecondaryFixedVariant: jidarGoldDark,
    tertiary: const Color(0xFF8A6544),
    onTertiary: const Color(0xFFFFFDF8),
    tertiaryContainer: tertiaryContainer,
    onTertiaryContainer: const Color(0xFF3B2A1C),
    tertiaryFixed: tertiaryContainer,
    tertiaryFixedDim: _blend(const Color(0xFFB48A5E), jidarWarmWhite, 0.24),
    onTertiaryFixed: const Color(0xFF3B2A1C),
    onTertiaryFixedVariant: const Color(0xFF8A6544),
    error: const Color(0xFF9C3D2E),
    onError: const Color(0xFFFFFDF8),
    errorContainer: errorContainer,
    onErrorContainer: const Color(0xFF4A150D),
    surface: jidarIvory,
    onSurface: jidarCharcoal,
    surfaceDim: const Color(0xFFEFE8DC),
    surfaceBright: jidarWarmWhite,
    surfaceContainerLowest: jidarWarmWhite,
    surfaceContainerLow: const Color(0xFFFCF9F3),
    surfaceContainer: jidarCream,
    surfaceContainerHigh: const Color(0xFFECE3D5),
    surfaceContainerHighest: jidarSand,
    onSurfaceVariant: jidarMutedBrown,
    outline: const Color(0xFFA6957F),
    outlineVariant: const Color(0xFFE4D9C8),
    shadow: const Color(0xFF2A1F14),
    scrim: const Color(0xFF1C150F),
    inverseSurface: jidarEspresso,
    onInverseSurface: const Color(0xFFF7F1E6),
    inversePrimary: jidarGold,
    surfaceTint: jidarTransparent,
  );
}

ColorScheme _darkScheme() {
  const surface = Color(0xFF15110D);
  final primaryContainer = _blend(jidarGold, surface, 0.22);
  final secondaryContainer = _blend(jidarGold, surface, 0.18);
  final tertiaryContainer = _blend(const Color(0xFFC9A48B), surface, 0.16);
  final errorContainer = _blend(const Color(0xFFE9A090), surface, 0.20);
  return ColorScheme(
    brightness: Brightness.dark,
    primary: jidarGold,
    onPrimary: const Color(0xFF231A0C),
    primaryContainer: primaryContainer,
    onPrimaryContainer: const Color(0xFFF0D9A4),
    primaryFixed: primaryContainer,
    primaryFixedDim: const Color(0xFF4A3A1E),
    onPrimaryFixed: const Color(0xFFF0D9A4),
    onPrimaryFixedVariant: jidarGoldLight,
    secondary: const Color(0xFFC5A27B),
    onSecondary: const Color(0xFF2A1D10),
    secondaryContainer: secondaryContainer,
    onSecondaryContainer: const Color(0xFFF2E2C9),
    secondaryFixed: primaryContainer,
    secondaryFixedDim: const Color(0xFF4A3A1E),
    onSecondaryFixed: const Color(0xFFF2E2C9),
    onSecondaryFixedVariant: const Color(0xFFE6C97F),
    tertiary: const Color(0xFFC9A48B),
    onTertiary: const Color(0xFF2F1F15),
    tertiaryContainer: tertiaryContainer,
    onTertiaryContainer: const Color(0xFFF3E2D5),
    tertiaryFixed: tertiaryContainer,
    tertiaryFixedDim: _blend(const Color(0xFFC9A48B), surface, 0.22),
    onTertiaryFixed: const Color(0xFFF3E2D5),
    onTertiaryFixedVariant: const Color(0xFFE0C2AC),
    error: const Color(0xFFE9A090),
    onError: const Color(0xFF3D140D),
    errorContainer: errorContainer,
    onErrorContainer: const Color(0xFFF8DCD4),
    surface: surface,
    onSurface: const Color(0xFFF6EFE4),
    surfaceDim: const Color(0xFF0C0907),
    surfaceBright: const Color(0xFF3B3126),
    surfaceContainerLowest: const Color(0xFF0F0C09),
    surfaceContainerLow: const Color(0xFF1B1611),
    surfaceContainer: const Color(0xFF211B15),
    surfaceContainerHigh: const Color(0xFF2A231B),
    surfaceContainerHighest: const Color(0xFF332B21),
    onSurfaceVariant: const Color(0xFFC0B2A1),
    outline: const Color(0xFF8A7B69),
    outlineVariant: const Color(0xFF4A3F31),
    shadow: const Color(0xFF090604),
    scrim: const Color(0xFF090604),
    inverseSurface: const Color(0xFFF6EFE4),
    onInverseSurface: const Color(0xFF2B241D),
    inversePrimary: jidarGoldDark,
    surfaceTint: jidarTransparent,
  );
}

ThemeData buildJidarTheme(Brightness brightness) {
  final isDark = brightness == Brightness.dark;
  final scheme = isDark ? _darkScheme() : _lightScheme();
  final tokens = isDark ? _darkTokens(scheme) : _lightTokens(scheme);
  final base = ThemeData(useMaterial3: true, colorScheme: scheme);
  final baseText = base.textTheme.apply(
    bodyColor: scheme.onSurface,
    displayColor: scheme.onSurface,
  );
  final textTheme = baseText.copyWith(
    headlineLarge: baseText.headlineLarge?.copyWith(
      fontSize: 30,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.4,
      height: 1.2,
      color: scheme.onSurface,
    ),
    headlineMedium: baseText.headlineMedium?.copyWith(
      fontSize: 26,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.3,
      height: 1.25,
      color: scheme.onSurface,
    ),
    headlineSmall: baseText.headlineSmall?.copyWith(
      fontSize: 24,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.2,
      height: 1.25,
      color: scheme.onSurface,
    ),
    titleLarge: baseText.titleLarge?.copyWith(
      fontSize: 19,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.1,
      height: 1.3,
      color: scheme.onSurface,
    ),
    titleMedium: baseText.titleMedium?.copyWith(
      fontSize: 15.5,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.1,
      height: 1.35,
      color: scheme.onSurface,
    ),
    titleSmall: baseText.titleSmall?.copyWith(
      fontSize: 13.5,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.1,
      height: 1.35,
      color: scheme.onSurface,
    ),
    bodyLarge: baseText.bodyLarge?.copyWith(
      fontSize: 15.5,
      fontWeight: FontWeight.w400,
      height: 1.5,
      color: scheme.onSurface,
    ),
    bodyMedium: baseText.bodyMedium?.copyWith(
      fontSize: 14,
      fontWeight: FontWeight.w400,
      height: 1.45,
      color: scheme.onSurface,
    ),
    bodySmall: baseText.bodySmall?.copyWith(
      fontSize: 12.5,
      fontWeight: FontWeight.w400,
      height: 1.4,
      color: scheme.onSurfaceVariant,
    ),
    labelLarge: baseText.labelLarge?.copyWith(
      fontSize: 14,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.15,
      color: scheme.onSurface,
    ),
    labelMedium: baseText.labelMedium?.copyWith(
      fontSize: 12,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.3,
      color: scheme.onSurfaceVariant,
    ),
    labelSmall: baseText.labelSmall?.copyWith(
      fontSize: 11,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.4,
      color: scheme.onSurfaceVariant,
    ),
  );
  final labelStyle = textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600);
  final cardShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(jidarRadiusLg),
    side: BorderSide(color: tokens.cardBorder),
  );
  final dialogShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(jidarRadiusXl),
    side: BorderSide(color: tokens.cardBorder),
  );
  final menuShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(jidarRadiusMd),
    side: BorderSide(color: tokens.cardBorder),
  );
  final inputBorder = OutlineInputBorder(
    borderRadius: BorderRadius.circular(jidarRadiusMd),
    borderSide: BorderSide(color: tokens.inputBorder),
  );
  final focusedInputBorder = OutlineInputBorder(
    borderRadius: BorderRadius.circular(jidarRadiusMd),
    borderSide: BorderSide(color: scheme.primary, width: 1.6),
  );

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    extensions: [tokens],
    scaffoldBackgroundColor: tokens.workspace,
    canvasColor: tokens.card,
    cardColor: tokens.card,
    dividerColor: scheme.outlineVariant,
    shadowColor: scheme.shadow,
    hintColor: scheme.onSurfaceVariant,
    focusColor: scheme.primary.withValues(alpha: 0.16),
    hoverColor: scheme.primary.withValues(alpha: 0.06),
    highlightColor: scheme.primary.withValues(alpha: 0.10),
    splashColor: scheme.primary.withValues(alpha: 0.10),
    disabledColor: scheme.onSurface.withValues(alpha: 0.36),
    unselectedWidgetColor: scheme.onSurfaceVariant,
    textTheme: textTheme,
    iconTheme: IconThemeData(color: scheme.onSurface),
    appBarTheme: AppBarThemeData(
      backgroundColor: tokens.workspace,
      foregroundColor: scheme.onSurface,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: jidarTransparent,
      shadowColor: scheme.shadow,
      iconTheme: IconThemeData(color: scheme.onSurface),
      actionsIconTheme: IconThemeData(color: scheme.onSurfaceVariant),
      titleTextStyle: textTheme.titleLarge?.copyWith(
        color: scheme.onSurface,
        fontWeight: FontWeight.w600,
      ),
    ),
    cardTheme: CardThemeData(
      elevation: 1,
      color: tokens.card,
      surfaceTintColor: jidarTransparent,
      shadowColor: tokens.cardShadow,
      margin: EdgeInsets.zero,
      shape: cardShape,
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: tokens.inputFill,
      contentPadding: const EdgeInsets.fromLTRB(14, 20, 14, 12),
      border: inputBorder,
      enabledBorder: inputBorder,
      focusedBorder: focusedInputBorder,
      disabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(jidarRadiusMd),
        borderSide: BorderSide(color: tokens.inputBorder.withValues(alpha: 0.5)),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(jidarRadiusMd),
        borderSide: BorderSide(color: scheme.error),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(jidarRadiusMd),
        borderSide: BorderSide(color: scheme.error, width: 1.8),
      ),
      labelStyle: textTheme.bodyMedium?.copyWith(
        color: scheme.onSurfaceVariant,
        fontSize: 14,
      ),
      floatingLabelStyle: textTheme.labelMedium?.copyWith(
        color: scheme.primary,
        fontWeight: FontWeight.w600,
        fontSize: 12.5,
      ),
      hintStyle: textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
      helperStyle: textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
      errorStyle: textTheme.bodySmall?.copyWith(
        color: scheme.error,
        fontWeight: FontWeight.w500,
      ),
      prefixIconColor: scheme.onSurfaceVariant,
      suffixIconColor: scheme.onSurfaceVariant,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 46),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(jidarRadiusMd)),
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        disabledBackgroundColor: scheme.onSurface.withValues(alpha: 0.10),
        disabledForegroundColor: scheme.onSurface.withValues(alpha: 0.36),
        elevation: 1,
        shadowColor: tokens.cardShadow,
        surfaceTintColor: jidarTransparent,
        textStyle: labelStyle,
        overlayColor: scheme.onPrimary.withValues(alpha: 0.14),
        animationDuration: const Duration(milliseconds: 160),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 46),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(jidarRadiusMd)),
        foregroundColor: scheme.primary,
        disabledForegroundColor: scheme.onSurface.withValues(alpha: 0.36),
        side: BorderSide(color: scheme.primary.withValues(alpha: 0.55), width: 1.2),
        textStyle: labelStyle,
        overlayColor: scheme.primary.withValues(alpha: 0.08),
        animationDuration: const Duration(milliseconds: 160),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: scheme.primary,
        disabledForegroundColor: scheme.onSurface.withValues(alpha: 0.36),
        textStyle: labelStyle,
        minimumSize: const Size(0, 38),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        overlayColor: scheme.primary.withValues(alpha: 0.08),
        animationDuration: const Duration(milliseconds: 160),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? scheme.onSurface.withValues(alpha: 0.36)
              : scheme.onSurfaceVariant,
        ),
        overlayColor: WidgetStatePropertyAll(scheme.primary.withValues(alpha: 0.10)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? scheme.onSurface.withValues(alpha: 0.36)
              : states.contains(WidgetState.selected)
                  ? scheme.onSecondaryContainer
                  : scheme.onSurface,
        ),
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? scheme.secondaryContainer
              : jidarTransparent,
        ),
        side: WidgetStateProperty.resolveWith(
          (states) => BorderSide(
            color: states.contains(WidgetState.selected)
                ? scheme.primary
                : scheme.outlineVariant,
          ),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
        overlayColor: WidgetStatePropertyAll(scheme.primary.withValues(alpha: 0.08)),
        textStyle: WidgetStatePropertyAll(labelStyle),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled)) {
          return scheme.onSurface.withValues(alpha: 0.36);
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
        (states) => states.contains(WidgetState.selected) ? scheme.primary : jidarTransparent,
      ),
      checkColor: WidgetStatePropertyAll(scheme.onPrimary),
      side: BorderSide(color: scheme.outline, width: 1.5),
      overlayColor: WidgetStatePropertyAll(scheme.primary.withValues(alpha: 0.12)),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: tokens.card,
      selectedColor: scheme.secondaryContainer,
      secondarySelectedColor: scheme.secondaryContainer,
      disabledColor: scheme.surfaceContainerHigh.withValues(alpha: 0.6),
      checkmarkColor: scheme.primary,
      shadowColor: jidarTransparent,
      surfaceTintColor: jidarTransparent,
      selectedShadowColor: jidarTransparent,
      elevation: 0,
      pressElevation: 0,
      side: BorderSide(color: scheme.outlineVariant),
      shape: const StadiumBorder(),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      labelStyle: textTheme.labelLarge?.copyWith(
        color: scheme.onSurface,
        fontSize: 13,
        fontWeight: FontWeight.w500,
      ),
      secondaryLabelStyle: textTheme.labelLarge?.copyWith(
        color: scheme.onSecondaryContainer,
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
      iconTheme: IconThemeData(color: scheme.onSurfaceVariant, size: 18),
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, thickness: 1, space: 1),
    listTileTheme: ListTileThemeData(
      textColor: scheme.onSurface,
      iconColor: scheme.onSurfaceVariant,
      selectedColor: scheme.primary,
      tileColor: jidarTransparent,
      selectedTileColor: _blend(scheme.primary, tokens.card, 0.13),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
      titleTextStyle: textTheme.bodyLarge?.copyWith(
        color: scheme.onSurface,
        fontSize: 14,
        fontWeight: FontWeight.w500,
        height: 1.35,
      ),
      subtitleTextStyle: textTheme.bodySmall?.copyWith(
        color: scheme.onSurfaceVariant,
        fontSize: 12.5,
        fontWeight: FontWeight.w400,
        height: 1.35,
      ),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: scheme.primary,
      linearTrackColor: scheme.surfaceContainerHighest,
      circularTrackColor: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
      refreshBackgroundColor: tokens.card,
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 68,
      backgroundColor: tokens.navBarBackground,
      surfaceTintColor: jidarTransparent,
      elevation: 0,
      shadowColor: tokens.cardShadow,
      indicatorColor: scheme.primaryContainer,
      indicatorShape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return textTheme.labelMedium?.copyWith(
          color: selected ? scheme.primary : scheme.onSurfaceVariant,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          letterSpacing: 0.2,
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
      overlayColor: WidgetStatePropertyAll(scheme.primary.withValues(alpha: 0.08)),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: tokens.card,
      surfaceTintColor: jidarTransparent,
      elevation: 8,
      shadowColor: tokens.cardShadow,
      shape: dialogShape,
      iconColor: scheme.primary,
      titleTextStyle: textTheme.titleLarge?.copyWith(
        color: scheme.onSurface,
        fontWeight: FontWeight.w600,
      ),
      contentTextStyle: textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: tokens.card,
      modalBackgroundColor: tokens.card,
      surfaceTintColor: jidarTransparent,
      elevation: 0,
      modalElevation: 0,
      shadowColor: tokens.cardShadow,
      modalBarrierColor: scheme.scrim.withValues(alpha: isDark ? 0.64 : 0.42),
      dragHandleColor: scheme.outline.withValues(alpha: 0.6),
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(jidarRadiusXl)),
        side: BorderSide(color: tokens.cardBorder),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: tokens.card,
      surfaceTintColor: jidarTransparent,
      elevation: 6,
      shadowColor: tokens.cardShadow,
      shape: menuShape,
      textStyle: textTheme.bodyMedium?.copyWith(color: scheme.onSurface),
      labelTextStyle: WidgetStatePropertyAll(
        textTheme.bodyMedium?.copyWith(color: scheme.onSurface),
      ),
      iconColor: scheme.onSurfaceVariant,
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(tokens.card),
        surfaceTintColor: const WidgetStatePropertyAll(jidarTransparent),
        shadowColor: WidgetStatePropertyAll(tokens.cardShadow),
        elevation: const WidgetStatePropertyAll(6),
        side: WidgetStatePropertyAll(BorderSide(color: tokens.cardBorder)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(jidarRadiusMd)),
        ),
      ),
    ),
    dropdownMenuTheme: DropdownMenuThemeData(
      textStyle: textTheme.bodyMedium?.copyWith(color: scheme.onSurface),
      menuStyle: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(tokens.card),
        surfaceTintColor: const WidgetStatePropertyAll(jidarTransparent),
        shadowColor: WidgetStatePropertyAll(tokens.cardShadow),
        elevation: const WidgetStatePropertyAll(6),
        side: WidgetStatePropertyAll(BorderSide(color: tokens.cardBorder)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(jidarRadiusMd)),
        ),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: tokens.toastBackground,
      contentTextStyle: textTheme.bodyMedium?.copyWith(
        color: tokens.toastForeground,
        fontWeight: FontWeight.w500,
      ),
      actionTextColor: tokens.toastAction,
      disabledActionTextColor: tokens.toastForeground.withValues(alpha: 0.38),
      closeIconColor: tokens.toastForeground,
      elevation: 4,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(jidarRadiusMd),
        side: BorderSide(color: tokens.toastBorder),
      ),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: tokens.tooltipBackground,
        borderRadius: BorderRadius.circular(jidarRadiusSm),
        border: Border.all(color: tokens.tooltipBorder),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      textStyle: textTheme.bodySmall?.copyWith(color: tokens.tooltipForeground),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStatePropertyAll(scheme.outline.withValues(alpha: 0.55)),
      trackColor: const WidgetStatePropertyAll(jidarTransparent),
      radius: const Radius.circular(8),
    ),
    dataTableTheme: DataTableThemeData(
      headingRowColor: WidgetStatePropertyAll(scheme.surfaceContainerHigh),
      dataRowColor: WidgetStatePropertyAll(tokens.card),
      headingTextStyle: textTheme.labelLarge?.copyWith(
        color: scheme.onSurface,
        fontWeight: FontWeight.w700,
      ),
      dataTextStyle: textTheme.bodyMedium?.copyWith(color: scheme.onSurface),
      dividerThickness: 1,
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: scheme.primary,
      selectionColor: scheme.primary.withValues(alpha: 0.24),
      selectionHandleColor: scheme.primary,
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: scheme.primary,
      unselectedLabelColor: scheme.onSurfaceVariant,
      indicatorColor: scheme.primary,
      indicatorSize: TabBarIndicatorSize.label,
      dividerColor: scheme.outlineVariant,
      dividerHeight: 1,
      labelStyle: labelStyle,
      unselectedLabelStyle: labelStyle?.copyWith(fontWeight: FontWeight.w500),
      overlayColor: WidgetStatePropertyAll(scheme.primary.withValues(alpha: 0.06)),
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
