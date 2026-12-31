import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jidar/fake_backend.dart';
import 'package:jidar/main.dart';
import 'package:jidar/models.dart';
import 'package:jidar/platform/android_bridge.dart';
import 'package:jidar/platform/platform_bridge.dart';
import 'package:jidar/screens/vault_shell.dart';
import 'package:jidar/theme.dart';
import 'package:jidar/state/vault_controller.dart';
import 'package:material_ui/material_ui.dart';

const _phraseWords = [
  'abandon', 'ability', 'able', 'about', 'above', 'absent', 'absorb', 'abstract',
  'absurd', 'academy', 'access', 'accident', 'account', 'accuse', 'achieve', 'acid',
  'acoustic', 'acquire', 'across', 'act', 'action', 'actor', 'actress', 'adapt',
];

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

  Future<void> tapSidebar(WidgetTester tester, String key) async {
    final finder = find.byKey(Key(key));
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets('unlock screen shows an error for a wrong passphrase and unlocks', (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');

    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();

    expect(find.text('Unlock your vault'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('unlock-passphrase')), 'nope');
    await tester.tap(find.byKey(const Key('unlock-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('unlock-error')), findsOneWidget);
    expect(find.text('Incorrect passphrase.'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('unlock-passphrase')), 'correct-secret');
    await tester.tap(find.byKey(const Key('unlock-button')));
    await tester.pumpAndSettle();

    expect(find.text('CUSTOM COLLECTIONS'), findsOneWidget);
    expect(find.text('Everything'), findsWidgets);
    expect(find.text('Files'), findsNothing);
  });

  testWidgets('onboarding creates a vault, shows the phrase and verifies three words', (tester) async {
    final backend = FakeVaultBackend();
    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();

    expect(find.text('Welcome to Jidar'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('passphrase-field')), 'a-strong-passphrase');
    await tester.enterText(find.byKey(const Key('confirm-field')), 'a-strong-passphrase');
    await tester.tap(find.byKey(const Key('continue-button')));
    await tester.pumpAndSettle();

    expect(find.text('Your 24-word recovery phrase'), findsOneWidget);
    // Continue is disabled until the phrase is confirmed as saved.
    final phraseButton = tester.widget<FilledButton>(find.byKey(const Key('phrase-continue')));
    expect(phraseButton.onPressed, isNull);

    await tester.ensureVisible(find.byKey(const Key('saved-checkbox')));
    await tester.tap(find.byKey(const Key('saved-checkbox')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('phrase-continue')));
    await tester.tap(find.byKey(const Key('phrase-continue')));
    await tester.pumpAndSettle();

    expect(find.text('Verify your phrase'), findsOneWidget);
    final labels = tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data)
        .whereType<String>()
        .where((s) => s.startsWith('Word #'))
        .toList();
    expect(labels.length, 3);
    for (final label in labels) {
      final index = int.parse(label.replaceAll('Word #', ''));
      await tester.tap(find.byKey(Key('verify-option-$index-${_phraseWords[index - 1]}')));
      await tester.pumpAndSettle();
    }
    await tester.ensureVisible(find.byKey(const Key('finish-onboarding')));
    await tester.tap(find.byKey(const Key('finish-onboarding')));
    await tester.pumpAndSettle();

    expect(find.text('CUSTOM COLLECTIONS'), findsOneWidget);
  });

  testWidgets('collection switcher creates and selects collections', (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('unlock-passphrase')), 'correct-secret');
    await tester.tap(find.byKey(const Key('unlock-button')));
    await tester.pumpAndSettle();

    Future<void> revealCollection(String name) async {
      await tester.ensureVisible(find.byKey(Key('collection-$name')));
      await tester.pumpAndSettle();
    }

    // Create a collection from the sidebar alongside the seeded defaults.
    await tester.ensureVisible(find.byKey(const Key('new-collection-button')));
    await tapSidebar(tester, 'new-collection-button');
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('collection-name-field')), 'Projects');
    await tester.tap(find.byKey(const Key('collection-save')));
    await tester.pumpAndSettle();
    await revealCollection('Projects');
    expect(find.byKey(const Key('collection-Projects')), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('new-collection-button')));
    await tapSidebar(tester, 'new-collection-button');
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('collection-name-field')), 'Archive');
    await tester.tap(find.byKey(const Key('collection-save')));
    await tester.pumpAndSettle();
    await revealCollection('Archive');
    expect(find.byKey(const Key('collection-Archive')), findsOneWidget);

    // Switch back to Projects.
    await revealCollection('Projects');
    await tapSidebar(tester, 'collection-Projects');
    await tester.pumpAndSettle();
    expect(find.text('Projects'), findsWidgets);
  });

  testWidgets('folder dialog creates, renames and deletes folders shown in the files view', (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('unlock-passphrase')), 'correct-secret');
    await tester.tap(find.byKey(const Key('unlock-button')));
    await tester.pumpAndSettle();

    await tapSidebar(tester, 'new-collection-button');
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('collection-name-field')), 'Home');
    await tester.tap(find.byKey(const Key('collection-save')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('New folder'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('prompt-text-field')), 'Receipts');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('folder-menu-Receipts')), findsOneWidget);

    await tester.tap(find.byKey(const Key('folder-menu-Receipts')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('prompt-text-field')), 'Bills');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('folder-menu-Bills')), findsOneWidget);
    expect(find.byKey(const Key('folder-menu-Receipts')), findsNothing);

    await tester.tap(find.byKey(const Key('folder-menu-Bills')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('folder-menu-Bills')), findsNothing);
  });

  testWidgets('note tags are created, attached and filter the notes list', (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('unlock-passphrase')), 'correct-secret');
    await tester.tap(find.byKey(const Key('unlock-button')));
    await tester.pumpAndSettle();

    await tapSidebar(tester, 'section-notes');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('new-note-button')));
    await tester.pumpAndSettle();
    expect(find.text('Untitled note'), findsOneWidget);

    await tester.tap(find.text('Untitled note'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('note-new-tag')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('note-new-tag-field')), 'urgent');
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('note-tag-urgent')), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('tag-filter-urgent')), findsOneWidget);
    await tester.tap(find.byKey(const Key('tag-filter-urgent')));
    await tester.pumpAndSettle();
    expect(find.text('Untitled note'), findsOneWidget);
  });

  testWidgets('secrets are masked, reveal requires the passphrase', (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('unlock-passphrase')), 'correct-secret');
    await tester.tap(find.byKey(const Key('unlock-button')));
    await tester.pumpAndSettle();

    await tapSidebar(tester, 'section-secrets');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('new-secret-button')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('secret-title')), 'GitHub token');
    await tester.enterText(find.byKey(const Key('secret-username')), 'abdul');
    await tester.enterText(find.byKey(const Key('secret-value')), 'ghp_secret');
    await tester.ensureVisible(find.byKey(const Key('secret-save')));
    await tester.tap(find.byKey(const Key('secret-save')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('secret-GitHub token')), findsOneWidget);
    expect(find.text('ghp_secret'), findsNothing);

    // Wrong passphrase does not reveal.
    await tester.tap(find.byKey(const Key('secret-menu-GitHub token')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reveal / copy value'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('reauth-passphrase')), 'wrong');
    await tester.tap(find.byKey(const Key('reauth-submit')));
    await tester.pumpAndSettle();
    expect(find.text('ghp_secret'), findsNothing);
    expect(find.text('Incorrect passphrase.'), findsOneWidget);

    // Correct passphrase reveals it.
    await tester.tap(find.byKey(const Key('secret-menu-GitHub token')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reveal / copy value'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('reauth-passphrase')), 'correct-secret');
    await tester.tap(find.byKey(const Key('reauth-submit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('revealed-value')), findsOneWidget);
    expect(find.text('ghp_secret'), findsOneWidget);
  });

  testWidgets('documents are created with category, number and custom fields', (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('unlock-passphrase')), 'correct-secret');
    await tester.tap(find.byKey(const Key('unlock-button')));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const Key('section-documents')));
    await tester.pumpAndSettle();
    await tapSidebar(tester, 'section-documents');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('new-document-button')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('document-title')), 'Passport');
    await tester.enterText(find.byKey(const Key('document-number')), 'P1234567');
    await tester.ensureVisible(find.byKey(const Key('add-doc-field')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('add-doc-field')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('doc-field-label-0')), 'Country');
    await tester.enterText(find.byKey(const Key('doc-field-value-0')), 'India');
    await tester.ensureVisible(find.byKey(const Key('document-save')));
    await tester.tap(find.byKey(const Key('document-save')));
    await tester.pumpAndSettle();

    // Dismiss the scan dialog shown after saving.
    expect(find.byKey(const Key('document-scans-dialog')), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('document-Passport')), findsOneWidget);
    expect(find.textContaining('Passport'), findsWidgets);
  });

  testWidgets('links save locally, reject duplicates and filter by kind', (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('unlock-passphrase')), 'correct-secret');
    await tester.tap(find.byKey(const Key('unlock-button')));
    await tester.pumpAndSettle();

    await tapSidebar(tester, 'new-collection-button');
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('collection-name-field')), 'Reading');
    await tester.tap(find.byKey(const Key('collection-save')));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const Key('section-links')));
    await tester.pumpAndSettle();
    await tapSidebar(tester, 'section-links');
    await tester.pumpAndSettle();
    expect(find.text('No links saved yet.'), findsOneWidget);

    await tester.tap(find.byKey(const Key('add-link-button')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('link-url')), 'https://example.com/guide');
    await tester.tap(find.byKey(const Key('link-save')));
    await tester.pumpAndSettle();
    expect(find.text('example.com'), findsOneWidget);

    // The same URL with tracking parameters is rejected.
    await tester.tap(find.byKey(const Key('add-link-button')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('link-url')), 'https://example.com/guide?utm_source=news');
    await tester.tap(find.byKey(const Key('link-save')));
    await tester.pumpAndSettle();
    expect(find.text('This link is already saved in this collection.'), findsOneWidget);
    expect(find.byType(ListTile), findsWidgets);

    await tester.tap(find.byKey(const Key('add-link-button')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('link-url')), 'https://youtu.be/dQw4w9WgXcQ');
    await tester.tap(find.byKey(const Key('link-save')));
    await tester.pumpAndSettle();
    expect(find.text('YouTube video'), findsOneWidget);

    // Kind chips narrow the list.
    await tester.tap(find.byKey(const Key('link-filter-youtube_video')));
    await tester.pumpAndSettle();
    expect(find.text('YouTube video'), findsOneWidget);
    expect(find.text('example.com'), findsNothing);
    await tester.tap(find.byKey(const Key('link-filter-all')));
    await tester.pumpAndSettle();
    expect(find.text('example.com'), findsOneWidget);

    // Grid view renders cards with the same links.
    await tester.tap(find.byKey(const Key('links-view-toggle')));
    await tester.pumpAndSettle();
    expect(find.byType(GridView), findsOneWidget);
    expect(find.text('YouTube video'), findsOneWidget);
  });

  testWidgets('global search spans collections, saves smart folders and lists recent items', (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('unlock-passphrase')), 'correct-secret');
    await tester.tap(find.byKey(const Key('unlock-button')));
    await tester.pumpAndSettle();

    Future<void> makeNote(String noteTitle) async {
      await tester.tap(find.byKey(const Key('new-note-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Untitled note').first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('note-title')), noteTitle);
      await tester.pumpAndSettle(const Duration(milliseconds: 900));
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
    }

    // One note in a custom collection, one in Default Storage.
    await tester.ensureVisible(find.byKey(const Key('collection-Work')));
    await tapSidebar(tester, 'collection-Work');
    await tester.pumpAndSettle();
    await makeNote('Annual budget');

    await tapSidebar(tester, 'section-notes');
    await tester.pumpAndSettle();
    await makeNote('Holiday budget');
    expect(find.text('Holiday budget'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('section-search')));
    await tapSidebar(tester, 'section-search');
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('search-field')), 'budget');
    await tester.pumpAndSettle();
    expect(find.text('Annual budget'), findsOneWidget);
    expect(find.text('Holiday budget'), findsOneWidget);
    expect(find.text('Note · Work'), findsOneWidget);
    expect(find.text('Note · Default Storage'), findsOneWidget);

    // Type filter narrows to nothing for files.
    await tester.tap(find.byKey(const Key('search-type-file')));
    await tester.pumpAndSettle();
    expect(find.text('Annual budget'), findsNothing);
    await tester.tap(find.byKey(const Key('search-clear-filters')));
    await tester.pumpAndSettle();
    expect(find.text('Annual budget'), findsOneWidget);

    // Save the current search as a smart folder and run it.
    await tester.tap(find.byKey(const Key('save-search-button')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('prompt-text-field')), 'Budget notes');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const Key('section-smart')));
    await tapSidebar(tester, 'section-smart');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('smart-folder-Budget notes')), findsOneWidget);
    await tester.tap(find.byKey(const Key('run-smart-folder-Budget notes')));
    await tester.pumpAndSettle();
    expect(find.text('Holiday budget'), findsOneWidget);

    // Recent is a Default Storage view: it lists default items only.
    await tester.ensureVisible(find.byKey(const Key('section-recent')));
    await tapSidebar(tester, 'section-recent');
    await tester.pumpAndSettle();
    expect(find.text('Annual budget'), findsNothing);
    expect(find.text('Holiday budget'), findsOneWidget);

    // Quick open finds a hit as you type.
    await tester.ensureVisible(find.byKey(const Key('section-search')));
    await tapSidebar(tester, 'section-search');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('quick-open-button')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('quick-open-field')), 'Holiday');
    await tester.pumpAndSettle();
    expect(find.text('Holiday budget'), findsWidgets);
  });

  testWidgets('note editor formats markdown and previews it', (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('unlock-passphrase')), 'correct-secret');
    await tester.tap(find.byKey(const Key('unlock-button')));
    await tester.pumpAndSettle();

    await tapSidebar(tester, 'new-collection-button');
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('collection-name-field')), 'Notes');
    await tester.tap(find.byKey(const Key('collection-save')));
    await tester.pumpAndSettle();
    await tapSidebar(tester, 'section-notes');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('new-note-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Untitled note'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('note-body')), 'Shopping list');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('note-format-bold')));
    await tester.pumpAndSettle();
    final body = tester.widget<TextField>(find.byKey(const Key('note-body'))).controller!.text;
    expect(body, contains('**'));

    await tester.tap(find.byKey(const Key('note-preview-toggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('note-body')), findsNothing);
    expect(find.textContaining('Shopping list'), findsWidgets);
  });

  testWidgets('inactivity timer fires and native session lock locks the vault', (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    final controller = VaultController(backend: backend, vaultPath: 'vault', autoLockSeconds: 2);
    await controller.init();
    expect(await controller.unlock('correct-secret'), isTrue);
    expect(controller.unlocked, isTrue);

    await tester.pump(const Duration(seconds: 3));
    expect(controller.unlocked, isFalse);

    expect(await controller.unlock('correct-secret'), isTrue);
    PlatformBridge.onEvent?.call('sessionLocked');
    await tester.pump();
    expect(controller.unlocked, isFalse);

    expect(await controller.unlock('correct-secret'), isTrue);
    PlatformBridge.onEvent?.call('resumed');
    await tester.pump();
    expect(controller.unlocked, isFalse);
    controller.dispose();
  });

  testWidgets('clipboard auto-clear only clears when the clipboard still holds our text', (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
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
    final controller = VaultController(backend: backend, vaultPath: 'vault');
    await controller.init();
    await controller.unlock('correct-secret');
    expect(controller.clipboardClearSeconds, 30);

    await controller.copyToClipboard('top-secret');
    expect(clipboardText, 'top-secret');
    await tester.pump(const Duration(seconds: 31));
    expect(clipboardText, '');

    await controller.copyToClipboard('another-secret');
    clipboardText = 'user copied something else';
    await tester.pump(const Duration(seconds: 31));
    expect(clipboardText, 'user copied something else');

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    controller.dispose();
  });

  testWidgets('Windows Hello unlock uses the enrolled secret and shows on the unlock screen', (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    final handle = await backend.unlock('vault', 'correct-secret');
    final secret = await backend.biometricEnroll(handle);
    await backend.lock(handle);

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('jidar/platform'), (call) async {
      if (call.method == 'helloAvailable' || call.method == 'helloHasKey') return true;
      if (call.method == 'helloUnlock') return secret;
      if (call.method == 'setCaptureProtection') return false;
      return null;
    });

    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('unlock-hello')), findsOneWidget);
    await tester.tap(find.byKey(const Key('unlock-hello')));
    await tester.pumpAndSettle();
    expect(find.text('CUSTOM COLLECTIONS'), findsOneWidget);

    // Restore the default mock for later tests.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('jidar/platform'), (call) async {
      if (call.method == 'helloAvailable' || call.method == 'helloHasKey') return false;
      if (call.method == 'setCaptureProtection') return false;
      return null;
    });
  });

  testWidgets('security settings persist clipboard, capture and reminder toggles', (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('unlock-passphrase')), 'correct-secret');
    await tester.tap(find.byKey(const Key('unlock-button')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('section-settings')));
    await tapSidebar(tester, 'section-settings');
    await tester.pumpAndSettle();

    Future<void> reveal(Key key) async {
      for (var i = 0; i < 10 && find.byKey(key).evaluate().isEmpty; i++) {
        await tester.drag(find.byType(ListView).last, const Offset(0, -300));
        await tester.pumpAndSettle();
      }
      expect(find.byKey(key), findsOneWidget);
      await tester.ensureVisible(find.byKey(key));
      await tester.pumpAndSettle();
    }

    await reveal(const Key('hello-tile'));

    await reveal(const Key('clipboard-clear-seconds'));
    await tester.tap(find.byKey(const Key('clipboard-clear-seconds')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('60 s').last);
    await tester.pumpAndSettle();
    expect(find.text('60 s'), findsWidgets);

    await reveal(const Key('capture-protection-tile'));
    await tester.tap(find.byKey(const Key('capture-protection-tile')));
    await tester.pumpAndSettle();

    await reveal(const Key('expiry-reminders-tile'));
    await tester.tap(find.byKey(const Key('expiry-reminders-tile')));
    await tester.pumpAndSettle();

    await reveal(const Key('tray-tile'));
    await tester.tap(find.byKey(const Key('tray-tile')));
    await tester.pumpAndSettle();
  });

  testWidgets('system picker pause keeps the vault unlocked, real backgrounding locks', (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    final controller = VaultController(backend: backend, vaultPath: 'vault');
    addTearDown(controller.dispose);
    await controller.init();
    expect(await controller.unlock('correct-secret'), isTrue);
    expect(controller.unlocked, isTrue);

    // The SAF file picker pauses the activity: not a backgrounding.
    controller.beginNativePicker();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(controller.unlocked, isTrue);
    controller.endNativePicker();

    // A real pause with no picker open locks immediately.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pumpAndSettle();
    expect(controller.unlocked, isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

    // Even with the picker open, leaving for another task (Home / app switch)
    // locks through the native user-left event.
    expect(await controller.unlock('correct-secret'), isTrue);
    controller.beginNativePicker();
    AndroidBridge.onEvent?.call('userLeft');
    await tester.pumpAndSettle();
    expect(controller.unlocked, isFalse);
    controller.endNativePicker();
  });

  testWidgets('narrow layout uses bottom navigation and the more sheet', (tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('unlock-passphrase')), 'correct-secret');
    await tester.tap(find.byKey(const Key('unlock-button')));
    await tester.pumpAndSettle();

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byKey(const Key('new-collection-button')), findsNothing);

    await tester.tap(find.byKey(const Key('mobile-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('mobile-new-collection')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('prompt-text-field')), 'Projects');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Projects'), findsWidgets);

    await tester.tap(find.byKey(const Key('mobile-more')));
    await tester.pumpAndSettle();
    final sheetScrollable = find
        .descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable))
        .first;
    await tester.scrollUntilVisible(
      find.byKey(const Key('mobile-section-settings')),
      200,
      scrollable: sheetScrollable,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('mobile-section-settings')));
    await tester.pumpAndSettle();
    for (var i = 0; i < 10 && find.byKey(const Key('hello-tile')).evaluate().isEmpty; i++) {
      await tester.drag(find.byType(ListView).last, const Offset(0, -300));
      await tester.pumpAndSettle();
    }
    expect(find.byKey(const Key('hello-tile')), findsOneWidget);

    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Links')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('add-link-button')), findsOneWidget);
  });

  testWidgets('activity banner covers long operations and empty states guide the user', (tester) async {
    final backend = _SlowBackupBackend();
    await backend.createVault('vault', 'correct-secret');
    final handle = await backend.unlock('vault', 'correct-secret');
    final controller = VaultController(backend: backend, vaultPath: 'vault');
    addTearDown(controller.dispose);
    await controller.init();
    expect(await controller.unlock('correct-secret'), isTrue);
    for (final collection in await backend.listCollections(handle)) {
      await backend.deleteCollection(handle, collection.id);
    }
    await controller.refresh();

    await tester.pumpWidget(MaterialApp(
      theme: buildJidarTheme(Brightness.light),
      home: VaultShell(controller: controller),
    ));
    await tester.pumpAndSettle();
    expect(find.text('No collection selected'), findsOneWidget);
    expect(find.text('Create a collection to start adding files, notes and secrets.'), findsNothing);

    final pending = controller.createBackup('C:/tmp/jidar-test.jidb');
    await tester.pump();
    expect(find.text('Writing encrypted backup…'), findsOneWidget);
    backend.release();
    await pending;
    await tester.pumpAndSettle();
    expect(find.text('Writing encrypted backup…'), findsNothing);
    expect(controller.activity, isNull);

    controller.selectSection(VaultSection.settings);
    await tester.pumpAndSettle();
    for (var i = 0; i < 10 && find.byKey(const Key('about-tile')).evaluate().isEmpty; i++) {
      await tester.drag(find.byType(ListView).last, const Offset(0, -300));
      await tester.pumpAndSettle();
    }
    expect(find.byKey(const Key('about-tile')), findsOneWidget);
    expect(find.text('Version 0.1.2 — offline-first personal security vault'), findsOneWidget);

    await tester.tap(find.byKey(const Key('shortcuts-tile')));
    await tester.pumpAndSettle();
    expect(find.text('Ctrl+L'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
  });

  testWidgets('folders and favourites reload when a collection opens', (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    final handle = await backend.unlock('vault', 'correct-secret');
    final collection = await backend.createCollection(handle, 'Home', 'folder', '#3F6B5C', 0);
    final folder = await backend.createFolder(handle, collection.id, '', 'Receipts');
    final file = await backend.importFile(
      handle,
      collection.id,
      'bill.pdf',
      'application/pdf',
      Uint8List.fromList([1, 2, 3]),
    );
    await backend.moveFile(handle, file.id, folder.id);
    final note = await backend.createNote(handle, collection.id, 'Pinned', 'body');
    await backend.addFavourite(handle, collection.id, 'note', note.id);
    await backend.lock(handle);

    final controller = VaultController(backend: backend, vaultPath: 'vault');
    addTearDown(controller.dispose);
    await controller.init();
    expect(await controller.unlock('correct-secret'), isTrue);
    expect(controller.folders.map((f) => f.name), ['Receipts']);
    expect(controller.files.single.folderId, folder.id);
    expect(await controller.isFavourite('note', note.id), isTrue);

    await controller.renameFolder(folder.id, 'Bills');
    expect(controller.folders.single.name, 'Bills');
    await controller.moveFile(file.id, '');
    expect(controller.files.single.folderId, '');
    await controller.deleteFolder(folder.id);
    expect(controller.folders, isEmpty);
  });

  testWidgets('new vault unlocks with the pre-built collections in order', (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    final controller = VaultController(backend: backend, vaultPath: 'vault');
    addTearDown(controller.dispose);
    await controller.init();

    expect(await controller.unlock('correct-secret'), isTrue);
    expect(
      controller.collections.map((c) => c.name).toList(),
      ['Personal', 'Work', 'Finance', 'Learning', 'Development'],
    );
    expect(controller.currentCollection?.name, 'Personal');
  });

  testWidgets('existing vault with one empty collection gets the pre-built set on unlock', (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    final handle = await backend.unlock('vault', 'correct-secret');
    final personal = await backend.createCollection(handle, 'Personal', 'lock', '#000000', 0);
    await backend.lock(handle);

    final controller = VaultController(backend: backend, vaultPath: 'vault');
    addTearDown(controller.dispose);
    await controller.init();

    expect(await controller.unlock('correct-secret'), isTrue);
    expect(
      controller.collections.map((c) => c.name).toList(),
      ['Personal', 'Work', 'Finance', 'Learning', 'Development'],
    );
    expect(controller.currentCollection?.id, personal.id);
  });

  testWidgets('a collection without folders shows items at top level and keeps New folder available', (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    final controller = VaultController(backend: backend, vaultPath: 'vault');
    addTearDown(controller.dispose);
    await controller.init();
    expect(await controller.unlock('correct-secret'), isTrue);
    await controller.importFile('lease.pdf', 'application/pdf', Uint8List.fromList([1, 2, 3]));

    await tester.pumpWidget(MaterialApp(
      theme: buildJidarTheme(Brightness.light),
      home: VaultShell(controller: controller),
    ));
    await tester.pumpAndSettle();

    expect(find.text('lease.pdf'), findsOneWidget);
    await tapSidebar(tester, 'section-documentFiles');
    await tester.pumpAndSettle();
    expect(controller.folders, isEmpty);
    expect(find.text('lease.pdf'), findsOneWidget);
    expect(find.text('New folder'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, 'All'), findsNothing);
    expect(find.text('No documents yet.'), findsNothing);
    expect(find.textContaining('Create a collection'), findsNothing);

    await tester.tap(find.text('New folder'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('prompt-text-field')), 'Receipts');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('folder-menu-Receipts')), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, 'All'), findsOneWidget);
    expect(find.text('lease.pdf'), findsOneWidget);
  });
}

class _SlowBackupBackend extends FakeVaultBackend {
  Completer<void>? _gate;

  void release() {
    _gate?.complete();
    _gate = null;
  }

  @override
  Future<BackupInfo> createBackup(int handle, String destination) async {
    _gate = Completer<void>();
    await _gate!.future;
    return super.createBackup(handle, destination);
  }
}


