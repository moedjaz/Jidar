import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jidar/collection_seeds.dart';
import 'package:jidar/fake_backend.dart';
import 'package:jidar/main.dart';
import 'package:jidar/models.dart';
import 'package:jidar/platform/android_bridge.dart';
import 'package:jidar/screens/vault_shell.dart';
import 'package:jidar/state/vault_controller.dart';
import 'package:jidar/theme.dart';
import 'package:material_ui/material_ui.dart';

class _TrackingBackend extends FakeVaultBackend {
  int? lastUnlocked;
  bool failCreateNote = false;

  @override
  Future<int> unlock(String path, String passphrase) async {
    final handle = await super.unlock(path, passphrase);
    lastUnlocked = handle;
    return handle;
  }

  @override
  Future<VaultNote> createNote(int handle, String collectionId, String title, String body) async {
    if (failCreateNote) throw StateError('note creation failed');
    return super.createNote(handle, collectionId, title, body);
  }
}

class _GatedThumbnailBackend extends _TrackingBackend {
  final Completer<void> gate = Completer<void>();
  final List<String> requested = [];

  @override
  Future<Uint8List> linkThumbnail(int handle, String linkId) async {
    requested.add(linkId);
    if (requested.length == 1) await gate.future;
    return Uint8List.fromList([1, 2, 3]);
  }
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

  Future<void> unlockUi(WidgetTester tester) async {
    await tester.enterText(find.byKey(const Key('unlock-passphrase')), 'correct-secret');
    await tester.tap(find.byKey(const Key('unlock-button')));
    await tester.pumpAndSettle();
  }

  Future<void> goSection(WidgetTester tester, VaultSection section) async {
    final nav = find.byKey(Key('section-${section.name}'));
    await tester.ensureVisible(nav);
    await tester.pumpAndSettle();
    await tester.tap(nav);
    await tester.pumpAndSettle();
  }

  testWidgets('a link shared while the vault is locked is offered after unlock', (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');

    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('unlock-passphrase')), findsOneWidget);

