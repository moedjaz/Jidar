import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jidar/collection_seeds.dart';
import 'package:jidar/fake_backend.dart';
import 'package:jidar/main.dart';
import 'package:jidar/models.dart';
import 'package:jidar/state/vault_controller.dart';
import 'package:material_ui/material_ui.dart';

class _FailingRefreshBackend extends FakeVaultBackend {
  bool failEnrich = false;
  int linkListCalls = 0;

  @override
  Future<List<VaultLink>> listLinks(
    int handle,
    String collectionId, {
    bool includeDeleted = false,
  }) {
    linkListCalls++;
    return super.listLinks(handle, collectionId, includeDeleted: includeDeleted);
  }

  @override
  Future<VaultLink> enrichLink(int handle, String linkId) async {
    if (failEnrich) throw StateError('network offline');
    return super.enrichLink(handle, linkId);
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

  Finder linkMenuForText(String text) {
    final tile = find.ancestor(of: find.text(text), matching: find.byType(ListTile));
    return find.descendant(of: tile, matching: find.byType(PopupMenuButton<String>));
  }

  Finder linkMenuForCard(String text) {
    final card = find.ancestor(of: find.text(text), matching: find.byType(Card));
    return find.descendant(of: card, matching: find.byType(PopupMenuButton<String>));
  }

  Future<void> addLink(WidgetTester tester, String url, {String? notes}) async {
    await tester.tap(find.byKey(const Key('add-link-button')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('link-url')), url);
    if (notes != null) {
      await tester.enterText(find.byKey(const Key('link-notes-field')), notes);
    }
    await tester.tap(find.byKey(const Key('link-save')));
    await tester.pumpAndSettle();
  }

  Future<void> chooseMenu(
    WidgetTester tester,
    Finder menu,
    String label,
  ) async {
    await tester.tap(menu);
    await tester.pumpAndSettle();
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  testWidgets('link actions work across categories, filters, views and favourites',
      (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    final handle = await backend.unlock('vault', 'correct-secret');
    final collections = await seedPrebuiltCollections(backend, handle);
    final personal = collections.firstWhere((c) => c.name == 'Personal');
    await backend.createTag(handle, personal.id, 'watch', '#3F6B5C');
    await backend.setSetting(handle, 'clipboard_clear_seconds', '0');
    await backend.lock(handle);

    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    await unlock(tester);
    await go(tester, VaultSection.links);

    await addLink(tester, 'https://youtu.be/dQw4w9WgXcQ');
    expect(find.text('YouTube video'), findsOneWidget);
    await addLink(tester, 'https://www.youtube.com/playlist?list=PL12345');
    expect(find.text('YouTube playlist'), findsOneWidget);
    await addLink(tester, 'https://example.com/guide');
    expect(find.text('example.com'), findsOneWidget);

    // Kind chips filter the list.
    await tester.tap(find.byKey(const Key('link-filter-youtube_video')));
    await tester.pumpAndSettle();
    expect(find.text('YouTube video'), findsOneWidget);
    expect(find.text('example.com'), findsNothing);

    // An empty category explains itself instead of claiming there are no links.
    await tester.tap(find.byKey(const Key('link-filter-youtube_channel')));
    await tester.pumpAndSettle();
    expect(find.text('No channels saved yet.'), findsOneWidget);

    // Adding a link while a category is selected clears the filter so the new
    // link is visible instead of appearing to be lost.
    await addLink(tester, 'https://www.youtube.com/@jidar');
    expect(find.text('YouTube channel'), findsOneWidget);
    expect(find.text('example.com'), findsOneWidget);
    expect(
      tester.widget<ChoiceChip>(find.byKey(const Key('link-filter-all'))).selected,
      isTrue,
    );

    // Adding a link of another kind while a filter is active also clears it.
    await tester.tap(find.byKey(const Key('link-filter-youtube_video')));
    await tester.pumpAndSettle();
    await addLink(tester, 'https://example.org/new');
    expect(find.text('example.org'), findsOneWidget);
    expect(find.text('YouTube video'), findsOneWidget);

    // Edit title, note and attach a tag from the link menu.
    await chooseMenu(tester, linkMenuForText('example.org'), 'Edit note and tags');
    expect(find.text('Edit link'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('link-title-field')), 'Jidar guide');
    await tester.enterText(find.byKey(const Key('link-note-field')), 'read later');
    await tester.tap(find.byKey(const Key('link-tag-watch')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('link-update')));
    await tester.pumpAndSettle();
    expect(find.text('Edit link'), findsNothing);
    expect(find.text('Jidar guide'), findsOneWidget);
    expect(find.textContaining('watch'), findsWidgets);

    // Favouriting a link shows up in the Favourites section.
    await chooseMenu(tester, linkMenuForText('Jidar guide'), 'Favourite');
    await go(tester, VaultSection.favourites);
    expect(find.text('Jidar guide'), findsOneWidget);
    final favouriteStar = find.descendant(
      of: find.ancestor(of: find.text('Jidar guide'), matching: find.byType(ListTile)),
      matching: find.byType(IconButton),
    );
    expect(favouriteStar, findsOneWidget);
    await tester.tap(favouriteStar);
    await tester.pumpAndSettle();
    expect(find.text('Nothing favourited yet.'), findsOneWidget);

    // Grid view uses the same menu and delete/restore/purge round-trip works.
    await go(tester, VaultSection.links);
    await tester.tap(find.byKey(const Key('links-view-toggle')));
    await tester.pumpAndSettle();
    expect(find.byType(GridView), findsOneWidget);
    await chooseMenu(tester, linkMenuForCard('Jidar guide'), 'Delete');
    expect(find.text('Jidar guide'), findsNothing);

    await go(tester, VaultSection.deleted);
    expect(find.text('Jidar guide'), findsOneWidget);
    final deletedTile = find.ancestor(
      of: find.text('Jidar guide'),
      matching: find.byType(ListTile),
    );
    await tester.tap(find.descendant(of: deletedTile, matching: find.text('Restore')));
    await tester.pumpAndSettle();
    expect(find.text('Jidar guide'), findsNothing);

    await go(tester, VaultSection.links);
    expect(find.text('Jidar guide'), findsOneWidget);
    await chooseMenu(tester, linkMenuForCard('Jidar guide'), 'Delete');
    await go(tester, VaultSection.deleted);
    final deletedAgain = find.ancestor(
      of: find.text('Jidar guide'),
      matching: find.byType(ListTile),
    );
    await tester.tap(
      find.descendant(
        of: deletedAgain,
        matching: find.byIcon(Icons.delete_forever_outlined),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Jidar guide'), findsNothing);
    await go(tester, VaultSection.links);
    expect(find.text('Jidar guide'), findsNothing);
  });

  testWidgets('refresh reports settings and reloads after a failed fetch', (tester) async {
    final backend = _FailingRefreshBackend();
    await backend.createVault('vault', 'correct-secret');
    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    await unlock(tester);
    await go(tester, VaultSection.links);
    await addLink(tester, 'https://example.com/guide');
    expect(find.text('example.com'), findsOneWidget);

    // A failing refresh still reloads the list and reports the failure.
    backend.failEnrich = true;
    final before = backend.linkListCalls;
    await chooseMenu(tester, linkMenuForText('example.com'), 'Refresh details');
    expect(find.textContaining('network offline'), findsWidgets);
    expect(backend.linkListCalls, greaterThan(before));
    backend.failEnrich = false;

    // Turning metadata fetching off is reflected in the hint and the menu toast.
    await go(tester, VaultSection.settings);
    await tester.ensureVisible(find.byKey(const Key('fetch-link-metadata')));
    await tester.tap(find.byKey(const Key('fetch-link-metadata')));
    await tester.pumpAndSettle();
    await go(tester, VaultSection.links);
    expect(find.textContaining('turn it on to refresh details'), findsOneWidget);
    expect(find.textContaining('you can still refresh one from its menu'), findsNothing);
    final countBeforeRefresh = backend.linkListCalls;
    await chooseMenu(tester, linkMenuForText('example.com'), 'Refresh details');
    expect(find.text('Metadata fetching is turned off in Settings.'), findsOneWidget);
    expect(backend.linkListCalls, countBeforeRefresh);
  });

  testWidgets('link copy and open fallback work', (tester) async {
    String? clipboardText;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboardText = (call.arguments as Map)['text'] as String?;
        return null;
      }
      if (call.method == 'Clipboard.getData') {
        return {'text': clipboardText};
      }
      return null;
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/url_launcher'),
            (call) async {
      if (call.method == 'launch' || call.method == 'launchUrl') return false;
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/url_launcher'), null);
    });

    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    final handle = await backend.unlock('vault', 'correct-secret');
    await backend.setSetting(handle, 'clipboard_clear_seconds', '0');
    await backend.lock(handle);
    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    await unlock(tester);
    await go(tester, VaultSection.links);
    await addLink(tester, 'https://example.com/guide');

    await chooseMenu(tester, linkMenuForText('example.com'), 'Copy link');
    expect(clipboardText, 'https://example.com/guide');
    expect(find.text('Link copied.'), findsOneWidget);
    clipboardText = null;
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    // Opening without a browser handler falls back to copying the link.
    final tile = find.ancestor(of: find.text('example.com'), matching: find.byType(ListTile));
    await tester.tap(tile.first);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 750));
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not open the browser'), findsOneWidget);
    expect(clipboardText, 'https://example.com/guide');
  });
}
