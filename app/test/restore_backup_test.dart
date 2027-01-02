import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jidar/fake_backend.dart';
import 'package:jidar/main.dart';
import 'package:jidar/models.dart';
import 'package:material_ui/material_ui.dart';

const _recoveryWords =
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

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> openSettings(WidgetTester tester) async {
    await tapVisible(tester, find.byKey(const Key('section-settings')));
    for (var i = 0;
        i < 12 && find.byKey(const Key('restore-backup')).evaluate().isEmpty;
        i++) {
      await tester.drag(find.byType(ListView).last, const Offset(0, -300));
      await tester.pumpAndSettle();
    }
    await tapVisible(tester, find.byKey(const Key('restore-backup')));
  }

  Future<void> submitSecret(WidgetTester tester, String secret) async {
    await tester.enterText(find.byKey(const Key('secret-field')), secret);
    await tester.tap(find.byKey(const Key('secret-submit')));
    await tester.pumpAndSettle();
  }

  Future<void> unlockUi(WidgetTester tester, String passphrase) async {
    await tester.ensureVisible(find.byKey(const Key('unlock-passphrase')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('unlock-passphrase')), passphrase);
    await tester.ensureVisible(find.byKey(const Key('unlock-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('unlock-button')));
    await tester.pumpAndSettle();
  }

  Future<FakeVaultBackend> seedVaultWithBackup(
    String vaultPath,
    String backupPath, {
    FakeVaultBackend? backend,
  }) async {
    final target = backend ?? FakeVaultBackend();
    await target.createVault(vaultPath, 'backup-pass');
    final handle = await target.unlock(vaultPath, 'backup-pass');
    final collection = await target.createCollection(
      handle,
      'From backup',
      'book',
      '#3F6B5C',
      0,
    );
    await target.createNote(handle, collection.id, 'Kept note', 'Backup body');
    await target.createBackup(handle, backupPath);
    await target.changePassphrase(handle, 'backup-pass', 'current-pass');
    await target.createCollection(handle, 'Current only', 'archive', '#111111', 1);
    await target.lock(handle);
    return target;
  }

  testWidgets('restore from backup verifies, confirms, swaps in place and shows the unlock notice',
      (tester) async {
    const vaultPath = 'vault-restore-success';
    const backupPath = 'C:/tmp/jidar-restore-success.jbkp';
    final backend = await seedVaultWithBackup(vaultPath, backupPath);

    await tester.pumpWidget(JidarApp(
      backend: backend,
      vaultPath: vaultPath,
      backupPicker: () async => XFile(backupPath),
    ));
    await tester.pumpAndSettle();
    await unlockUi(tester, 'current-pass');
    expect(find.text('CUSTOM COLLECTIONS'), findsOneWidget);

    await openSettings(tester);
    await submitSecret(tester, 'backup-pass');
    expect(find.text('Replace the current vault?'), findsOneWidget);

    await tester.tap(find.byKey(const Key('confirm-restore-backup')));
    await tester.pumpAndSettle();

    expect(find.text('Unlock your vault'), findsOneWidget);
    expect(find.byKey(const Key('restore-notice')), findsOneWidget);
    expect(find.text('Restored — unlock with the passphrase from the backup'), findsOneWidget);
    final safetyCopy = tester
        .widget<SelectableText>(find.byKey(const Key('restore-safety-copy')))
        .data!;
    expect(safetyCopy, startsWith(vaultPath));
    expect(safetyCopy, contains('.pre-restore-'));

    // The old active passphrase no longer opens the restored vault.
    await unlockUi(tester, 'current-pass');
    expect(find.text('Incorrect passphrase.'), findsOneWidget);

    // The backup passphrase opens the restored vault with the backup's content.
    await unlockUi(tester, 'backup-pass');
    expect(find.text('CUSTOM COLLECTIONS'), findsOneWidget);
    final activeHandle = await backend.unlock(vaultPath, 'backup-pass');
    final activeCollections = await backend.listCollections(activeHandle);
    final fromBackup = activeCollections.firstWhere((c) => c.name == 'From backup');
    expect(activeCollections.any((c) => c.name == 'Current only'), isFalse);
    final restoredNotes = await backend.listNotes(activeHandle, fromBackup.id);
    expect(restoredNotes.single.title, 'Kept note');
    await backend.lock(activeHandle);

    // The safety copy still opens with the previous passphrase and data.
    final safetyHandle = await backend.unlock(safetyCopy, 'current-pass');
    final safetyCollections = await backend.listCollections(safetyHandle);
    expect(safetyCollections.any((c) => c.name == 'Current only'), isTrue);
    await backend.lock(safetyHandle);
  });

  testWidgets('restore rejects a wrong backup passphrase and cancellation keeps the vault',
      (tester) async {
    const vaultPath = 'vault-restore-wrong';
    const backupPath = 'C:/tmp/jidar-restore-wrong.jbkp';
    final backend = await seedVaultWithBackup(vaultPath, backupPath);

    await tester.pumpWidget(JidarApp(
      backend: backend,
      vaultPath: vaultPath,
      backupPicker: () async => XFile(backupPath),
    ));
    await tester.pumpAndSettle();
    await unlockUi(tester, 'current-pass');

    await openSettings(tester);
    await submitSecret(tester, 'wrong-pass');
    expect(find.text('Replace the current vault?'), findsNothing);
    expect(find.textContaining('Backup verification failed'), findsOneWidget);
    expect(find.byKey(const Key('section-settings')), findsOneWidget);

    // With the right passphrase the confirmation dialog appears; Cancel leaves
    // the active vault and its passphrase untouched.
    await openSettings(tester);
    await submitSecret(tester, 'backup-pass');
    expect(find.text('Replace the current vault?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('cancel-restore-backup')));
    await tester.pumpAndSettle();
    expect(find.text('CUSTOM COLLECTIONS'), findsOneWidget);
    expect(find.byKey(const Key('collection-Current only')), findsOneWidget);

    final handle = await backend.unlock(vaultPath, 'current-pass');
    final collections = await backend.listCollections(handle);
    expect(collections.any((c) => c.name == 'Current only'), isTrue);
    await backend.lock(handle);
  });

  testWidgets('restore shows a failure and keeps the session when the swap fails', (tester) async {
    const vaultPath = 'vault-restore-error';
    const backupPath = 'C:/tmp/jidar-restore-error.jbkp';
    final backend = await seedVaultWithBackup(
      vaultPath,
      backupPath,
      backend: _FailingRestoreBackend(),
    );

    await tester.pumpWidget(JidarApp(
      backend: backend,
      vaultPath: vaultPath,
      backupPicker: () async => XFile(backupPath),
    ));
    await tester.pumpAndSettle();
    await unlockUi(tester, 'current-pass');

    await openSettings(tester);
    await submitSecret(tester, 'backup-pass');
    expect(find.text('Replace the current vault?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('confirm-restore-backup')));
    await tester.pumpAndSettle();

    expect(find.textContaining('Restore failed'), findsOneWidget);
    expect(find.byKey(const Key('section-settings')), findsOneWidget);
    expect(find.byKey(const Key('collection-Current only')), findsOneWidget);
  });

  testWidgets('restore with recovery phrase verifies and swaps in place', (tester) async {
    const vaultPath = 'vault-restore-recovery';
    const backupPath = 'C:/tmp/jidar-restore-recovery.jbkp';
    final backend = FakeVaultBackend();
    await backend.createVault(vaultPath, 'backup-pass');
    final handle = await backend.unlock(vaultPath, 'backup-pass');
    await backend.createBackup(handle, backupPath);
    await backend.changePassphrase(handle, 'backup-pass', 'current-pass');
    await backend.lock(handle);

    await tester.pumpWidget(JidarApp(
      backend: backend,
      vaultPath: vaultPath,
      backupPicker: () async => XFile(backupPath),
    ));
    await tester.pumpAndSettle();
    await unlockUi(tester, 'current-pass');
    await openSettings(tester);

    await tester.enterText(find.byKey(const Key('secret-field')), _recoveryWords);
    await tester.tap(find.byKey(const Key('use-recovery-checkbox')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('secret-submit')));
    await tester.pumpAndSettle();
    expect(find.text('Replace the current vault?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('confirm-restore-backup')));
    await tester.pumpAndSettle();

    expect(find.text('Restored — unlock with the passphrase from the backup'), findsOneWidget);
    await unlockUi(tester, 'backup-pass');
    expect(find.text('CUSTOM COLLECTIONS'), findsOneWidget);
  });
}

class _FailingRestoreBackend extends FakeVaultBackend {
  @override
  Future<RestoreResult> restoreBackupInPlace(
    int handle,
    String vaultPath,
    String path,
    String passphrase,
  ) async {
    throw StateError('disk full');
  }
}
