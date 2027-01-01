import 'dart:convert';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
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

  final pngBytes = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
  );

  XFile pickedImage(String name, List<int> bytes) =>
      XFile.fromData(Uint8List.fromList(bytes), path: name, mimeType: 'image/png');

  Future<VaultController> pumpShell(
    WidgetTester tester,
    FakeVaultBackend backend, {
    DocumentImagePicker? picker,
  }) async {
    final controller = VaultController(backend: backend, vaultPath: 'vault');
    addTearDown(controller.dispose);
    await controller.init();
    expect(await controller.unlock('correct-secret'), isTrue);
    await tester.pumpWidget(MaterialApp(
      theme: buildJidarTheme(Brightness.light),
      home: VaultShell(
        controller: controller,
        documentImagePicker: picker,
        thumbnailGenerator: (file, source) async => null,
      ),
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

  testWidgets('ID & Cards and Secrets icons open actions; favourites and reminders rows open too',
      (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    final controller = await pumpShell(tester, backend);
    final expiry = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 5 * 86400;
    await controller.createDocument(
      category: 'id_card',
      title: 'Student card',
      number: 'S-1',
      issueDate: 0,
      expiry: expiry,
      notes: '',
      customFields: const [],
    );
    await controller.createSecret(
      kind: 'password',
      title: 'GitHub',
      username: 'abdul',
      value: 'ghp_secret',
      url: 'https://github.com',
      notes: '',
      expiry: 0,
    );
    await tester.pumpAndSettle();
    final doc = controller.documents.single;
    final secret = controller.secrets.single;

    await tapSidebar(tester, 'section-documents');
    final docTile = find.byKey(const Key('document-Student card'));
    expect(docTile, findsOneWidget);
    final docLeading = find.descendant(of: docTile, matching: find.byIcon(Icons.badge_outlined));
    expect(docLeading, findsOneWidget);
    await tester.tap(docLeading);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('document-title')), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byKey(const Key('document-title'))).controller!.text,
      'Student card',
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // Trailing icon menu works.
    await tester.tap(find.byKey(const Key('document-menu-Student card')));
    await tester.pumpAndSettle();
    expect(find.text('Manage images…'), findsOneWidget);
    await tester.tap(find.text('Toggle favourite'));
    await tester.pumpAndSettle();
    expect(await controller.isFavourite('document', doc.id), isTrue);

    // Favourites row leading icon opens the document.
    await tapSidebar(tester, 'section-favourites');
    final favTile = find.ancestor(of: find.text('Student card'), matching: find.byType(ListTile));
    final favLeading = find.descendant(of: favTile, matching: find.byIcon(Icons.description_outlined));
    expect(favLeading, findsOneWidget);
    await tester.tap(favLeading);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('document-title')), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // Reminders row leading icon opens the document.
    await tapSidebar(tester, 'section-expiring');
    final reminder = find.byKey(const Key('expiring-document-Student card'));
    expect(reminder, findsOneWidget);
    final reminderLeading =
        find.descendant(of: reminder, matching: find.byIcon(Icons.badge_outlined));
    await tester.tap(reminderLeading);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('document-title')), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // Secrets leading icon opens edit after passphrase re-auth.
    await tapSidebar(tester, 'section-secrets');
    final secretTile = find.byKey(const Key('secret-GitHub'));
    expect(secretTile, findsOneWidget);
    final secretLeading =
        find.descendant(of: secretTile, matching: find.byIcon(Icons.password_outlined));
    expect(secretLeading, findsOneWidget);
    await tester.tap(secretLeading);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('reauth-passphrase')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('reauth-passphrase')), 'correct-secret');
    await tester.tap(find.byKey(const Key('reauth-submit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('secret-title')), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byKey(const Key('secret-title'))).controller!.text,
      'GitHub',
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // Secrets trailing icon menu works.
    await tester.tap(find.byKey(const Key('secret-menu-GitHub')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Toggle favourite'));
    await tester.pumpAndSettle();
    expect(await controller.isFavourite('secret', secret.id), isTrue);
  });

  testWidgets('ID & Cards imports, shows, previews, detaches and deletes owned images',
      (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    var pickCalls = 0;
    Future<List<XFile>> picker() async {
      pickCalls++;
      if (pickCalls == 1) {
        return [
          pickedImage('front.png', pngBytes),
          pickedImage('back.png', pngBytes),
        ];
      }
      return [pickedImage('third.png', pngBytes)];
    }

    final controller = await pumpShell(tester, backend, picker: picker);
    await controller.createDocument(
      category: 'id_card',
      title: 'ID card',
      number: 'C-1',
      issueDate: 0,
      expiry: 0,
      notes: '',
      customFields: const [],
    );
    await tester.pumpAndSettle();
    final doc = controller.documents.single;

    await tapSidebar(tester, 'section-documents');
    await tester.tap(find.byKey(const Key('document-add-image-ID card')));
    await tester.pumpAndSettle();
    expect(controller.documents.single.attachments.length, 2);
    final first = controller.documents.single.attachments[0];
    final second = controller.documents.single.attachments[1];
    expect(first.name, 'front.png');
    expect(second.name, 'back.png');
    expect(find.byKey(Key('document-thumb-${doc.id}-${first.id}')), findsOneWidget);

    // Searching by an attached image name finds the document.
    await tester.enterText(find.byKey(const Key('document-search')), 'front.png');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('document-ID card')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('document-search')), '');
    await tester.pumpAndSettle();

    // Attached images are owned by the document and do not pollute Photos.
    await tapSidebar(tester, 'section-photos');
    expect(find.text('No photos yet.'), findsOneWidget);

    // Thumbnail preview from the ID & Cards tile.
    await tapSidebar(tester, 'section-documents');
    await tester.tap(find.byKey(Key('document-thumb-${doc.id}-${first.id}')));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Close preview'), findsOneWidget);
    expect(find.text('front.png'), findsWidgets);
    await tester.tap(find.byTooltip('Close preview'));
    await tester.pumpAndSettle();

    // Manage images dialog exposes add, preview, detach and delete icons.
    await tester.tap(find.byKey(const Key('document-menu-ID card')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Manage images…'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('document-scans-dialog')), findsOneWidget);
    expect(find.byKey(Key('document-image-detach-${first.id}')), findsOneWidget);
    expect(find.byKey(Key('document-image-delete-${second.id}')), findsOneWidget);

    await tester.tap(find.byKey(const Key('attach-scan')));
    await tester.pumpAndSettle();
    expect(controller.documents.single.attachments.length, 3);
    expect(controller.documents.single.attachments.any((a) => a.name == 'third.png'), isTrue);

    await tester.tap(find.byKey(Key('document-image-preview-${first.id}')));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Close preview'), findsOneWidget);
    await tester.tap(find.byTooltip('Close preview'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(Key('document-image-detach-${first.id}')));
    await tester.pumpAndSettle();
    expect(
      controller.documents.single.attachments.any((a) => a.id == first.id),
      isFalse,
    );
    expect(controller.files.any((f) => f.id == first.id), isTrue);
    expect(find.byKey(Key('document-manage-thumb-${first.id}')), findsNothing);

    await tester.tap(find.byKey(Key('document-image-delete-${second.id}')));
    await tester.pumpAndSettle();
    expect(
      controller.documents.single.attachments.any((a) => a.id == second.id),
      isFalse,
    );
    expect(find.byKey(Key('document-manage-thumb-${second.id}')), findsNothing);

    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('document-scans-dialog')), findsNothing);

    // Deleted image is in Trash and restoring brings it back to the document.
    await tapSidebar(tester, 'section-deleted');
    expect(find.text('back.png'), findsOneWidget);
    await tester.tap(find.byKey(Key('restore-file-${second.id}')));
    await tester.pumpAndSettle();
    expect(find.text('back.png'), findsNothing);
    await tapSidebar(tester, 'section-documents');
    expect(
      controller.documents.single.attachments.any((a) => a.id == second.id),
      isTrue,
    );

    // Detached image is now an ordinary file under Photos.
    await tapSidebar(tester, 'section-photos');
    expect(find.text('front.png'), findsOneWidget);
    expect(pickCalls, 2);
  });

  testWidgets('ID & Cards imports dropped images and smart folder rows open', (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    final controller = await pumpShell(tester, backend);
    await controller.createDocument(
      category: 'id_card',
      title: 'Card A',
      number: 'A-1',
      issueDate: 0,
      expiry: 0,
      notes: '',
      customFields: const [],
    );
    await controller.createDocument(
      category: 'passport',
      title: 'Card B',
      number: 'B-1',
      issueDate: 0,
      expiry: 0,
      notes: '',
      customFields: const [],
    );
    expect(await controller.saveSmartFolder('Everything'), isNull);
    await tester.pumpAndSettle();

    await tapSidebar(tester, 'section-documents');
    final target = tester.widget<DropTarget>(find.byType(DropTarget));
    target.onDragEntered!(DropEventDetails(
      localPosition: Offset.zero,
      globalPosition: Offset.zero,
    ));
    await tester.pump();
    expect(find.byKey(const Key('document-drop-banner')), findsOneWidget);
    target.onDragDone!(DropDoneDetails(
      files: [
        DropItemFile.fromData(
          pngBytes,
          path: 'dropped.png',
          name: 'dropped.png',
          mimeType: 'image/png',
        ),
      ],
      localPosition: Offset.zero,
      globalPosition: Offset.zero,
    ));
    await tester.pumpAndSettle();
    expect(find.text('Attach images to…'), findsOneWidget);
    expect(find.byKey(const Key('document-drop-banner')), findsNothing);
    final cardA = controller.documents.firstWhere((d) => d.title == 'Card A');
    final cardB = controller.documents.firstWhere((d) => d.title == 'Card B');
    await tester.tap(find.byKey(Key('drop-to-${cardA.id}')));
    await tester.pumpAndSettle();
    expect(
      controller.documents.firstWhere((d) => d.id == cardA.id).attachments.single.name,
      'dropped.png',
    );
    expect(controller.documents.firstWhere((d) => d.id == cardB.id).attachments, isEmpty);

    await tapSidebar(tester, 'section-smart');
    final smart = find.byKey(const Key('smart-folder-Everything'));
    await tester.tap(
      find.descendant(of: smart, matching: find.byIcon(Icons.filter_alt_outlined)),
    );
    await tester.pumpAndSettle();
    expect(controller.activeSmartFolderId, isNotNull);
    expect(find.byKey(Key('hit-document-${cardA.id}')), findsOneWidget);
  });
}
