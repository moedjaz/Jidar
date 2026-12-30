import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jidar/fake_backend.dart';
import 'package:jidar/main.dart';
import 'package:jidar/screens/vault_shell.dart';
import 'package:jidar/widgets/brand.dart';
import 'package:material_ui/material_ui.dart';

const _recoveryPhrase =
    'abandon ability able about above absent absorb abstract absurd academy access accident '
    'account accuse achieve acid acoustic acquire across act action actor actress adapt';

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

  testWidgets('unlock screen shows the warm brand mark and unlocks with the passphrase', (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');

    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();

    expect(find.byType(JidarBrandMark), findsOneWidget);
    expect(find.byType(JidarWordmark), findsOneWidget);
    expect(find.text('Unlock your vault'), findsOneWidget);
    expect(find.text('Jidar'), findsOneWidget);
    expect(find.text('Use recovery phrase'), findsOneWidget);
    expect(find.byKey(const Key('unlock-passphrase')), findsOneWidget);
    expect(find.byKey(const Key('unlock-button')), findsOneWidget);

    final field = find.byKey(const Key('unlock-passphrase'));
    expect(tester.widget<TextField>(field).obscureText, isTrue);
    await tester.tap(find.byTooltip('Show passphrase'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field).obscureText, isFalse);

    await tester.enterText(field, 'correct-secret');
    await tester.tap(find.byKey(const Key('unlock-button')));
    await tester.pumpAndSettle();

    expect(find.byType(VaultShell), findsOneWidget);
    expect(find.text('CUSTOM COLLECTIONS'), findsOneWidget);
  });

  testWidgets('wrong passphrase shows the inline error and keeps the vault locked', (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');

    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('unlock-passphrase')), 'not-the-passphrase');
    await tester.tap(find.byKey(const Key('unlock-button')));
    await tester.pumpAndSettle();

    expect(find.byType(VaultShell), findsNothing);
    expect(find.byKey(const Key('unlock-passphrase')), findsOneWidget);
    expect(find.byKey(const Key('unlock-error')), findsOneWidget);
    expect(find.text('Incorrect passphrase.'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('unlock-passphrase')), 'correct-secret');
    await tester.tap(find.byKey(const Key('unlock-button')));
    await tester.pumpAndSettle();

    expect(find.byType(VaultShell), findsOneWidget);
    expect(find.byKey(const Key('unlock-error')), findsNothing);
  });

  testWidgets('recovery entry toggles in, validates the phrase and unlocks', (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');

    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('toggle-recovery')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('unlock-recovery')), findsOneWidget);
    expect(find.byKey(const Key('unlock-passphrase')), findsNothing);
    expect(find.text('Enter your 24-word recovery phrase'), findsOneWidget);
    expect(find.text('Use passphrase instead'), findsOneWidget);

    await tester.tap(find.byKey(const Key('toggle-recovery')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('unlock-passphrase')), findsOneWidget);
    expect(find.byKey(const Key('unlock-recovery')), findsNothing);

    await tester.tap(find.byKey(const Key('toggle-recovery')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('unlock-recovery')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('unlock-recovery')), 'too short');
    await tester.tap(find.byKey(const Key('unlock-button')));
    await tester.pumpAndSettle();

    expect(find.byType(VaultShell), findsNothing);
    expect(find.byKey(const Key('unlock-error')), findsOneWidget);
    expect(find.text('That recovery phrase is not valid.'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('unlock-recovery')), _recoveryPhrase);
    await tester.tap(find.byKey(const Key('unlock-button')));
    await tester.pumpAndSettle();

    expect(find.byType(VaultShell), findsOneWidget);
    expect(find.text('CUSTOM COLLECTIONS'), findsOneWidget);
  });
}
