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

bool _isNeutral(Color color) {
  final argb = color.toARGB32();
  final r = (argb >> 16) & 0xFF;
  final g = (argb >> 8) & 0xFF;
  final b = argb & 0xFF;
  return r == g && g == b;
}

bool _isGold(Color color) {
  if (_isNeutral(color)) return false;
  final hsv = HSVColor.fromColor(color);
  final argb = color.toARGB32();
  final r = (argb >> 16) & 0xFF;
  final g = (argb >> 8) & 0xFF;
  final b = argb & 0xFF;
  return hsv.hue >= 35 &&
      hsv.hue <= 55 &&
      hsv.saturation > 0.05 &&
      r >= g &&
      g >= b;
}

bool _isPaletteColor(Color color) {
  if (color.a == 0) return true;
  return _isNeutral(color) || _isGold(color);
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
    MapEntry('textTheme.bodyMedium', theme.textTheme.bodyMedium?.color),
    MapEntry('textTheme.labelLarge', theme.textTheme.labelLarge?.color),
    MapEntry('textTheme.titleLarge', theme.textTheme.titleLarge?.color),
    MapEntry('cardTheme.color', theme.cardTheme.color),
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
    test('light scheme uses only white, gold and black', () {
      final theme = buildJidarTheme(Brightness.light);
      final scheme = theme.colorScheme;

      for (final entry in _schemeRoles(scheme)) {
        expect(
          _isPaletteColor(entry.value),
          isTrue,
          reason: '${entry.key} ${_hex(entry.value)} is not white, gold or black',
        );
      }
      for (final entry in _themeColors(theme)) {
        final color = entry.value;
        if (color == null) continue;
        expect(
          _isPaletteColor(color),
          isTrue,
          reason: '${entry.key} ${_hex(color)} is not white, gold or black',
        );
      }

      // Backgrounds and surfaces are white or near-white neutral.
      for (final color in [
        scheme.surface,
        scheme.surfaceContainerLowest,
        scheme.surfaceContainerLow,
        scheme.surfaceContainer,
        scheme.surfaceContainerHigh,
        scheme.surfaceContainerHighest,
        theme.scaffoldBackgroundColor,
      ]) {
        expect(_isNeutral(color), isTrue, reason: 'surface ${_hex(color)} should be neutral white');
        expect(color.computeLuminance(), greaterThan(0.75), reason: 'surface ${_hex(color)} should be near-white');
      }
      expect(scheme.onSurface, jidarBlack);
      expect(theme.iconTheme.color, jidarBlack);
      expect(theme.textTheme.bodyMedium?.color, jidarBlack);
      expect(theme.textTheme.titleLarge?.color, jidarBlack);
      expect(theme.textTheme.labelLarge?.color, jidarBlack);

      // Gold carries the accents, including selected states, chips and dividers.
      expect(_isGold(scheme.primary), isTrue);
      expect(_isGold(scheme.secondaryContainer), isTrue);
      expect(_isGold(scheme.primaryContainer), isTrue);
      expect(_isGold(scheme.outlineVariant), isTrue);
      expect(_isGold(theme.dividerTheme.color!), isTrue);
      expect(_isGold(theme.chipTheme.selectedColor!), isTrue);
      expect(theme.listTileTheme.selectedColor, scheme.primary);

      // Gold text on white meets 4.5:1 and gold fills carry black text.
      expect(_contrast(scheme.primary, jidarWhite), greaterThanOrEqualTo(4.5));
      expect(_contrast(scheme.primary, scheme.surface), greaterThanOrEqualTo(4.5));
      expect(_contrast(scheme.primary, scheme.surfaceContainerLow), greaterThanOrEqualTo(4.5));
      expect(_contrast(scheme.onPrimary, scheme.primary), greaterThanOrEqualTo(4.5));
      expect(_contrast(scheme.error, scheme.surface), greaterThanOrEqualTo(4.5));
      expect(_contrast(scheme.onSurfaceVariant, scheme.surface), greaterThanOrEqualTo(4.5));
      expect(_contrast(scheme.onSecondaryContainer, scheme.secondaryContainer), greaterThanOrEqualTo(4.5));
      expect(_contrast(scheme.onSurface, scheme.surface), greaterThanOrEqualTo(7.0));
    });

    test('dark scheme keeps black surfaces and shares the gold accent', () {
      final theme = buildJidarTheme(Brightness.dark);
      final scheme = theme.colorScheme;

      for (final entry in _schemeRoles(scheme)) {
        expect(
          _isPaletteColor(entry.value),
          isTrue,
          reason: '${entry.key} ${_hex(entry.value)} is not white, gold or black',
        );
      }
      for (final entry in _themeColors(theme)) {
        final color = entry.value;
        if (color == null) continue;
        expect(
          _isPaletteColor(color),
          isTrue,
          reason: '${entry.key} ${_hex(color)} is not white, gold or black',
        );
      }

      expect(scheme.primary, jidarGold);
      expect(_isGold(scheme.outlineVariant), isTrue);
      expect(_isGold(theme.dividerTheme.color!), isTrue);
      expect(scheme.onSurface, jidarWhite);
      expect(theme.iconTheme.color, jidarWhite);
      expect(theme.textTheme.bodyMedium?.color, jidarWhite);

      for (final color in [
        scheme.surface,
        scheme.surfaceContainerLowest,
        scheme.surfaceContainerLow,
        scheme.surfaceContainer,
        scheme.surfaceContainerHigh,
        scheme.surfaceContainerHighest,
      ]) {
        expect(_isNeutral(color), isTrue, reason: 'dark surface ${_hex(color)} should be neutral');
        expect(color.computeLuminance(), lessThan(0.06), reason: 'dark surface ${_hex(color)} should be near-black');
      }
      expect(scheme.surface.computeLuminance(), lessThan(0.01));
      expect(_contrast(scheme.primary, scheme.surface), greaterThanOrEqualTo(4.5));
      expect(_contrast(scheme.onPrimary, scheme.primary), greaterThanOrEqualTo(4.5));
      expect(_contrast(scheme.onSurfaceVariant, scheme.surface), greaterThanOrEqualTo(4.5));
      expect(_contrast(scheme.onSecondaryContainer, scheme.secondaryContainer), greaterThanOrEqualTo(4.5));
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
