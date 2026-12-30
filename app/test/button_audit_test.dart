import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jidar/collection_seeds.dart';
import 'package:jidar/fake_backend.dart';
import 'package:jidar/main.dart';
import 'package:jidar/models.dart';
import 'package:jidar/platform/platform_bridge.dart';
import 'package:jidar/state/vault_controller.dart';
import 'package:material_ui/material_ui.dart';

class _TrackingBackend extends FakeVaultBackend {
  int? lastUnlocked;

  @override
  Future<int> unlock(String path, String passphrase) async {
    final handle = await super.unlock(path, passphrase);
    lastUnlocked = handle;
    return handle;
  }
}

class _GatedNoteUpdateBackend extends _TrackingBackend {
  Completer<void>? _gate;
  final List<String> savedBodies = [];

  @override
  Future<VaultNote> updateNote(int handle, String noteId, String title, String body) async {
    savedBodies.add(body);
    if (savedBodies.length == 1) {
      _gate ??= Completer<void>();
      await _gate!.future;
    }
    return super.updateNote(handle, noteId, title, body);
  }

  void release() {
    final gate = _gate;
    _gate = null;
    if (gate != null && !gate.isCompleted) gate.complete();
  }
}

class _FailingNoteUpdateBackend extends _TrackingBackend {
  bool failUpdate = false;

  @override
  Future<VaultNote> updateNote(int handle, String noteId, String title, String body) async {
    if (failUpdate) throw StateError('note save failed');
    return super.updateNote(handle, noteId, title, body);
  }
}

class _FailingSettingsBackend extends _TrackingBackend {
  bool failSettings = false;

  @override
  Future<void> setSetting(int handle, String key, String value) async {
    if (failSettings) throw StateError('settings unavailable');
    return super.setSetting(handle, key, value);
  }
}

class _GatedUnlockBackend extends _TrackingBackend {
  Completer<void>? gate;
  int unlockCalls = 0;

  @override
  Future<int> unlock(String path, String passphrase) async {
    unlockCalls++;
    final pending = gate;
    if (pending != null) await pending.future;
    return super.unlock(path, passphrase);
  }
}

class _LoadRaceBackend extends _TrackingBackend {
  String? gatedCollectionId;
  Completer<void>? workStarted;
  Completer<void>? workGate;

  @override
  Future<List<VaultLink>> listLinks(
    int handle,
    String collectionId, {
    bool includeDeleted = false,
  }) async {
    if (collectionId == gatedCollectionId && !includeDeleted) {
      final started = workStarted;
      if (started != null && !started.isCompleted) started.complete();
      final gate = workGate;
      if (gate != null) await gate.future;
    }
    return super.listLinks(handle, collectionId, includeDeleted: includeDeleted);
  }
}

class _FailingSmartBackend extends _TrackingBackend {
  bool failSmart = false;

