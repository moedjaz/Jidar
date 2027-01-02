import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jidar/fake_backend.dart';
import 'package:jidar/screens/vault_shell.dart';
import 'package:jidar/state/vault_controller.dart';
import 'package:jidar/theme.dart';
import 'package:material_ui/material_ui.dart';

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

  Future<VaultController> pumpShell(
    WidgetTester tester,
    FakeVaultBackend backend, {
    ExportLocationPicker? exportPicker,
    VaultController? controller,
  }) async {
    final c = controller ?? VaultController(backend: backend, vaultPath: 'vault');
    if (controller == null) addTearDown(c.dispose);
    if (!c.unlocked) {
      await c.init();
      expect(await c.unlock('correct-secret'), isTrue);
    }
    await tester.pumpWidget(MaterialApp(
      theme: buildJidarTheme(Brightness.light),
      home: VaultShell(
        controller: c,
        exportLocationPicker: exportPicker,
        thumbnailGenerator: (file, source) async => null,
      ),
    ));
    await tester.pumpAndSettle();
    return c;
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    final finder = find.byKey(Key(key));
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> chooseFileAction(WidgetTester tester, String fileName, String label) async {
    await tester.tap(find.byKey(Key('file-menu-$fileName')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  Future<void> renameWithPrompt(WidgetTester tester, String newName) async {
    await tester.enterText(find.byKey(const Key('prompt-text-field')), newName);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
  }

  testWidgets('every file operation works from Documents, Photos and Videos in list view',
      (tester) async {
    tester.view.physicalSize = const Size(1400, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    String? exportedName;
    String? exportedPath;
    final controller = await pumpShell(
      tester,
      backend,
      exportPicker: (suggested) async {
        exportedName = suggested;
        exportedPath = 'jidar-export/$suggested';
        return exportedPath;
      },
    );
    final seedHandle = await backend.unlock('vault', 'correct-secret');
    final defaultCollection = controller.defaultCollection!;
    await controller.createFolder('Taxes');
    await tester.pumpAndSettle();

    final seeds = <String, (List<int>, String)>{
      'section-documentFiles': ([1, 2, 3], 'lease.pdf'),
      'section-photos': ([4, 5, 6], 'holiday.jpg'),
      'section-videos': ([7, 8, 9], 'clip.mp4'),
    };
    for (final entry in seeds.entries) {
      final bytes = entry.value.$1;
      final name = entry.value.$2;
      final mime = switch (entry.key) {
        'section-documentFiles' => 'application/pdf',
        'section-photos' => 'image/jpeg',
        _ => 'video/mp4',
      };
      await controller.importFile(name, mime, Uint8List.fromList(bytes));
    }
    await tester.pumpAndSettle();

    for (final entry in seeds.entries) {
      final section = entry.key;
      final originalName = entry.value.$2;
      final bytes = entry.value.$1;
      final renamed = 'renamed-$originalName';

      await tapKey(tester, section);
      expect(find.text(originalName), findsOneWidget, reason: 'visible in $section');

      // Rename.
      await chooseFileAction(tester, originalName, 'Rename');
      await renameWithPrompt(tester, renamed);
      expect(find.text(renamed), findsOneWidget, reason: 'renamed in $section');
      expect(find.text(originalName), findsNothing);
      final file = controller.files.singleWhere((f) => f.name == renamed);
      expect((await backend.listFiles(seedHandle, defaultCollection.id)).any((f) => f.id == file.id), isTrue);

      // Favourite.
      await chooseFileAction(tester, renamed, 'Toggle favourite');
      expect(await controller.isFavourite('file', file.id), isTrue, reason: 'favourite in $section');

      // Move to a folder.
      await chooseFileAction(tester, renamed, 'Move to folder…');
      await tester.tap(find.descendant(of: find.byType(SimpleDialog), matching: find.text('Taxes')));
      await tester.pumpAndSettle();
      expect(
        controller.files.singleWhere((f) => f.id == file.id).folderId,
        isNotEmpty,
        reason: 'folder move in $section',
      );

      // Move to another collection and back.
      await chooseFileAction(tester, renamed, 'Move to collection…');
      await tapKey(tester, 'move-to-Work');
      expect(find.text(renamed), findsNothing, reason: 'moved out of $section');
      expect(controller.files.any((f) => f.id == file.id), isFalse);
      await tapKey(tester, 'collection-Work');
      expect(find.text(renamed), findsOneWidget, reason: 'visible in Work from $section');
      await chooseFileAction(tester, renamed, 'Move to collection…');
      await tapKey(tester, 'move-to-default');
      await tapKey(tester, section);
      expect(find.text(renamed), findsOneWidget, reason: 'moved back to $section');

      // Export.
      await chooseFileAction(tester, renamed, 'Export');
      expect(exportedName, renamed);
      expect(backend.exportedFiles[exportedPath], bytes, reason: 'export bytes from $section');

      // Delete, restore from Trash and verify the type view shows it again.
      await chooseFileAction(tester, renamed, 'Delete');
      expect(find.text(renamed), findsNothing, reason: 'deleted from $section');
      expect(controller.files.any((f) => f.id == file.id), isFalse);
      await tapKey(tester, 'section-deleted');
      expect(find.text(renamed), findsOneWidget, reason: 'in Trash from $section');
      await tapKey(tester, 'restore-file-${file.id}');
      await tapKey(tester, section);
      expect(find.text(renamed), findsOneWidget, reason: 'restored into $section');

      // Delete again and purge permanently.
      await chooseFileAction(tester, renamed, 'Delete');
      await tapKey(tester, 'section-deleted');
      await tapKey(tester, 'purge-file-${file.id}');
      expect(find.text(renamed), findsNothing, reason: 'purged from Trash');
      expect(controller.deletedFiles.any((f) => f.id == file.id), isFalse);
      await tapKey(tester, section);
      expect(find.text(renamed), findsNothing, reason: 'purged from $section');
      final all = await backend.listFiles(seedHandle, defaultCollection.id, includeDeleted: true);
      expect(all.any((f) => f.id == file.id), isFalse);
    }
    await backend.lock(seedHandle);
  });

  testWidgets('grid cards expose the same file actions in every sub-section', (tester) async {
    tester.view.physicalSize = const Size(1400, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    final controller = await pumpShell(tester, backend);
    await controller.importFile('lease.pdf', 'application/pdf', Uint8List.fromList([1]));
    await controller.importFile('holiday.jpg', 'image/jpeg', Uint8List.fromList([2]));
    await controller.importFile('clip.mp4', 'video/mp4', Uint8List.fromList([3]));
    await tester.pumpAndSettle();

    for (final entry in {
      'section-documentFiles': 'lease.pdf',
      'section-photos': 'holiday.jpg',
      'section-videos': 'clip.mp4',
    }.entries) {
      await tapKey(tester, entry.key);
      await tapKey(tester, 'view-toggle');
      expect(find.byKey(const Key('file-grid')), findsOneWidget);
      final id = controller.files.singleWhere((f) => f.name == entry.value).id;
      expect(find.byKey(Key('file-card-$id')), findsOneWidget);
      expect(find.byKey(Key('file-menu-${entry.value}')), findsOneWidget);

      // A grid card can rename, favourite and delete the same file.
      final renamed = 'grid-${entry.value}';
      await chooseFileAction(tester, entry.value, 'Rename');
      await renameWithPrompt(tester, renamed);
      expect(find.text(renamed), findsOneWidget, reason: 'grid rename in ${entry.key}');
      await chooseFileAction(tester, renamed, 'Toggle favourite');
      expect(await controller.isFavourite('file', id), isTrue, reason: 'grid favourite in ${entry.key}');
      await chooseFileAction(tester, renamed, 'Delete');
      expect(find.text(renamed), findsNothing, reason: 'grid delete in ${entry.key}');
      expect(controller.deletedFiles.any((f) => f.id == id), isTrue);
      await tapKey(tester, 'section-deleted');
      await tapKey(tester, 'restore-file-$id');
      await tapKey(tester, entry.key);
      // Restore to list view before the next section.
      await tapKey(tester, 'view-toggle');
      expect(find.text(renamed), findsOneWidget);
    }
  });

  testWidgets('section changes stay consistent, clear stale folder filters and persist after reopen',
      (tester) async {
    tester.view.physicalSize = const Size(1400, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    final controller = await pumpShell(tester, backend);
    await controller.importFile('lease.pdf', 'application/pdf', Uint8List.fromList([1]));
    await controller.importFile('holiday.jpg', 'image/jpeg', Uint8List.fromList([2]));
    await controller.importFile('clip.mp4', 'video/mp4', Uint8List.fromList([3]));
    await controller.createFolder('Taxes');
    await tester.pumpAndSettle();

    // Documents: rename and select a folder filter.
    await tapKey(tester, 'section-documentFiles');
    await chooseFileAction(tester, 'lease.pdf', 'Rename');
    await renameWithPrompt(tester, 'lease-2027.pdf');
    expect(find.text('lease-2027.pdf'), findsOneWidget);
    await tester.tap(find.text('Taxes'));
    await tester.pumpAndSettle();
    expect(find.text('lease-2027.pdf'), findsNothing);

    // Photos: move the photo to Finance.
    await tapKey(tester, 'section-photos');
    await chooseFileAction(tester, 'holiday.jpg', 'Move to collection…');
    await tapKey(tester, 'move-to-Finance');
    expect(find.text('holiday.jpg'), findsNothing);
    expect(find.text('No photos yet.'), findsOneWidget);

    // Videos: delete the clip.
    await tapKey(tester, 'section-videos');
    await chooseFileAction(tester, 'clip.mp4', 'Delete');
    expect(find.text('clip.mp4'), findsNothing);

    // Returning to Documents cleared the folder filter and shows the renamed file.
    await tapKey(tester, 'section-documentFiles');
    expect(find.text('lease-2027.pdf'), findsOneWidget);
    expect(find.text('holiday.jpg'), findsNothing);

    // Filter is cleared after switching away and back.
    await tester.tap(find.text('Taxes'));
    await tester.pumpAndSettle();
    expect(find.text('lease-2027.pdf'), findsNothing);
    await tapKey(tester, 'section-photos');
    await tapKey(tester, 'section-documentFiles');
    expect(find.text('lease-2027.pdf'), findsOneWidget);

    // Reopen the vault with a brand new controller over the same persistent store.
    await controller.lock();
    final reopened = VaultController(backend: backend, vaultPath: 'vault');
    addTearDown(reopened.dispose);
    await pumpShell(tester, backend, controller: reopened);

    await tapKey(tester, 'section-documentFiles');
    expect(find.text('lease-2027.pdf'), findsOneWidget, reason: 'rename persisted');
    expect(find.text('lease.pdf'), findsNothing);

    await tapKey(tester, 'section-photos');
    expect(find.text('holiday.jpg'), findsNothing, reason: 'move persisted out of Photos');
    await tapKey(tester, 'collection-Finance');
    expect(find.text('holiday.jpg'), findsOneWidget, reason: 'move persisted into Finance');

    await tapKey(tester, 'section-videos');
    expect(find.text('clip.mp4'), findsNothing, reason: 'delete persisted out of Videos');
    await tapKey(tester, 'section-deleted');
    expect(find.text('clip.mp4'), findsOneWidget, reason: 'deleted file persisted in Trash');
  });
}
