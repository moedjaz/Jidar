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

  Future<VaultController> unlockController(
    WidgetTester tester,
    FakeVaultBackend backend,
  ) async {
    final controller = VaultController(backend: backend, vaultPath: 'vault');
    addTearDown(controller.dispose);
    await controller.init();
    expect(await controller.unlock('correct-secret'), isTrue);
    await tester.pumpWidget(MaterialApp(
      theme: buildJidarTheme(Brightness.light),
      home: VaultShell(controller: controller),
    ));
    await tester.pumpAndSettle();
    return controller;
  }

  Future<void> tapSidebar(WidgetTester tester, String key) async {
    final finder = find.byKey(Key(key));
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> openCustom(WidgetTester tester, String name) async {
    final finder = find.byKey(Key('collection-$name'));
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets('Documents, Photos and Videos import into one Default Storage collection',
      (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    final controller = await unlockController(tester, backend);
    final defaultCollection = controller.defaultCollection!;
    final backendHandle = await backend.unlock('vault', 'correct-secret');

    await tapSidebar(tester, 'section-documentFiles');
    expect(find.byKey(const Key('import-button')), findsOneWidget);
    await controller.importFile('lease.pdf', 'application/pdf', Uint8List.fromList([1, 2, 3]));
    await tester.pumpAndSettle();
    expect(find.text('lease.pdf'), findsOneWidget);
    expect(controller.files.length, 1);
    expect((await backend.listFiles(backendHandle, defaultCollection.id)).length, 1);

    await tapSidebar(tester, 'section-photos');
    expect(find.text('No photos yet.'), findsOneWidget);
    expect(find.text('lease.pdf'), findsNothing);
    await controller.importFile('holiday.jpg', 'image/jpeg', Uint8List.fromList([4, 5, 6]));
    await tester.pumpAndSettle();
    expect(find.text('holiday.jpg'), findsOneWidget);
    expect(find.text('lease.pdf'), findsNothing);
    expect(controller.files.length, 2);

    await tapSidebar(tester, 'section-videos');
    expect(find.text('No videos yet.'), findsOneWidget);
    await controller.importFile('clip.mp4', 'video/mp4', Uint8List.fromList([7, 8, 9]));
    await tester.pumpAndSettle();
    expect(find.text('clip.mp4'), findsOneWidget);
    expect(find.text('holiday.jpg'), findsNothing);
    expect(controller.files.length, 3);
    expect((await backend.listFiles(backendHandle, defaultCollection.id)).length, 3);

    // Each item is rendered only by the type view it belongs to.
    await tapSidebar(tester, 'section-documentFiles');
    expect(find.text('lease.pdf'), findsOneWidget);
    expect(find.text('holiday.jpg'), findsNothing);
    expect(find.text('clip.mp4'), findsNothing);
    await tapSidebar(tester, 'section-photos');
    expect(find.text('holiday.jpg'), findsOneWidget);
    expect(find.text('lease.pdf'), findsNothing);
    await tapSidebar(tester, 'section-videos');
    expect(find.text('clip.mp4'), findsOneWidget);
    expect(find.text('holiday.jpg'), findsNothing);
    expect((await backend.listFiles(backendHandle, defaultCollection.id)).length, 3);
  });

  testWidgets('each section works directly and favourites, recent and search stay consistent',
      (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    final controller = await unlockController(tester, backend);

    await tapSidebar(tester, 'section-notes');
    await tester.tap(find.byKey(const Key('new-note-button')));
    await tester.pumpAndSettle();
    final note = controller.notes.single;
    await controller.updateNote(note.id, 'Alpha note', 'hello from notes');
    await controller.toggleFavourite('note', note.id);
    await tester.pumpAndSettle();
    expect(find.text('Alpha note'), findsOneWidget);

    await tapSidebar(tester, 'section-documents');
    await controller.createDocument(
      category: 'passport',
      title: 'Passport',
      number: 'P1',
      issueDate: 0,
      expiry: 0,
      notes: '',
      customFields: const [],
    );
    await tester.pumpAndSettle();
    expect(find.text('Passport'), findsOneWidget);

    await tapSidebar(tester, 'section-secrets');
    await controller.createSecret(
      kind: 'password',
      title: 'Library login',
      username: 'student',
      value: 'secret-value',
      url: 'https://library.example',
      notes: '',
      expiry: 0,
    );
    await tester.pumpAndSettle();
    expect(find.text('Library login'), findsOneWidget);
    expect(find.text('secret-value'), findsNothing);

    await tapSidebar(tester, 'section-links');
    await tester.tap(find.byKey(const Key('add-link-button')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('link-url')), 'https://example.com/guide');
    await tester.tap(find.byKey(const Key('link-save')));
    await tester.pumpAndSettle();
    expect(find.text('example.com'), findsOneWidget);

    await tapSidebar(tester, 'section-everything');
    expect(find.text('Alpha note'), findsOneWidget);
    expect(find.text('Passport'), findsOneWidget);
    expect(find.text('Library login'), findsOneWidget);
    expect(find.text('example.com'), findsOneWidget);

    await tapSidebar(tester, 'section-favourites');
    expect(find.text('Alpha note'), findsOneWidget);

    await tapSidebar(tester, 'section-recent');
    expect(find.text('Alpha note'), findsOneWidget);
    expect(find.text('Passport'), findsOneWidget);
    expect(find.text('Library login'), findsOneWidget);
    expect(find.text('example.com'), findsOneWidget);

    await tapSidebar(tester, 'section-search');
    await tester.enterText(find.byKey(const Key('search-field')), 'Alpha');
    await tester.pumpAndSettle();
    expect(find.text('Alpha note'), findsOneWidget);
    expect(find.text('Passport'), findsNothing);
  });

  testWidgets('moving and deleting items updates views without duplicating or leaking',
      (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    final controller = await unlockController(tester, backend);
    final defaultCollection = controller.defaultCollection!;
    final finance = controller.customCollections.firstWhere((c) => c.name == 'Finance');

    // Notes: create in Default Storage and move it to a custom collection.
    await tapSidebar(tester, 'section-notes');
    await tester.tap(find.byKey(const Key('new-note-button')));
    await tester.pumpAndSettle();
    await controller.updateNote(controller.notes.single.id, 'Move me', 'body');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('note-menu-Move me')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move to collection…'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('move-to-Finance')));
    await tester.pumpAndSettle();
    expect(controller.notes, isEmpty);
    expect(find.text('No notes yet.'), findsOneWidget);

    await openCustom(tester, 'Finance');
    expect(find.text('Move me'), findsOneWidget);
    await tester.tap(find.byKey(const Key('note-menu-Move me')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move to collection…'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('move-to-default')));
    await tester.pumpAndSettle();
    expect(find.text('Move me'), findsNothing);
    await tapSidebar(tester, 'section-notes');
    expect(find.text('Move me'), findsOneWidget);

    // Photos: import into Default Storage, move to Work and back.
    await tapSidebar(tester, 'section-photos');
    await controller.importFile('beach.jpg', 'image/jpeg', Uint8List.fromList([1, 2, 3]));
    await tester.pumpAndSettle();
    expect(find.text('beach.jpg'), findsOneWidget);
    await tester.tap(find.byKey(const Key('file-menu-beach.jpg')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move to collection…'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('move-to-Work')));
    await tester.pumpAndSettle();
    expect(find.text('beach.jpg'), findsNothing);
    expect(find.text('No photos yet.'), findsOneWidget);
    await openCustom(tester, 'Work');
    expect(find.text('beach.jpg'), findsOneWidget);
    await tester.tap(find.byKey(const Key('file-menu-beach.jpg')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move to collection…'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('move-to-default')));
    await tester.pumpAndSettle();
    expect(find.text('beach.jpg'), findsNothing);
    await tapSidebar(tester, 'section-photos');
    expect(find.text('beach.jpg'), findsOneWidget);

    // A document owns its attached images: they leave Files while attached,
    // and deleting one affects only that image.
    await openCustom(tester, 'Finance');
    await controller.createNote();
    await controller.updateNote(controller.notes.single.id, 'Finance note', 'custom body');
    await tester.pumpAndSettle();
    await tapSidebar(tester, 'section-notes');
    await controller.createNote();
    final keepNote = controller.notes.firstWhere((n) => n.title == 'Untitled note');
    await controller.updateNote(keepNote.id, 'Keep note', 'default body');
    await tester.pumpAndSettle();
    await tapSidebar(tester, 'section-documents');
    await controller.createDocument(
      category: 'id_card',
      title: 'Student card',
      number: 'S-1',
      issueDate: 0,
      expiry: 0,
      notes: '',
      customFields: const [],
    );
    await tester.pumpAndSettle();
    final doc = controller.documents.single;
    await tapSidebar(tester, 'section-photos');
    await controller.importFile('scan.jpg', 'image/jpeg', Uint8List.fromList([4, 5, 6]));
    await tester.pumpAndSettle();
    final photo = controller.files.firstWhere((f) => f.name == 'scan.jpg');
    await controller.attachDocumentFile(doc.id, photo.id);
    await tester.pumpAndSettle();
    expect(controller.documents.single.fileIds, [photo.id]);
    expect(controller.documents.single.attachments.single.id, photo.id);
    expect(controller.files.any((f) => f.id == photo.id), isFalse);
    expect(find.text('scan.jpg'), findsNothing);
    await controller.deleteFile(photo.id);
    await tester.pumpAndSettle();
    expect(controller.documents.single.attachments, isEmpty);
    expect(controller.files.any((f) => f.id == photo.id), isFalse);
    expect(controller.documents.single.title, 'Student card');

    await tapSidebar(tester, 'section-notes');
    expect(find.text('Keep note'), findsOneWidget);
    await tapSidebar(tester, 'section-documents');
    expect(find.text('Student card'), findsOneWidget);
    await tapSidebar(tester, 'section-deleted');
    expect(find.text('scan.jpg'), findsOneWidget);

    // Editing the default note does not leak into the custom collection note.
    await tapSidebar(tester, 'section-notes');
    final defaultNote = controller.notes.firstWhere((n) => n.title == 'Keep note');
    await controller.updateNote(defaultNote.id, 'Keep note edited', 'edited body');
    await tester.pumpAndSettle();
    await openCustom(tester, 'Finance');
    expect(find.text('Finance note'), findsOneWidget);
    expect(find.text('Keep note edited'), findsNothing);
    expect(controller.defaultCollection?.id, defaultCollection.id);
    expect(finance.id, isNot(defaultCollection.id));
  });
}
