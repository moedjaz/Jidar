import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jidar/appearance_store.dart';
import 'package:jidar/fake_backend.dart';
import 'package:jidar/main.dart';
import 'package:jidar/screens/vault_shell.dart';
import 'package:jidar/theme.dart';
import 'package:material_ui/material_ui.dart';

double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

bool _isWarm(Color color) {
  final argb = color.toARGB32();
  final r = (argb >> 16) & 0xFF;
  final g = (argb >> 8) & 0xFF;
  final b = argb & 0xFF;
  return r >= g && g >= b;
}

bool _isGold(Color color) {
  if (color.a == 0) return false;
  final hsv = HSVColor.fromColor(color);
  final argb = color.toARGB32();
  final r = (argb >> 16) & 0xFF;
  final g = (argb >> 8) & 0xFF;
  final b = argb & 0xFF;
  return hsv.hue >= 32 &&
      hsv.hue <= 55 &&
      hsv.saturation > 0.10 &&
      r >= g &&
      g >= b;
}

String _hex(Color color) => '0x${color.toARGB32().toRadixString(16).padLeft(8, '0')}';

Color? _resolveColor(WidgetStateProperty<Color?>? property, [Set<WidgetState> states = const {}]) =>
    property?.resolve(states);

Color? _styleColor(ButtonStyle? style, WidgetStateProperty<Color?>? Function(ButtonStyle) get, Set<WidgetState> states) =>
    get(style!)?.resolve(states);

BorderSide? _styleSide(ButtonStyle? style, WidgetStateProperty<BorderSide?>? Function(ButtonStyle) get, Set<WidgetState> states) =>
    get(style!)?.resolve(states);

List<MapEntry<String, Color>> _schemeRoles(ColorScheme s) => [
      MapEntry('primary', s.primary),
      MapEntry('onPrimary', s.onPrimary),
      MapEntry('primaryContainer', s.primaryContainer),
      MapEntry('onPrimaryContainer', s.onPrimaryContainer),
      MapEntry('primaryFixed', s.primaryFixed),
      MapEntry('primaryFixedDim', s.primaryFixedDim),
      MapEntry('onPrimaryFixed', s.onPrimaryFixed),
      MapEntry('onPrimaryFixedVariant', s.onPrimaryFixedVariant),
      MapEntry('secondary', s.secondary),
      MapEntry('onSecondary', s.onSecondary),
      MapEntry('secondaryContainer', s.secondaryContainer),
      MapEntry('onSecondaryContainer', s.onSecondaryContainer),
      MapEntry('secondaryFixed', s.secondaryFixed),
      MapEntry('secondaryFixedDim', s.secondaryFixedDim),
      MapEntry('onSecondaryFixed', s.onSecondaryFixed),
      MapEntry('onSecondaryFixedVariant', s.onSecondaryFixedVariant),
      MapEntry('tertiary', s.tertiary),
      MapEntry('onTertiary', s.onTertiary),
      MapEntry('tertiaryContainer', s.tertiaryContainer),
      MapEntry('onTertiaryContainer', s.onTertiaryContainer),
      MapEntry('tertiaryFixed', s.tertiaryFixed),
      MapEntry('tertiaryFixedDim', s.tertiaryFixedDim),
      MapEntry('onTertiaryFixed', s.onTertiaryFixed),
      MapEntry('onTertiaryFixedVariant', s.onTertiaryFixedVariant),
      MapEntry('error', s.error),
      MapEntry('onError', s.onError),
      MapEntry('errorContainer', s.errorContainer),
      MapEntry('onErrorContainer', s.onErrorContainer),
      MapEntry('surface', s.surface),
      MapEntry('onSurface', s.onSurface),
      MapEntry('surfaceDim', s.surfaceDim),
      MapEntry('surfaceBright', s.surfaceBright),
      MapEntry('surfaceContainerLowest', s.surfaceContainerLowest),
      MapEntry('surfaceContainerLow', s.surfaceContainerLow),
      MapEntry('surfaceContainer', s.surfaceContainer),
      MapEntry('surfaceContainerHigh', s.surfaceContainerHigh),
      MapEntry('surfaceContainerHighest', s.surfaceContainerHighest),
      MapEntry('onSurfaceVariant', s.onSurfaceVariant),
      MapEntry('outline', s.outline),
      MapEntry('outlineVariant', s.outlineVariant),
      MapEntry('shadow', s.shadow),
      MapEntry('scrim', s.scrim),
      MapEntry('inverseSurface', s.inverseSurface),
      MapEntry('onInverseSurface', s.onInverseSurface),
      MapEntry('inversePrimary', s.inversePrimary),
    ];

