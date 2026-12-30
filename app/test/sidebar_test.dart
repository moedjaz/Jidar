import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jidar/collection_seeds.dart';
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

  testWidgets('sidebar shows one clear hierarchy with no duplicate labels', (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    await unlockController(tester, backend);

    final sidebar = find.ancestor(
      of: find.byKey(const Key('default-storage-heading')),
      matching: find.byType(Material),
    ).first;
    final texts = tester
        .widgetList<Text>(find.descendant(of: sidebar, matching: find.byType(Text)))
        .map((t) => t.data)
        .whereType<String>()
        .toList();
    final counts = <String, int>{};
    for (final text in texts) {
      counts[text] = (counts[text] ?? 0) + 1;
    }
    final duplicates = counts.entries.where((e) => e.value > 1).map((e) => e.key).toList();
    expect(duplicates, isEmpty, reason: 'Sidebar labels must not be duplicated: $counts');

    for (final heading in [
      'GENERAL',
      'FILES',
      'VAULT DATA',
      'KEEP AN EYE ON',
      'SMART FOLDERS',
      'CUSTOM COLLECTIONS',
    ]) {
      expect(counts[heading], 1, reason: 'missing heading $heading');
    }
    for (final label in [
      'Everything',
      'Favourites',
      'Documents',
      'Photos',
      'Videos',
      'Recent',
      'IDs & Cards',
      'Secrets',
      'Notes',
      'Links',
      'Reminders',
      'Trash',
      'Search',
      'Settings',
    ]) {
      expect(
        find.descendant(of: sidebar, matching: find.text(label)),
        findsOneWidget,
        reason: '$label belongs in the sidebar once',
      );
    }
    expect(find.descendant(of: sidebar, matching: find.text('Files')), findsNothing);
    expect(find.descendant(of: sidebar, matching: find.text('Default Storage')), findsOneWidget);
    // Only the seeded custom collections are listed; Default Storage is not a
    // custom collection entry.
    for (final custom in ['Work', 'Finance', 'Learning', 'Development']) {
      expect(find.byKey(Key('collection-$custom')), findsOneWidget);
    }
    expect(find.byKey(const Key('collection-Personal')), findsNothing);

    // Every fixed section renders its page over Default Storage.
    final expectations = <String, String>{
      'section-everything': 'All items in Default Storage',
      'section-favourites': 'Nothing favourited yet.',
      'section-documentFiles': 'Default Storage · PDFs, Office files and text documents',
      'section-photos': 'Default Storage · image files',
      'section-videos': 'Default Storage · video files',
      'section-recent': 'Recently added in Default Storage.',
      'section-documents': 'Default Storage · document records and scans',
      'section-secrets': 'No secrets yet.',
      'section-notes': 'No notes yet.',
      'section-links': 'No links saved yet.',
      'section-expiring': 'IDs, cards and secrets expiring or overdue within 30 days in Default Storage.',
      'section-deleted': 'Trash is empty.',
      'section-smart': 'Run a search to save',
    };
    for (final entry in expectations.entries) {
      await tapSidebar(tester, entry.key);
      expect(find.text(entry.value), findsWidgets, reason: 'section ${entry.key}');
    }
    await tapSidebar(tester, 'section-search');
    expect(find.byKey(const Key('search-field')), findsOneWidget);
    await tapSidebar(tester, 'section-settings');
    expect(find.text('Lock now'), findsOneWidget);
  });

  testWidgets('custom collections can be created, renamed, recoloured, reordered and deleted',
      (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    final controller = await unlockController(tester, backend);

    await tester.ensureVisible(find.byKey(const Key('new-collection-button')));
    await tester.tap(find.byKey(const Key('new-collection-button')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('collection-name-field')), 'University');
    await tester.tap(find.byKey(const Key('create-icon-book')));
    await tester.pump();
    await tester.tap(find.byKey(Key('create-colour-${jidarColours[4]}')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('collection-save')));
    await tester.pumpAndSettle();

    var university = controller.customCollections.firstWhere((c) => c.name == 'University');
    expect(university.icon, 'book');
    expect(university.colour, jidarColours[4]);
    expect(controller.section, VaultSection.collection);
    expect(controller.currentCollection?.id, university.id);
    expect(find.text('Custom collection'), findsOneWidget);
    expect(find.byKey(const Key('collection-University')), findsOneWidget);

    // Rename.
    await tester.ensureVisible(find.byKey(const Key('collection-menu-University')));
    await tester.tap(find.byKey(const Key('collection-menu-University')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('rename-collection-field')), 'Campus');
    await tester.tap(find.byKey(const Key('rename-collection-save')));
    await tester.pumpAndSettle();
    expect(controller.customCollections.any((c) => c.name == 'Campus'), isTrue);
    expect(find.byKey(const Key('collection-Campus')), findsOneWidget);
    university = controller.customCollections.firstWhere((c) => c.name == 'Campus');

    // Recolour + icon change.
    await tester.ensureVisible(find.byKey(const Key('collection-menu-Campus')));
    await tester.tap(find.byKey(const Key('collection-menu-Campus')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Recolour'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('recolour-icon-star')));
    await tester.pump();
    await tester.tap(find.byKey(Key('recolour-colour-${jidarColours[5]}')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('recolour-save')));
    await tester.pumpAndSettle();
    university = controller.customCollections.firstWhere((c) => c.name == 'Campus');
    expect(university.icon, 'star');
    expect(university.colour, jidarColours[5]);

    // Reorder: move the last custom collection up one place.
    expect(controller.customCollections.map((c) => c.name).toList(),
        ['Work', 'Finance', 'Learning', 'Development', 'Campus']);
    await tester.ensureVisible(find.byKey(const Key('collection-menu-Campus')));
    await tester.tap(find.byKey(const Key('collection-menu-Campus')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move up'));
    await tester.pumpAndSettle();
    expect(controller.customCollections.map((c) => c.name).toList(),
        ['Work', 'Finance', 'Learning', 'Campus', 'Development']);

    // Deleting asks for confirmation and leaves Default Storage untouched.
    await controller.selectSection(VaultSection.notes);
    await controller.createNote();
    await controller.updateNote(controller.notes.single.id, 'Keep me', 'default body');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('collection-menu-Campus')));
    await tester.tap(find.byKey(const Key('collection-menu-Campus')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('delete-collection-dialog')), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(controller.customCollections.any((c) => c.name == 'Campus'), isTrue);

    await tester.ensureVisible(find.byKey(const Key('collection-menu-Campus')));
    await tester.tap(find.byKey(const Key('collection-menu-Campus')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('collection-delete-confirm')));
    await tester.pumpAndSettle();
    expect(controller.customCollections.any((c) => c.name == 'Campus'), isFalse);
    expect(find.byKey(const Key('collection-Campus')), findsNothing);
    expect(controller.defaultCollection?.name, 'Personal');
    await tapSidebar(tester, 'section-notes');
    expect(find.text('Keep me'), findsOneWidget);
    // Default Storage is never offered for deletion.
    expect(find.byKey(const Key('collection-Personal')), findsNothing);
  });

  testWidgets('migration keeps existing vault data and designates Default Storage', (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    final handle = await backend.unlock('vault', 'correct-secret');
    final personal = await backend.createCollection(handle, 'Personal', 'home', '#3F6B5C', 0);
    final work = await backend.createCollection(handle, 'Work', 'briefcase', '#5C6BC0', 1);
    await backend.createNote(handle, personal.id, 'Default note', 'body');
    await backend.createNote(handle, work.id, 'Work note', 'body');
    await backend.setSetting(handle, prebuiltCollectionsMarker, 'true');
    await backend.lock(handle);

    final controller = await unlockController(tester, backend);
    expect(controller.defaultCollection?.id, personal.id);
    expect(controller.collections.map((c) => c.name).toList(), ['Personal', 'Work']);
    expect(controller.customCollections.map((c) => c.name).toList(), ['Work']);
    expect(controller.notes.map((n) => n.title).toList(), ['Default note']);
    expect(
      await backend.getSetting(
        (await backend.unlock('vault', 'correct-secret')),
        defaultCollectionSetting,
        '',
      ),
      personal.id,
    );
    await tapSidebar(tester, 'collection-Work');
    expect(controller.notes.map((n) => n.title).toList(), ['Work note']);
    expect(controller.customCollections.length, 1);
  });

  testWidgets('earlier vault with a single collection keeps it as Default Storage', (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    final handle = await backend.unlock('vault', 'correct-secret');
    final home = await backend.createCollection(handle, 'Home', 'folder', '#3F6B5C', 0);
    await backend.createNote(handle, home.id, 'Old note', 'body');
    await backend.lock(handle);

    final controller = await unlockController(tester, backend);
    expect(controller.collections.length, 1);
    expect(controller.defaultCollection?.id, home.id);
    expect(controller.customCollections, isEmpty);
    expect(controller.notes.single.title, 'Old note');
    expect(find.text('Old note'), findsOneWidget);
  });

  testWidgets('earlier multi-collection vault picks the first collection with no duplicates',
      (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    final handle = await backend.unlock('vault', 'correct-secret');
    final home = await backend.createCollection(handle, 'Home', 'home', '#3F6B5C', 0);
    final archive = await backend.createCollection(handle, 'Archive', 'folder', '#5C6BC0', 1);
    await backend.createNote(handle, home.id, 'Home note', 'body');
    await backend.createNote(handle, archive.id, 'Archive note', 'body');
    await backend.lock(handle);

    final controller = await unlockController(tester, backend);
    expect(controller.defaultCollection?.id, home.id);
    expect(controller.customCollections.map((c) => c.name).toList(), ['Archive']);
    expect(controller.collections.length, 2);
    expect(controller.notes.single.title, 'Home note');
  });
}
