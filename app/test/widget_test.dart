import 'package:flutter_test/flutter_test.dart';
import 'package:jidar/fake_backend.dart';
import 'package:jidar/main.dart';
import 'package:material_ui/material_ui.dart';

const _phraseWords = [
  'abandon', 'ability', 'able', 'about', 'above', 'absent', 'absorb', 'abstract',
  'absurd', 'academy', 'access', 'accident', 'account', 'accuse', 'achieve', 'acid',
  'acoustic', 'acquire', 'across', 'act', 'action', 'actor', 'actress', 'adapt',
];

void main() {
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

    expect(find.text('Collections'), findsOneWidget);
    expect(find.text('Files'), findsOneWidget);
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

    expect(find.text('Collections'), findsOneWidget);
  });

  testWidgets('collection switcher creates and selects collections', (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('unlock-passphrase')), 'correct-secret');
    await tester.tap(find.byKey(const Key('unlock-button')));
    await tester.pumpAndSettle();

    // Create the first collection from the sidebar.
    await tester.tap(find.byKey(const Key('new-collection-button')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('collection-name-field')), 'Learning');
    await tester.tap(find.byKey(const Key('collection-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('collection-Learning')), findsOneWidget);

    await tester.tap(find.byKey(const Key('new-collection-button')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('collection-name-field')), 'Work');
    await tester.tap(find.byKey(const Key('collection-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('collection-Work')), findsOneWidget);

    // Switch back to Learning.
    await tester.tap(find.byKey(const Key('collection-Learning')));
    await tester.pumpAndSettle();
    expect(find.text('Learning'), findsWidgets);
  });

  testWidgets('note tags are created, attached and filter the notes list', (tester) async {
    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('unlock-passphrase')), 'correct-secret');
    await tester.tap(find.byKey(const Key('unlock-button')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('new-collection-button')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('collection-name-field')), 'Work');
    await tester.tap(find.byKey(const Key('collection-save')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('section-notes')));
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

    await tester.tap(find.byKey(const Key('new-collection-button')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('collection-name-field')), 'Work');
    await tester.tap(find.byKey(const Key('collection-save')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('section-secrets')));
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

    await tester.tap(find.byKey(const Key('new-collection-button')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('collection-name-field')), 'Personal');
    await tester.tap(find.byKey(const Key('collection-save')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('section-documents')));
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

    await tester.tap(find.byKey(const Key('new-collection-button')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('collection-name-field')), 'Reading');
    await tester.tap(find.byKey(const Key('collection-save')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('section-links')));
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

    Future<void> makeCollection(String name, String noteTitle) async {
      await tester.tap(find.byKey(const Key('new-collection-button')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('collection-name-field')), name);
      await tester.tap(find.byKey(const Key('collection-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('section-notes')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('new-note-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Untitled note').first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('note-title')), noteTitle);
      await tester.pumpAndSettle(const Duration(milliseconds: 900));
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
    }

    await makeCollection('Work', 'Annual budget');
    await makeCollection('Personal', 'Holiday budget');
    expect(find.text('Holiday budget'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('section-search')));
    await tester.tap(find.byKey(const Key('section-search')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('search-field')), 'budget');
    await tester.pumpAndSettle();
    expect(find.text('Annual budget'), findsOneWidget);
    expect(find.text('Holiday budget'), findsOneWidget);
    expect(find.text('Note · Work'), findsOneWidget);
    expect(find.text('Note · Personal'), findsOneWidget);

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
    await tester.tap(find.byKey(const Key('section-smart')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('smart-folder-Budget notes')), findsOneWidget);
    await tester.tap(find.byKey(const Key('run-smart-folder-Budget notes')));
    await tester.pumpAndSettle();
    expect(find.text('Holiday budget'), findsOneWidget);

    // Recently added lists items from both collections.
    await tester.ensureVisible(find.byKey(const Key('section-recent')));
    await tester.tap(find.byKey(const Key('section-recent')));
    await tester.pumpAndSettle();
    expect(find.text('Annual budget'), findsOneWidget);
    expect(find.text('Holiday budget'), findsOneWidget);

    // Quick open finds a hit as you type.
    await tester.ensureVisible(find.byKey(const Key('section-search')));
    await tester.tap(find.byKey(const Key('section-search')));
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

    await tester.tap(find.byKey(const Key('new-collection-button')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('collection-name-field')), 'Notes');
    await tester.tap(find.byKey(const Key('collection-save')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('section-notes')));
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
}