    AndroidBridge.onSharedText?.call('https://example.com/shared-while-locked');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('unlock-passphrase')), findsOneWidget);

    await unlockUi(tester);
    expect(find.text('Save shared link?'), findsOneWidget);
    expect(find.textContaining('https://example.com/shared-while-locked'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    final handle = await backend.unlock('vault', 'correct-secret');
    final collections = await backend.listCollections(handle);
    final links = await backend.listLinks(handle, collections.first.id);
    expect(links.map((l) => l.url), contains('https://example.com/shared-while-locked'));
  });

  testWidgets('editing a duplicate-titled document tags the document that was saved',
      (tester) async {
    final backend = _TrackingBackend();
    await backend.createVault('vault', 'correct-secret');
    final handle = await backend.unlock('vault', 'correct-secret');
    final collections = await seedPrebuiltCollections(backend, handle);
    final personal = collections.first;
    final tag = await backend.createTag(handle, personal.id, 'work', '#3F6B5C');
    final existing = await backend.createDocument(
      handle,
      personal.id,
      folderId: '',
      category: 'passport',
      title: 'Passport',
      number: 'OLD',
      issueDate: 0,
      expiry: 0,
      notes: '',
      customFields: const [],
    );
    await backend.lock(handle);

    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    await unlockUi(tester);
    await goSection(tester, VaultSection.documents);

    await tester.tap(find.byKey(const Key('new-document-button')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('document-title')), 'Passport');
    await tester.enterText(find.byKey(const Key('document-number')), 'NEW');
    await tester.ensureVisible(find.byKey(Key('document-tag-${tag.name}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('document-tag-${tag.name}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('document-save')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    final check = await backend.unlock('vault', 'correct-secret');
    final docs = await backend.listDocuments(check, personal.id);
    expect(docs.length, 2);
    final created = docs.firstWhere((d) => d.id != existing.id);
    final tags = await backend.listItemTags(check, personal.id);
    expect(
      tags.where((t) => t.itemType == 'document' && t.itemId == created.id).map((t) => t.tagId),
      contains(tag.id),
    );
    expect(
      tags.where((t) => t.itemType == 'document' && t.itemId == existing.id),
      isEmpty,
    );
  });

  testWidgets('a corrupt image previews its fallback instead of throwing', (tester) async {
    final backend = _TrackingBackend();
    await backend.createVault('vault', 'correct-secret');
    final handle = await backend.unlock('vault', 'correct-secret');
    final collections = await seedPrebuiltCollections(backend, handle);
    await backend.importFile(
      handle,
      collections.first.id,
      'broken.png',
      'image/png',
      Uint8List.fromList([1, 2, 3, 4, 5]),
    );
    await backend.lock(handle);

    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    await unlockUi(tester);
    await goSection(tester, VaultSection.files);

    await tester.tap(find.text('broken.png'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Could not display this image.'), findsOneWidget);
  });

  testWidgets('collection creation buttons clear a mismatched type filter and report errors',
      (tester) async {
    final backend = _TrackingBackend();
    await backend.createVault('vault', 'correct-secret');
    final handle = await backend.unlock('vault', 'correct-secret');
    final collections = await seedPrebuiltCollections(backend, handle);
    final projects = await backend.createCollection(handle, 'Projects', 'briefcase', '#5C6BC0', 9);
    await backend.lock(handle);

    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    await unlockUi(tester);
    final tile = find.byKey(Key('collection-${projects.name}'));
    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();
    await tester.tap(tile);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('collection-filter-file')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('new-note-button')));
    await tester.pumpAndSettle();
    expect(find.text('Untitled note'), findsOneWidget);
    expect(
      tester.widget<ChoiceChip>(find.byKey(const Key('collection-filter-all'))).selected,
      isTrue,
    );
    expect(collections, isNotEmpty);

    backend.failCreateNote = true;
    await tester.tap(find.byKey(const Key('new-note-button')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('note creation failed'), findsOneWidget);
  });

  testWidgets('long mobile collection names ellipsize without overflowing', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final backend = _TrackingBackend();
    await backend.createVault('vault', 'correct-secret');
    final handle = await backend.unlock('vault', 'correct-secret');
    await seedPrebuiltCollections(backend, handle);
    const longName = 'A very long custom collection name that cannot fit the app bar';
    final longCollection =
        await backend.createCollection(handle, longName, 'briefcase', '#5C6BC0', 12);

    final controller = VaultController(backend: backend, vaultPath: 'vault');
    addTearDown(controller.dispose);
    await controller.init();
    expect(await controller.unlock('correct-secret'), isTrue);
    await controller.selectCollection(longCollection.id);
    await tester.pumpWidget(MaterialApp(
      theme: buildJidarTheme(Brightness.light),
      home: VaultShell(controller: controller),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text(longName), findsWidgets);
  });

  testWidgets('secret inputs disable suggestions, autocorrect and IME learning', (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();

    void expectPrivate(TextField field, String label) {
      expect(field.autocorrect, isFalse, reason: '$label autocorrect');
      expect(field.enableSuggestions, isFalse, reason: '$label suggestions');
      expect(field.enableIMEPersonalizedLearning, isFalse, reason: '$label IME learning');
    }

    expectPrivate(
      tester.widget<TextField>(find.byKey(const Key('unlock-passphrase'))),
      'unlock passphrase',
    );
    await tester.tap(find.byKey(const Key('toggle-recovery')));
    await tester.pumpAndSettle();
    expectPrivate(
      tester.widget<TextField>(find.byKey(const Key('unlock-recovery'))),
      'recovery phrase',
    );
    await tester.tap(find.byKey(const Key('toggle-recovery')));
    await tester.pumpAndSettle();
    await unlockUi(tester);

    await goSection(tester, VaultSection.secrets);
    await tester.tap(find.byKey(const Key('new-secret-button')));
    await tester.pumpAndSettle();
    expectPrivate(
      tester.widget<TextField>(find.byKey(const Key('secret-value'))),
      'secret value',
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await goSection(tester, VaultSection.settings);
    await tester.ensureVisible(find.text('Change passphrase'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Change passphrase'));
    await tester.pumpAndSettle();
    final fields = tester
        .widgetList<TextField>(find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ))
        .toList();
    expect(fields.length, 3);
    for (final field in fields) {
      expectPrivate(field, 'change passphrase');
    }
  });

  testWidgets('favourite rows open their item', (tester) async {
    final backend = _TrackingBackend();
    await backend.createVault('vault', 'correct-secret');
    final handle = await backend.unlock('vault', 'correct-secret');
    final collections = await seedPrebuiltCollections(backend, handle);
    final personal = collections.first;
    final note = await backend.createNote(handle, personal.id, 'Favourite note', 'body');
    await backend.addFavourite(handle, personal.id, 'note', note.id);
    await backend.lock(handle);

    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    await unlockUi(tester);
    await goSection(tester, VaultSection.favourites);
    expect(find.text('Favourite note'), findsOneWidget);
    await tester.tap(find.text('Favourite note'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('note-title')), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byKey(const Key('note-title'))).controller!.text,
      'Favourite note',
    );
  });

  testWidgets('change passphrase validates inline and keeps the dialog on backend errors',
      (tester) async {
    final backend = _TrackingBackend();
    await backend.createVault('vault', 'correct-secret');
    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    await unlockUi(tester);
    await goSection(tester, VaultSection.settings);

    await tester.ensureVisible(find.text('Change passphrase'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Change passphrase'));
    await tester.pumpAndSettle();

    Finder fields() => find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        );

    await tester.tap(find.byKey(const Key('passphrase-change-submit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('passphrase-error')), findsOneWidget);
    expect(find.text('Enter your current passphrase.'), findsOneWidget);

    await tester.enterText(fields().at(0), 'correct-secret');
    await tester.enterText(fields().at(1), 'short');
    await tester.enterText(fields().at(2), 'short');
    await tester.tap(find.byKey(const Key('passphrase-change-submit')));
    await tester.pumpAndSettle();
    expect(find.text('New passphrase must be at least 8 characters.'), findsOneWidget);

    await tester.enterText(fields().at(1), 'new-secret-1');
    await tester.enterText(fields().at(2), 'different-1');
    await tester.tap(find.byKey(const Key('passphrase-change-submit')));
    await tester.pumpAndSettle();
    expect(find.text('New passphrases must match.'), findsOneWidget);

    await tester.enterText(fields().at(0), 'wrong-secret');
    await tester.enterText(fields().at(1), 'new-secret-1');
    await tester.enterText(fields().at(2), 'new-secret-1');
    await tester.tap(find.byKey(const Key('passphrase-change-submit')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('Incorrect passphrase.'), findsOneWidget);

    await tester.enterText(fields().at(0), 'correct-secret');
    await tester.tap(find.byKey(const Key('passphrase-change-submit')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Passphrase changed.'), findsOneWidget);
    final handle = await backend.unlock('vault', 'new-secret-1');
    expect(handle, greaterThan(0));
  });

  testWidgets('replace recovery phrase validates inline and keeps the dialog on errors',
      (tester) async {
    final backend = _TrackingBackend();
    await backend.createVault('vault', 'correct-secret');
    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    await unlockUi(tester);
    await goSection(tester, VaultSection.settings);

    final tile = find.byKey(const Key('rotate-recovery'));
    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();
    await tester.tap(tile);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('rotate-confirm')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('rotate-error')), findsOneWidget);
    expect(find.text('Enter your current passphrase.'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('rotate-passphrase-field')), 'wrong-secret');
    await tester.tap(find.byKey(const Key('rotate-confirm')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('rotate-error')), findsOneWidget);
    expect(find.text('Incorrect passphrase.'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('rotate-passphrase-field')), 'correct-secret');
    await tester.tap(find.byKey(const Key('rotate-confirm')));
    await tester.pumpAndSettle();
    expect(find.text('New recovery phrase'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
  });

  testWidgets('in-flight link thumbnails are not cached after the vault locks', (tester) async {
    final backend = _GatedThumbnailBackend();
    await backend.createVault('vault', 'correct-secret');
    final controller = VaultController(backend: backend, vaultPath: 'vault');
    addTearDown(controller.dispose);
    await controller.init();
    expect(await controller.unlock('correct-secret'), isTrue);

    final pending = controller.linkThumbnail('link-1');
    await controller.lock();
    backend.gate.complete();
    expect(await pending, isNull);
    expect(backend.requested, ['link-1']);

    expect(await controller.unlock('correct-secret'), isTrue);
    final reloaded = await controller.linkThumbnail('link-1');
    expect(reloaded, isNotNull);
    expect(backend.requested, ['link-1', 'link-1']);
  });

  testWidgets('every section fits a narrow phone window without layout overflows',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final backend = _TrackingBackend();
    await backend.createVault('vault', 'correct-secret');
    final controller = VaultController(backend: backend, vaultPath: 'vault');
    addTearDown(controller.dispose);
    await controller.init();
    expect(await controller.unlock('correct-secret'), isTrue);
    await controller.createFolder('Folder One');
    await controller.importFile(
      'notes.txt',
      'text/plain',
      Uint8List.fromList([1, 2, 3]),
    );
    await controller.importFile('photo.png', 'image/png', Uint8List.fromList([1, 2, 3]));
    await controller.importFile('clip.mp4', 'video/mp4', Uint8List.fromList([1, 2, 3]));
    await controller.createNote();
    await controller.createDocument(
      category: 'passport',
      title: 'Passport',
      number: 'X1234567',
      issueDate: 0,
      expiry: 0,
      notes: '',
      customFields: const [],
    );
    await controller.createSecret(
      kind: 'password',
      title: 'GitHub',
      username: 'user',
      value: 'value',
      url: 'https://example.com',
      notes: '',
      expiry: 0,
    );
    await controller.addLink('https://example.com/path', enrich: false);
    await tester.pumpWidget(MaterialApp(
      theme: buildJidarTheme(Brightness.light),
      home: VaultShell(controller: controller),
    ));
    await tester.pumpAndSettle();

    for (final section in VaultSection.values) {
      if (section == VaultSection.collection) continue;
      await controller.selectSection(section);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'overflow in ${section.name}');
    }
    if (controller.customCollections.isNotEmpty) {
      await controller.selectCollection(controller.customCollections.first.id);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'overflow in collection view');
    }
  });
}