List<MapEntry<String, Color?>> _themeColors(ThemeData theme) {
  final input = theme.inputDecorationTheme;
  final filled = theme.filledButtonTheme.style;
  final outlined = theme.outlinedButtonTheme.style;
  final text = theme.textButtonTheme.style;
  final chip = theme.chipTheme;
  final switchTheme = theme.switchTheme;
  final checkbox = theme.checkboxTheme;
  final progress = theme.progressIndicatorTheme;
  final nav = theme.navigationBarTheme;
  final snack = theme.snackBarTheme;
  final tooltip = theme.tooltipTheme;
  final listTile = theme.listTileTheme;
  final segmented = theme.segmentedButtonTheme.style;
  final dataTable = theme.dataTableTheme;
  final selection = theme.textSelectionTheme;
  const selected = {WidgetState.selected};
  const unselected = <WidgetState>{};
  return [
    MapEntry('scaffoldBackgroundColor', theme.scaffoldBackgroundColor),
    MapEntry('canvasColor', theme.canvasColor),
    MapEntry('cardColor', theme.cardColor),
    MapEntry('dividerColor', theme.dividerColor),
    MapEntry('shadowColor', theme.shadowColor),
    MapEntry('hintColor', theme.hintColor),
    MapEntry('focusColor', theme.focusColor),
    MapEntry('hoverColor', theme.hoverColor),
    MapEntry('highlightColor', theme.highlightColor),
    MapEntry('splashColor', theme.splashColor),
    MapEntry('disabledColor', theme.disabledColor),
    MapEntry('unselectedWidgetColor', theme.unselectedWidgetColor),
    MapEntry('iconTheme', theme.iconTheme.color),
    MapEntry('textTheme.headlineSmall', theme.textTheme.headlineSmall?.color),
    MapEntry('textTheme.titleLarge', theme.textTheme.titleLarge?.color),
    MapEntry('textTheme.titleMedium', theme.textTheme.titleMedium?.color),
    MapEntry('textTheme.bodyMedium', theme.textTheme.bodyMedium?.color),
    MapEntry('textTheme.bodySmall', theme.textTheme.bodySmall?.color),
    MapEntry('textTheme.labelLarge', theme.textTheme.labelLarge?.color),
    MapEntry('cardTheme.color', theme.cardTheme.color),
    MapEntry('cardTheme.shadowColor', theme.cardTheme.shadowColor),
    MapEntry('cardTheme.shape.side', (theme.cardTheme.shape as RoundedRectangleBorder?)?.side.color),
    MapEntry('input.fillColor', input.fillColor),
    MapEntry('input.labelStyle', input.labelStyle?.color),
    MapEntry('input.floatingLabelStyle', input.floatingLabelStyle?.color),
    MapEntry('input.hintStyle', input.hintStyle?.color),
    MapEntry('input.errorStyle', input.errorStyle?.color),
    MapEntry('input.border', (input.border as OutlineInputBorder?)?.borderSide.color),
    MapEntry('input.enabledBorder', (input.enabledBorder as OutlineInputBorder?)?.borderSide.color),
    MapEntry('input.focusedBorder', (input.focusedBorder as OutlineInputBorder?)?.borderSide.color),
    MapEntry('input.errorBorder', (input.errorBorder as OutlineInputBorder?)?.borderSide.color),
    MapEntry('filledButton.bg', _styleColor(filled, (s) => s.backgroundColor, unselected)),
    MapEntry('filledButton.fg', _styleColor(filled, (s) => s.foregroundColor, unselected)),
    MapEntry('filledButton.disabledBg', _styleColor(filled, (s) => s.backgroundColor, {WidgetState.disabled})),
    MapEntry('outlinedButton.fg', _styleColor(outlined, (s) => s.foregroundColor, unselected)),
    MapEntry('outlinedButton.side', _styleSide(outlined, (s) => s.side, unselected)?.color),
    MapEntry('textButton.fg', _styleColor(text, (s) => s.foregroundColor, unselected)),
    MapEntry('chip.backgroundColor', chip.backgroundColor),
    MapEntry('chip.selectedColor', chip.selectedColor),
    MapEntry('chip.checkmarkColor', chip.checkmarkColor),
    MapEntry('chip.side', chip.side?.color),
    MapEntry('chip.labelStyle', chip.labelStyle?.color),
    MapEntry('chip.secondaryLabelStyle', chip.secondaryLabelStyle?.color),
    MapEntry('switch.selectedThumb', _resolveColor(switchTheme.thumbColor, selected)),
    MapEntry('switch.selectedTrack', _resolveColor(switchTheme.trackColor, selected)),
    MapEntry('switch.thumb', _resolveColor(switchTheme.thumbColor, unselected)),
    MapEntry('switch.track', _resolveColor(switchTheme.trackColor, unselected)),
    MapEntry('checkbox.fill', _resolveColor(checkbox.fillColor, selected)),
    MapEntry('checkbox.check', _resolveColor(checkbox.checkColor, selected)),
    MapEntry('progress.color', progress.color),
    MapEntry('progress.linearTrack', progress.linearTrackColor),
    MapEntry('navigationBar.background', nav.backgroundColor),
    MapEntry('navigationBar.indicator', nav.indicatorColor),
    MapEntry('navigationBar.selectedIcon',
        nav.iconTheme?.resolve(selected)?.color),
    MapEntry('navigationBar.icon', nav.iconTheme?.resolve(unselected)?.color),
    MapEntry('navigationBar.selectedLabel',
        nav.labelTextStyle?.resolve(selected)?.color),
    MapEntry('navigationBar.label', nav.labelTextStyle?.resolve(unselected)?.color),
    MapEntry('dialog.backgroundColor', theme.dialogTheme.backgroundColor),
    MapEntry('dialog.iconColor', theme.dialogTheme.iconColor),
    MapEntry('dialog.titleColor', theme.dialogTheme.titleTextStyle?.color),
    MapEntry('dialog.contentColor', theme.dialogTheme.contentTextStyle?.color),
    MapEntry('bottomSheet.backgroundColor', theme.bottomSheetTheme.backgroundColor),
    MapEntry('bottomSheet.dragHandleColor', theme.bottomSheetTheme.dragHandleColor),
    MapEntry('popupMenu.color', theme.popupMenuTheme.color),
    MapEntry('snackBar.backgroundColor', snack.backgroundColor),
    MapEntry('snackBar.contentColor', snack.contentTextStyle?.color),
    MapEntry('snackBar.actionColor', snack.actionTextColor),
    MapEntry('tooltip.backgroundColor',
        (tooltip.decoration as BoxDecoration?)?.color),
    MapEntry('tooltip.textColor', tooltip.textStyle?.color),
    MapEntry('dividerTheme.color', theme.dividerTheme.color),
    MapEntry('listTile.textColor', listTile.textColor),
    MapEntry('listTile.iconColor', listTile.iconColor),
    MapEntry('listTile.selectedColor', listTile.selectedColor),
    MapEntry('listTile.selectedTileColor', listTile.selectedTileColor),
    MapEntry('segmented.selectedBg', _styleColor(segmented, (s) => s.backgroundColor, selected)),
    MapEntry('segmented.selectedFg', _styleColor(segmented, (s) => s.foregroundColor, selected)),
    MapEntry('segmented.fg', _styleColor(segmented, (s) => s.foregroundColor, unselected)),
    MapEntry('segmented.side', _styleSide(segmented, (s) => s.side, selected)?.color),
    MapEntry('dataTable.headingColor', dataTable.headingTextStyle?.color),
    MapEntry('dataTable.dataColor', dataTable.dataTextStyle?.color),
    MapEntry('dataTable.headingRow', dataTable.headingRowColor?.resolve(unselected)),
    MapEntry('dataTable.dataRow', dataTable.dataRowColor?.resolve(unselected)),
    MapEntry('selection.cursor', selection.cursorColor),
    MapEntry('selection.handle', selection.selectionHandleColor),
    MapEntry('selection.selection', selection.selectionColor),
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('jidar/platform'), (call) async {
      if (call.method == 'helloAvailable' || call.method == 'helloHasKey') return false;
      if (call.method == 'setCaptureProtection') return false;
      return null;
    });
  });

  group('Jidar palette', () {
    test('light scheme is a warm ivory, brown and soft-gold language', () {
      final theme = buildJidarTheme(Brightness.light);
      final scheme = theme.colorScheme;
      final tokens = theme.extension<JidarTokens>();
      expect(tokens, isNotNull);

      for (final entry in _schemeRoles(scheme)) {
        expect(
          _isWarm(entry.value),
          isTrue,
          reason: '${entry.key} ${_hex(entry.value)} is not a warm colour',
        );
      }
      for (final entry in _themeColors(theme)) {
        final color = entry.value;
        if (color == null) continue;
        expect(
          _isWarm(color),
          isTrue,
          reason: '${entry.key} ${_hex(color)} is not a warm colour',
        );
      }

      // Warm whites, soft ivory and cream surfaces are light and distinctly layered.
      for (final entry in {
        'surface': scheme.surface,
        'surfaceContainerLowest': scheme.surfaceContainerLowest,
        'surfaceContainerLow': scheme.surfaceContainerLow,
        'surfaceContainer': scheme.surfaceContainer,
        'surfaceContainerHigh': scheme.surfaceContainerHigh,
        'surfaceContainerHighest': scheme.surfaceContainerHighest,
        'scaffoldBackground': theme.scaffoldBackgroundColor,
      }.entries) {
        expect(_isWarm(entry.value), isTrue, reason: '${entry.key} should be warm');
        expect(
          entry.value.computeLuminance(),
          greaterThan(0.65),
          reason: '${entry.key} ${_hex(entry.value)} should be a light surface',
        );
        final argb = entry.value.toARGB32();
        expect((argb & 0xFF), greaterThan(180), reason: '${entry.key} should keep a warm white base');
      }
      // Sidebar is deeper cream; cards and workspace are distinct lighter layers.
      expect(scheme.surfaceContainer, isNot(scheme.surface));
      expect(
        scheme.surfaceContainer.computeLuminance(),
        lessThan(scheme.surface.computeLuminance()),
        reason: 'sidebar surface should sit a layer below the workspace',
      );
      expect(
        scheme.surfaceContainerLowest.computeLuminance(),
        greaterThan(scheme.surface.computeLuminance()),
        reason: 'cards and dialogs should sit above the workspace',
      );
      expect(tokens!.workspace, scheme.surface);
      expect(tokens.sidebar, scheme.surfaceContainer);
      expect(tokens.card, scheme.surfaceContainerLowest);
      expect(tokens.sidebar, isNot(tokens.workspace));
      expect(tokens.card, isNot(tokens.workspace));
      expect(tokens.unlockGradientTop, isNot(tokens.unlockGradientBottom));

      // Charcoal text carries the content; metadata uses the muted warm brown.
      expect(_isWarm(scheme.onSurface), isTrue);
      expect(scheme.onSurface.computeLuminance(), lessThan(0.05));
      expect(theme.iconTheme.color, scheme.onSurface);
      expect(theme.textTheme.bodyMedium?.color, scheme.onSurface);
      expect(theme.textTheme.titleLarge?.color, scheme.onSurface);
      expect(theme.textTheme.labelLarge?.color, scheme.onSurface);
      expect(theme.textTheme.bodySmall?.color, scheme.onSurfaceVariant);

      // Clear hierarchy: prominent page titles, stronger section headings, muted metadata.
      final text = theme.textTheme;
      expect(text.headlineSmall!.fontSize!, greaterThan(text.titleLarge!.fontSize!));
      expect(text.titleLarge!.fontSize!, greaterThan(text.bodyMedium!.fontSize!));
      expect(text.bodyMedium!.fontSize!, greaterThan(text.bodySmall!.fontSize!));
      expect(text.headlineSmall!.fontWeight, FontWeight.w700);
      expect(text.titleMedium!.fontWeight, FontWeight.w600);
      expect(text.labelLarge!.fontWeight, FontWeight.w600);

      // Soft gold accents with a darker gold for text on light surfaces.
      expect(_isGold(scheme.primary), isTrue);
      expect(scheme.primary.computeLuminance(), lessThan(0.35));
      expect(_isGold(scheme.primaryContainer), isTrue);
      expect(_isGold(scheme.secondaryContainer), isTrue);
      expect(_isGold(scheme.inversePrimary), isTrue);
      expect(_isWarm(scheme.outlineVariant), isTrue);
      expect(scheme.outlineVariant.computeLuminance(), greaterThan(0.5));
      expect(theme.listTileTheme.selectedColor, scheme.primary);
      expect(theme.listTileTheme.selectedTileColor, isNotNull);

      // Every text pairing meets contrast, including muted metadata and gold on light.
      for (final surface in [
        scheme.surface,
        scheme.surfaceContainerLow,
        scheme.surfaceContainerLowest,
        scheme.surfaceContainer,
      ]) {
        expect(
          _contrast(scheme.primary, surface),
          greaterThanOrEqualTo(4.5),
          reason: 'gold text on ${_hex(surface)}',
        );
        expect(
          _contrast(scheme.onSurfaceVariant, surface),
          greaterThanOrEqualTo(4.5),
          reason: 'muted text on ${_hex(surface)}',
        );
      }
      expect(_contrast(scheme.onPrimary, scheme.primary), greaterThanOrEqualTo(4.5));
      expect(_contrast(scheme.error, scheme.surface), greaterThanOrEqualTo(4.5));
      expect(_contrast(scheme.error, scheme.errorContainer), greaterThanOrEqualTo(4.5));
      expect(_contrast(scheme.onPrimaryContainer, scheme.primaryContainer), greaterThanOrEqualTo(4.5));
      expect(_contrast(scheme.onSecondaryContainer, scheme.secondaryContainer), greaterThanOrEqualTo(4.5));
      expect(_contrast(scheme.onTertiaryContainer, scheme.tertiaryContainer), greaterThanOrEqualTo(4.5));
      expect(_contrast(scheme.onErrorContainer, scheme.errorContainer), greaterThanOrEqualTo(4.5));
      expect(_contrast(scheme.onSurface, scheme.surface), greaterThanOrEqualTo(7.0));
      expect(_contrast(scheme.onSurface, scheme.surfaceContainerLowest), greaterThanOrEqualTo(7.0));
      expect(
        _contrast(scheme.primary, theme.listTileTheme.selectedTileColor!),
        greaterThanOrEqualTo(4.5),
        reason: 'selected rows keep readable gold text',
      );
      expect(_contrast(tokens.toastForeground, tokens.toastBackground), greaterThanOrEqualTo(4.5));
      expect(_contrast(tokens.toastAction, tokens.toastBackground), greaterThanOrEqualTo(4.5));
      expect(_contrast(tokens.tooltipForeground, tokens.tooltipBackground), greaterThanOrEqualTo(4.5));
      expect(_contrast(tokens.brandMarkForeground, tokens.brandMarkBackground), greaterThanOrEqualTo(4.5));
      expect(_contrast(tokens.badgeForeground, tokens.badgeBackground), greaterThanOrEqualTo(4.5));
      expect(_contrast(theme.chipTheme.secondaryLabelStyle!.color!, scheme.secondaryContainer), greaterThanOrEqualTo(4.5));
      expect(_contrast(theme.chipTheme.labelStyle!.color!, theme.chipTheme.backgroundColor!), greaterThanOrEqualTo(4.5));
      expect(_contrast(scheme.onPrimary, scheme.primary), greaterThanOrEqualTo(4.5));
    });

    test('light components share radii, borders and layered chrome', () {
      final theme = buildJidarTheme(Brightness.light);
      final scheme = theme.colorScheme;
      final tokens = theme.extension<JidarTokens>()!;

      BorderRadiusGeometry? radiusOf(ShapeBorder? shape) {
        if (shape is RoundedRectangleBorder) return shape.borderRadius;
        return null;
      }

      expect(radiusOf(theme.cardTheme.shape), BorderRadius.circular(jidarRadiusLg));
      expect(radiusOf(theme.dialogTheme.shape), BorderRadius.circular(jidarRadiusXl));
      expect(radiusOf(theme.popupMenuTheme.shape), BorderRadius.circular(jidarRadiusMd));
      expect((theme.inputDecorationTheme.border as OutlineInputBorder).borderRadius,
          BorderRadius.circular(jidarRadiusMd));
      expect(theme.filledButtonTheme.style!.shape?.resolve({}), RoundedRectangleBorder(borderRadius: BorderRadius.circular(jidarRadiusMd)));
      expect(theme.outlinedButtonTheme.style!.shape?.resolve({}), RoundedRectangleBorder(borderRadius: BorderRadius.circular(jidarRadiusMd)));
      expect(theme.dialogTheme.backgroundColor, tokens.card);
      expect(theme.popupMenuTheme.color, tokens.card);
      expect(theme.bottomSheetTheme.backgroundColor, tokens.card);
      expect(theme.snackBarTheme.backgroundColor, tokens.toastBackground);
      expect(theme.navigationBarTheme.backgroundColor, tokens.navBarBackground);
      expect(theme.listTileTheme.selectedColor, scheme.primary);
      expect(theme.cardTheme.shadowColor, tokens.cardShadow);
      expect((theme.cardTheme.shape as RoundedRectangleBorder).side.color, tokens.cardBorder);
      expect(theme.chipTheme.backgroundColor, tokens.card);
      expect(theme.chipTheme.selectedColor, scheme.secondaryContainer);
    });

    test('dark scheme keeps warm near-black surfaces and soft gold accents', () {
      final theme = buildJidarTheme(Brightness.dark);
      final scheme = theme.colorScheme;
      final tokens = theme.extension<JidarTokens>()!;

      for (final entry in _schemeRoles(scheme)) {
        expect(
          _isWarm(entry.value),
          isTrue,
          reason: '${entry.key} ${_hex(entry.value)} is not a warm colour',
        );
      }
      for (final entry in _themeColors(theme)) {
        final color = entry.value;
        if (color == null) continue;
        expect(
          _isWarm(color),
          isTrue,
          reason: '${entry.key} ${_hex(color)} is not a warm colour',
        );
      }

      for (final entry in {
        'surface': scheme.surface,
        'surfaceContainerLowest': scheme.surfaceContainerLowest,
        'surfaceContainerLow': scheme.surfaceContainerLow,
        'surfaceContainer': scheme.surfaceContainer,
        'surfaceContainerHigh': scheme.surfaceContainerHigh,
        'surfaceContainerHighest': scheme.surfaceContainerHighest,
      }.entries) {
        expect(_isWarm(entry.value), isTrue, reason: '${entry.key} should be warm dark');
        expect(
          entry.value.computeLuminance(),
          lessThan(0.06),
          reason: '${entry.key} ${_hex(entry.value)} should be near-black',
        );
      }
      expect(scheme.surface.computeLuminance(), lessThan(0.02));
      expect(tokens.sidebar, isNot(tokens.workspace));
      expect(tokens.card, isNot(tokens.workspace));
      expect(tokens.workspace, scheme.surface);
      expect(tokens.sidebar, scheme.surfaceContainer);
      expect(tokens.card, scheme.surfaceContainerLow);

      expect(_isGold(scheme.primary), isTrue);
      expect(scheme.primary.computeLuminance(), greaterThan(0.3));
      expect(_isGold(scheme.primaryContainer), isTrue);
      expect(_isGold(scheme.secondaryContainer), isTrue);
      expect(_isWarm(scheme.outlineVariant), isTrue);
      expect(theme.listTileTheme.selectedColor, scheme.primary);

      expect(_contrast(scheme.primary, scheme.surface), greaterThanOrEqualTo(4.5));
      expect(_contrast(scheme.primary, tokens.card), greaterThanOrEqualTo(4.5));
      expect(_contrast(scheme.onPrimary, scheme.primary), greaterThanOrEqualTo(4.5));
      expect(_contrast(scheme.onSurfaceVariant, scheme.surface), greaterThanOrEqualTo(4.5));
      expect(_contrast(scheme.onSurfaceVariant, tokens.card), greaterThanOrEqualTo(4.5));
      expect(_contrast(scheme.onSecondaryContainer, scheme.secondaryContainer), greaterThanOrEqualTo(4.5));
      expect(_contrast(scheme.onPrimaryContainer, scheme.primaryContainer), greaterThanOrEqualTo(4.5));
      expect(_contrast(scheme.error, scheme.surface), greaterThanOrEqualTo(4.5));
      expect(_contrast(scheme.error, scheme.errorContainer), greaterThanOrEqualTo(4.5));
      expect(_contrast(scheme.onSurface, scheme.surface), greaterThanOrEqualTo(7.0));
      expect(_contrast(tokens.toastForeground, tokens.toastBackground), greaterThanOrEqualTo(4.5));
      expect(_contrast(tokens.toastAction, tokens.toastBackground), greaterThanOrEqualTo(4.5));
      expect(_contrast(tokens.tooltipForeground, tokens.tooltipBackground), greaterThanOrEqualTo(4.5));
      expect(_contrast(tokens.brandMarkForeground, tokens.brandMarkBackground), greaterThanOrEqualTo(4.5));
      expect(_contrast(theme.chipTheme.secondaryLabelStyle!.color!, scheme.secondaryContainer), greaterThanOrEqualTo(4.5));
    });

    test('collection colours stay user data and their contrast helper works', () {
      expect(jidarColours, hasLength(8));
      expect(jidarColours.first, '#3F6B5C');
      for (final hex in jidarColours) {
        final background = jidarColour(hex);
        final foreground = onJidarColour(background);
        expect(foreground == jidarWhite || foreground == jidarBlack, isTrue);
        expect(
          _contrast(foreground, background),
          greaterThanOrEqualTo(4.5),
          reason: 'foreground for $hex should be readable',
        );
      }
      expect(jidarColour('not-a-colour'), jidarColour('#3F6B5C'));
    });
  });

  group('Appearance persistence', () {
    test('file store round-trips light, dark and system', () {
      final dir = Directory.systemTemp.createTempSync('jidar-appearance-store-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}${Platform.pathSeparator}appearance';
      final store = FileAppearanceStore(path);

      expect(store.load(), ThemeMode.system);
      for (final mode in [ThemeMode.dark, ThemeMode.light, ThemeMode.system]) {
        store.save(mode);
        expect(FileAppearanceStore(path).load(), mode);
      }
      File(path).writeAsStringSync('bogus');
      expect(store.load(), ThemeMode.system);
    });
  });

  group('Theme switching', () {
    Future<void> unlock(WidgetTester tester) async {
      await tester.enterText(find.byKey(const Key('unlock-passphrase')), 'correct-secret');
      await tester.tap(find.byKey(const Key('unlock-button')));
      await tester.pumpAndSettle();
    }

    Brightness brightnessAt(WidgetTester tester, Finder finder) =>
        Theme.of(tester.element(finder)).brightness;

    testWidgets('quick toggle flips light/dark and persists across lock and restart', (tester) async {
      final dir = Directory.systemTemp.createTempSync('jidar-theme-toggle-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final storePath = '${dir.path}${Platform.pathSeparator}appearance';
      final backend = FakeVaultBackend();
      await backend.createVault('vault', 'correct-secret');

      await tester.pumpWidget(JidarApp(
        backend: backend,
        vaultPath: 'vault',
        appearanceStore: FileAppearanceStore(storePath),
      ));
      await tester.pumpAndSettle();
      expect(brightnessAt(tester, find.byKey(const Key('unlock-passphrase'))), Brightness.light);

      await unlock(tester);
      expect(find.byType(VaultShell), findsOneWidget);
      expect(brightnessAt(tester, find.byType(VaultShell)), Brightness.light);
      expect(find.text('Switch to dark mode'), findsOneWidget);

      await tester.tap(find.byKey(const Key('quick-theme-toggle')));
      await tester.pumpAndSettle();
      expect(brightnessAt(tester, find.byType(VaultShell)), Brightness.dark);
      expect(find.text('Switch to light mode'), findsOneWidget);
      expect(File(storePath).readAsStringSync().trim(), 'dark');

      await tester.tap(find.byTooltip('Lock vault'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('unlock-passphrase')), findsOneWidget);
      expect(brightnessAt(tester, find.byKey(const Key('unlock-passphrase'))), Brightness.dark);

      // Simulate a restart with a fresh app, controller and store instance.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.pumpWidget(JidarApp(
        backend: backend,
        vaultPath: 'vault',
        appearanceStore: FileAppearanceStore(storePath),
      ));
      await tester.pumpAndSettle();
      expect(brightnessAt(tester, find.byKey(const Key('unlock-passphrase'))), Brightness.dark);

      await unlock(tester);
      expect(brightnessAt(tester, find.byType(VaultShell)), Brightness.dark);

      await tester.tap(find.byKey(const Key('quick-theme-toggle')));
      await tester.pumpAndSettle();
      expect(brightnessAt(tester, find.byType(VaultShell)), Brightness.light);
      expect(File(storePath).readAsStringSync().trim(), 'light');
    });

    testWidgets('settings appearance control switches light/dark/system and persists', (tester) async {
      final dir = Directory.systemTemp.createTempSync('jidar-theme-settings-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final storePath = '${dir.path}${Platform.pathSeparator}appearance';
      File(storePath).writeAsStringSync('dark');
      final backend = FakeVaultBackend();
      await backend.createVault('vault', 'correct-secret');

      await tester.pumpWidget(JidarApp(
        backend: backend,
        vaultPath: 'vault',
        appearanceStore: FileAppearanceStore(storePath),
      ));
      await tester.pumpAndSettle();
      // Stored dark mode applies to the lock screen before unlocking.
      expect(brightnessAt(tester, find.byKey(const Key('unlock-passphrase'))), Brightness.dark);

      await unlock(tester);
      await tester.ensureVisible(find.byKey(const Key('section-settings')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('section-settings')));
      await tester.pumpAndSettle();
      for (var i = 0; i < 20 && find.byKey(const Key('appearance-control')).evaluate().isEmpty; i++) {
        await tester.drag(find.byType(ListView).last, const Offset(0, -300));
        await tester.pumpAndSettle();
      }
      expect(find.byKey(const Key('appearance-control')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('appearance-control')));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Light'));
      await tester.pumpAndSettle();
      expect(brightnessAt(tester, find.byType(VaultShell)), Brightness.light);
      expect(File(storePath).readAsStringSync().trim(), 'light');

      await tester.tap(find.text('Dark'));
      await tester.pumpAndSettle();
      expect(brightnessAt(tester, find.byType(VaultShell)), Brightness.dark);
      expect(File(storePath).readAsStringSync().trim(), 'dark');

      await tester.tap(find.text('System'));
      await tester.pumpAndSettle();
      expect(brightnessAt(tester, find.byType(VaultShell)), Brightness.light);
      expect(File(storePath).readAsStringSync().trim(), 'system');
    });

    testWidgets('mobile more sheet offers a one-tap light/dark toggle', (tester) async {
      tester.view.physicalSize = const Size(420, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final backend = FakeVaultBackend();
      await backend.createVault('vault', 'correct-secret');
      await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
      await tester.pumpAndSettle();
      await unlock(tester);
      expect(brightnessAt(tester, find.byType(VaultShell)), Brightness.light);

      await tester.tap(find.byKey(const Key('mobile-more')));
      await tester.pumpAndSettle();
      for (var i = 0;
          i < 10 && find.byKey(const Key('mobile-theme-toggle')).evaluate().isEmpty;
          i++) {
        await tester.drag(find.byType(ListView).last, const Offset(0, -200));
        await tester.pumpAndSettle();
      }
      expect(find.byKey(const Key('mobile-theme-toggle')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('mobile-theme-toggle')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('mobile-theme-toggle')));
      await tester.pumpAndSettle();
      expect(brightnessAt(tester, find.byType(VaultShell)), Brightness.dark);
    });
  });
}
