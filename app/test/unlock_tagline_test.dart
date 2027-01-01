import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jidar/appearance_store.dart';
import 'package:jidar/fake_backend.dart';
import 'package:jidar/main.dart';
import 'package:jidar/screens/unlock_screen.dart';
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

  Future<FakeVaultBackend> pumpUnlock(
    WidgetTester tester, {
    String? appearance,
  }) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    Directory? dir;
    FileAppearanceStore? store;
    if (appearance != null) {
      dir = Directory.systemTemp.createTempSync('jidar-tagline-');
      addTearDown(() => dir!.deleteSync(recursive: true));
      final path = '${dir.path}${Platform.pathSeparator}appearance';
      File(path).writeAsStringSync(appearance);
      store = FileAppearanceStore(path);
    }
    await tester.pumpWidget(JidarApp(
      backend: backend,
      vaultPath: 'vault',
      appearanceStore: store,
    ));
    await tester.pumpAndSettle();
    return backend;
  }

  testWidgets('unlock tagline renders and stays legible in light and dark themes', (tester) async {
    for (final entry in {
      Brightness.light: 'light',
      Brightness.dark: 'dark',
    }.entries) {
      await pumpUnlock(tester, appearance: entry.value);
      final context = tester.element(find.byKey(const Key('unlock-tagline-text')));
      final theme = Theme.of(context);
      final tokens = JidarTokens.of(context);
      expect(theme.brightness, entry.key);

      expect(find.byKey(const Key('unlock-tagline')), findsOneWidget);
      expect(find.text(unlockTagline), findsOneWidget);

      final text = tester.widget<Text>(find.byKey(const Key('unlock-tagline-text')));
      expect(text.style?.color, theme.colorScheme.primary);
      expect(
        _contrast(text.style!.color!, tokens.unlockPanel),
        greaterThanOrEqualTo(4.5),
        reason: 'tagline must stay readable on the unlock panel in ${entry.key.name} mode',
      );

      final taglineRect = tester.getRect(find.byKey(const Key('unlock-tagline')));
      final screenHeight = tester.view.physicalSize.height / tester.view.devicePixelRatio;
      expect(taglineRect.height, lessThan(80));
      expect(taglineRect.top, greaterThanOrEqualTo(0));
      expect(taglineRect.bottom, lessThan(screenHeight));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }
  });

  testWidgets('unlock tagline keeps passphrase controls on a small window', (tester) async {
    tester.view.physicalSize = const Size(360, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await pumpUnlock(tester);
    expect(tester.takeException(), isNull);

    final screenHeight = tester.view.physicalSize.height / tester.view.devicePixelRatio;
    expect(find.text(unlockTagline), findsOneWidget);

    final taglineRect = tester.getRect(find.byKey(const Key('unlock-tagline')));
    final fieldRect = tester.getRect(find.byKey(const Key('unlock-passphrase')));
    final buttonRect = tester.getRect(find.byKey(const Key('unlock-button')));
    final toggleRect = tester.getRect(find.byKey(const Key('toggle-recovery')));

    expect(taglineRect.height, lessThan(80));
    expect(taglineRect.top, greaterThanOrEqualTo(0));
    expect(fieldRect.bottom, lessThanOrEqualTo(screenHeight));
    expect(buttonRect.bottom, lessThanOrEqualTo(screenHeight));
    expect(toggleRect.bottom, lessThanOrEqualTo(screenHeight));
    expect(buttonRect.top, greaterThanOrEqualTo(fieldRect.bottom));

    await tester.enterText(find.byKey(const Key('unlock-passphrase')), 'correct-secret');
    await tester.tap(find.byKey(const Key('unlock-button')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(VaultShell), findsOneWidget);
  });
}