  @override
  Future<List<GlobalSearchHit>> runSmartFolder(int handle, String smartFolderId) async {
    if (failSmart) throw StateError('smart folder exploded');
    return super.runSmartFolder(handle, smartFolderId);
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

  Future<void> unlock(WidgetTester tester) async {
    await tester.enterText(find.byKey(const Key('unlock-passphrase')), 'correct-secret');
    await tester.tap(find.byKey(const Key('unlock-button')));
    await tester.pumpAndSettle();
  }

  Future<void> go(WidgetTester tester, VaultSection section) async {
    final finder = find.byKey(Key('section-${section.name}'));
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> chooseMenu(WidgetTester tester, Finder menu, String label) async {
    await tester.tap(menu);
    await tester.pumpAndSettle();
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  testWidgets('quick open opens the tapped and submitted result after closing its dialog',
      (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    final handle = await backend.unlock('vault', 'correct-secret');
    final collections = await seedPrebuiltCollections(backend, handle);
    final personal = collections.firstWhere((c) => c.name == 'Personal');
    final work = collections.firstWhere((c) => c.name == 'Work');
    final personalNote = await backend.createNote(handle, personal.id, 'Personal note', 'one');
    final workNote = await backend.createNote(handle, work.id, 'Work note', 'two');
    await backend.lock(handle);

    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    await unlock(tester);
    await go(tester, VaultSection.search);

    await tester.tap(find.byKey(const Key('quick-open-button')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('quick-open-field')), 'Work note');
    await tester.pumpAndSettle();
    expect(find.byKey(Key('hit-note-${workNote.id}')), findsOneWidget);
    await tester.tap(find.byKey(Key('hit-note-${workNote.id}')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('quick-open-field')), findsNothing);
    expect(find.byKey(const Key('note-title')), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byKey(const Key('note-title'))).controller!.text,
      'Work note',
    );
    expect(tester.widget<ListTile>(find.byKey(const Key('section-notes'))).selected, isTrue);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('note-title')), findsNothing);

    await go(tester, VaultSection.search);
    await tester.tap(find.byKey(const Key('quick-open-button')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('quick-open-field')), 'Personal note');
    await tester.pumpAndSettle();
    expect(find.byKey(Key('hit-note-${personalNote.id}')), findsOneWidget);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('quick-open-field')), findsNothing);
    expect(
      tester.widget<TextField>(find.byKey(const Key('note-title'))).controller!.text,
      'Personal note',
    );
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('note-title')), findsNothing);
  });

  testWidgets('note editor queues edits made during a save and note favourites fill the star',
      (tester) async {
    final backend = _GatedNoteUpdateBackend();
    addTearDown(backend.release);
    await backend.createVault('vault', 'correct-secret');
    final handle = await backend.unlock('vault', 'correct-secret');
    final collections = await seedPrebuiltCollections(backend, handle);
    final personal = collections.first;
    final note = await backend.createNote(handle, personal.id, 'Draft', 'initial');
    await backend.lock(handle);

    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    await unlock(tester);
    await go(tester, VaultSection.notes);

    final star = find.byKey(Key('note-favourite-${note.id}'));
    await tester.tap(star);
    await tester.pumpAndSettle();
    expect(
      tester.widget<Icon>(find.descendant(of: star, matching: find.byType(Icon))).icon,
      Icons.star,
    );

    await tester.tap(find.text('Draft'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('note-body')), 'first edit');
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump();
    expect(backend.savedBodies, ['first edit']);

    await tester.enterText(find.byKey(const Key('note-body')), 'second edit');
    await tester.pump(const Duration(milliseconds: 50));
    backend.release();
    await tester.pumpAndSettle();
    expect(backend.savedBodies.last, 'second edit');
    expect(backend.savedBodies.length, 2);

    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('note-title')), findsNothing);
    final stored = await backend.listNotes(backend.lastUnlocked!, personal.id);
    expect(stored.single.body, 'second edit');
  });

  testWidgets('note editor keeps the dialog open with inline error when a save fails',
      (tester) async {
    final backend = _FailingNoteUpdateBackend();
    await backend.createVault('vault', 'correct-secret');
    final handle = await backend.unlock('vault', 'correct-secret');
    final collections = await seedPrebuiltCollections(backend, handle);
    final personal = collections.first;
    await backend.createNote(handle, personal.id, 'Draft', 'initial');
    await backend.lock(handle);

    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    await unlock(tester);
    await go(tester, VaultSection.notes);

    await tester.tap(find.text('Draft'));
    await tester.pumpAndSettle();
    backend.failUpdate = true;
    await tester.enterText(find.byKey(const Key('note-title')), 'Renamed');
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('note-save-error')), findsOneWidget);
    expect(find.text('note save failed'), findsOneWidget);
    expect(find.byKey(const Key('note-title')), findsOneWidget);

    backend.failUpdate = false;
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('note-title')), findsNothing);
    final stored = await backend.listNotes(backend.lastUnlocked!, personal.id);
    expect(stored.single.title, 'Renamed');
  });

  testWidgets('note tag filter clears for a new note and does not hide another collection',
      (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    final handle = await backend.unlock('vault', 'correct-secret');
    final collections = await seedPrebuiltCollections(backend, handle);
    final personal = collections.firstWhere((c) => c.name == 'Personal');
    final work = collections.firstWhere((c) => c.name == 'Work');
    final tag = await backend.createTag(handle, personal.id, 'work', '#3F6B5C');
    final note = await backend.createNote(handle, personal.id, 'Filtered', 'body');
    await backend.addNoteTag(handle, note.id, tag.id);
    await backend.createNote(handle, work.id, 'Work note', 'body');
    await backend.lock(handle);

    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    await unlock(tester);
    await go(tester, VaultSection.notes);

    await tester.tap(find.byKey(const Key('tag-filter-work')));
    await tester.pumpAndSettle();
    expect(find.text('Filtered'), findsOneWidget);
    expect(find.text('Work note'), findsNothing);

    await tester.tap(find.byKey(const Key('new-note-button')));
    await tester.pumpAndSettle();
    expect(find.text('Untitled note'), findsOneWidget);
    expect(find.text('Filtered'), findsOneWidget);
    expect(
      tester.widget<ChoiceChip>(find.byKey(const Key('tag-filter-all'))).selected,
      isTrue,
    );

    await tester.tap(find.byKey(const Key('tag-filter-work')));
    await tester.pumpAndSettle();
    expect(find.text('Untitled note'), findsNothing);
    final workTile = find.byKey(const Key('collection-Work'));
    await tester.ensureVisible(workTile);
    await tester.tap(workTile);
    await tester.pumpAndSettle();
    expect(find.text('Work note'), findsOneWidget);
    expect(find.text('Filtered'), findsNothing);
  });

  testWidgets('secret dialog validates, empty copies explain themselves and search clears on save',
      (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    await unlock(tester);
    await go(tester, VaultSection.secrets);

    await tester.tap(find.byKey(const Key('new-secret-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('secret-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('secret-error')), findsOneWidget);
    expect(find.byKey(const Key('secret-title')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('secret-title')), 'GitHub');
    await tester.tap(find.byKey(const Key('secret-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('secret-GitHub')), findsOneWidget);

    await chooseMenu(tester, find.byKey(const Key('secret-menu-GitHub')), 'Copy username');
    expect(find.text('No username saved for this secret.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await chooseMenu(tester, find.byKey(const Key('secret-menu-GitHub')), 'Copy URL');
    expect(find.text('No URL saved for this secret.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('secret-search')), 'zzz');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('secret-GitHub')), findsNothing);
    await tester.tap(find.byKey(const Key('new-secret-button')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('secret-title')), 'AWS');
    await tester.tap(find.byKey(const Key('secret-save')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byKey(const Key('secret-search'))).controller!.text,
      isEmpty,
    );
    expect(find.byKey(const Key('secret-AWS')), findsOneWidget);
  });

  testWidgets('document dialog validates, removes custom fields correctly and clears search',
      (tester) async {
    final backend = _TrackingBackend();
    await backend.createVault('vault', 'correct-secret');
    final handle = await backend.unlock('vault', 'correct-secret');
    final collections = await seedPrebuiltCollections(backend, handle);
    final personal = collections.first;
    await backend.lock(handle);

    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    await unlock(tester);
    await go(tester, VaultSection.documents);

    await tester.enterText(find.byKey(const Key('document-search')), 'zzz');
    await tester.pumpAndSettle();
    expect(find.text('No documents yet.'), findsOneWidget);

    await tester.tap(find.byKey(const Key('new-document-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('document-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('document-error')), findsOneWidget);
    expect(find.byKey(const Key('document-title')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('document-title')), 'Passport');

    final addField = find.byKey(const Key('add-doc-field'));
    await tester.ensureVisible(addField);
    await tester.tap(addField);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('doc-field-label-0')));
    await tester.enterText(find.byKey(const Key('doc-field-label-0')), 'Holder');
    await tester.ensureVisible(find.byKey(const Key('doc-field-value-0')));
    await tester.enterText(find.byKey(const Key('doc-field-value-0')), 'Abdul');

    await tester.ensureVisible(addField);
    await tester.tap(addField);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('doc-field-label-1')));
    await tester.enterText(find.byKey(const Key('doc-field-label-1')), 'Country');
    await tester.ensureVisible(find.byKey(const Key('doc-field-value-1')));
    await tester.enterText(find.byKey(const Key('doc-field-value-1')), 'IN');

    final remove = find.byIcon(Icons.remove_circle_outline);
    expect(remove, findsNWidgets(2));
    await tester.ensureVisible(remove.first);
    await tester.tap(remove.first);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('doc-field-label-1')), findsNothing);

    await tester.tap(find.byKey(const Key('document-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('document-scans-dialog')), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Passport'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byKey(const Key('document-search'))).controller!.text,
      isEmpty,
    );
    final docs = await backend.listDocuments(backend.lastUnlocked!, personal.id);
    final passport = docs.singleWhere((d) => d.title == 'Passport');
    expect(passport.customFields, hasLength(1));
    expect(passport.customFields.single.label, 'Country');
    expect(passport.customFields.single.value, 'IN');
  });

  testWidgets('folder, collection and rename dialogs keep invalid input open with inline errors',
      (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    await unlock(tester);

    await tester.tap(find.text('New folder'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('prompt-error')), findsOneWidget);
    expect(find.byKey(const Key('prompt-text-field')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('prompt-text-field')), 'Receipts');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('folder-menu-Receipts')), findsOneWidget);

    await tester.tap(find.byKey(const Key('new-collection-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('collection-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('collection-error')), findsOneWidget);
    expect(find.byKey(const Key('collection-name-field')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('collection-name-field')), 'Projects');
    await tester.tap(find.byKey(const Key('collection-save')));
    await tester.pumpAndSettle();
    final collectionScroll = find.descendant(
      of: find.byKey(const Key('collection-list')),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      find.byKey(const Key('collection-Projects')),
      30,
      scrollable: collectionScroll,
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('collection-Projects')), findsOneWidget);

    final projectsTile = find.byKey(const Key('collection-Projects'));
    final menu = find.descendant(
      of: projectsTile,
      matching: find.byType(PopupMenuButton<String>),
    );
    await tester.tap(menu);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('rename-collection-field')), '');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('rename-collection-error')), findsOneWidget);
    expect(find.byKey(const Key('rename-collection-field')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('rename-collection-field')), 'Projects 2');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('collection-Projects 2')),
      30,
      scrollable: collectionScroll,
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('collection-Projects 2')), findsOneWidget);
  });

  testWidgets('failed settings toggles revert and auto-lock duration persists', (tester) async {
    final backend = _FailingSettingsBackend();
    await backend.createVault('vault', 'correct-secret');
    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    await unlock(tester);
    await go(tester, VaultSection.settings);

    Future<void> reveal(Key key) async {
      for (var i = 0; i < 12 && find.byKey(key).evaluate().isEmpty; i++) {
        await tester.drag(find.byType(ListView).last, const Offset(0, -300));
        await tester.pumpAndSettle();
      }
      expect(find.byKey(key), findsOneWidget);
      await tester.ensureVisible(find.byKey(key));
      await tester.pumpAndSettle();
    }

    await reveal(const Key('fetch-link-metadata'));
    final tile = find.byKey(const Key('fetch-link-metadata'));
    final switchFinder = find.descendant(of: tile, matching: find.byType(Switch));
    expect(tester.widget<Switch>(switchFinder).value, isTrue);

    backend.failSettings = true;
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(find.text('settings unavailable'), findsOneWidget);
    expect(tester.widget<Switch>(switchFinder).value, isTrue);

    backend.failSettings = false;
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(switchFinder).value, isFalse);

    final first = VaultController(backend: backend, vaultPath: 'vault');
    addTearDown(first.dispose);
    await first.init();
    expect(await first.unlock('correct-secret'), isTrue);
    await first.setAutoLockSeconds(900);
    final second = VaultController(backend: backend, vaultPath: 'vault');
    addTearDown(second.dispose);
    await second.init();
    expect(await second.unlock('correct-secret'), isTrue);
    expect(second.autoLockSeconds, 900);
    await first.lock();
    await second.lock();
  });

  testWidgets('concurrent unlock attempts only open one backend session', (tester) async {
    final backend = _GatedUnlockBackend();
    backend.gate = Completer<void>();
    await backend.createVault('vault', 'correct-secret');
    final controller = VaultController(backend: backend, vaultPath: 'vault');
    addTearDown(controller.dispose);
    await controller.init();

    final first = controller.unlock('correct-secret');
    final second = controller.unlock('correct-secret');
    expect(await second, isFalse);
    expect(backend.unlockCalls, 1);
    backend.gate!.complete();
    expect(await first, isTrue);
    expect(controller.unlocked, isTrue);
    expect(backend.unlockCalls, 1);
    await controller.lock();
  });

  testWidgets('native session lock dismisses an open dialog and returns to unlock', (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    await unlock(tester);
    await go(tester, VaultSection.links);

    await tester.tap(find.byKey(const Key('add-link-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('link-url')), findsOneWidget);

    PlatformBridge.onEvent?.call('sessionLocked');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('link-url')), findsNothing);
    expect(find.text('Unlock your vault'), findsOneWidget);
  });

  testWidgets('smart folder open reports backend errors and still opens on retry', (tester) async {
    final backend = _FailingSmartBackend();
    await backend.createVault('vault', 'correct-secret');
    final handle = await backend.unlock('vault', 'correct-secret');
    final collections = await seedPrebuiltCollections(backend, handle);
    final personal = collections.first;
    final note = await backend.createNote(handle, personal.id, 'Alpha note', 'body');
    await backend.createSmartFolder(
      handle,
      personal.id,
      name: 'Alpha',
      query: 'alpha',
      types: const ['note'],
      tagIds: const [],
      days: 0,
      favouritesOnly: false,
    );
    await backend.lock(handle);

    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    await unlock(tester);
    await go(tester, VaultSection.smart);

    backend.failSmart = true;
    await tester.tap(find.byKey(const Key('run-smart-folder-Alpha')));
    await tester.pumpAndSettle();
    expect(find.text('smart folder exploded'), findsOneWidget);

    backend.failSmart = false;
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('run-smart-folder-Alpha')));
    await tester.pumpAndSettle();
    expect(find.byKey(Key('hit-note-${note.id}')), findsOneWidget);
  });

  testWidgets('switching collections ignores a slower earlier load', (tester) async {
    final backend = _LoadRaceBackend();
    await backend.createVault('vault', 'correct-secret');
    final handle = await backend.unlock('vault', 'correct-secret');
    final collections = await seedPrebuiltCollections(backend, handle);
    final personal = collections.firstWhere((c) => c.name == 'Personal');
    final work = collections.firstWhere((c) => c.name == 'Work');
    await backend.addLink(
      handle,
      personal.id,
      folderId: '',
      url: 'https://example.com/personal',
      notes: '',
    );
    await backend.addLink(
      handle,
      work.id,
      folderId: '',
      url: 'https://example.com/work',
      notes: '',
    );
    await backend.lock(handle);

    backend.gatedCollectionId = work.id;
    backend.workStarted = Completer<void>();
    backend.workGate = Completer<void>();
    addTearDown(() {
      final gate = backend.workGate;
      if (gate != null && !gate.isCompleted) gate.complete();
    });

    final controller = VaultController(backend: backend, vaultPath: 'vault');
    addTearDown(controller.dispose);
    await controller.init();
    expect(await controller.unlock('correct-secret'), isTrue);
    expect(controller.currentCollection?.id, personal.id);

    final workFuture = controller.selectCollection(work.id);
    await backend.workStarted!.future;
    await controller.selectCollection(personal.id);
    backend.workGate!.complete();
    await workFuture;

    expect(controller.currentCollection?.id, personal.id);
    expect(controller.links.map((l) => l.url).toList(), ['https://example.com/personal']);
    await controller.lock();
  });

  testWidgets('add link validates inline, submits on Enter and reports invalid URLs', (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    await unlock(tester);
    await go(tester, VaultSection.links);

    await tester.tap(find.byKey(const Key('add-link-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('link-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('link-error')), findsOneWidget);
    expect(find.byKey(const Key('link-url')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('link-url')), 'https://example.com/enter');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('link-url')), findsNothing);
    expect(find.text('example.com'), findsOneWidget);

    await tester.tap(find.byKey(const Key('add-link-button')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('link-url')), 'ftp://example.com/x');
    await tester.tap(find.byKey(const Key('link-save')));
    await tester.pumpAndSettle();
    expect(find.text('Only http and https links can be saved.'), findsOneWidget);
  });
}
