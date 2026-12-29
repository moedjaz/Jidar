import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:jidar/main.dart';
import 'package:jidar/platform/platform_bridge.dart';
import 'package:jidar/rust_backend.dart';
import 'package:material_ui/material_ui.dart';

Future<void> pumpUntil(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 90),
}) async {
  final end = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 100));
    if (finder.evaluate().isNotEmpty) return;
  }
  throw TestFailure('Timed out waiting for $finder');
}

Future<void> pumpUntilGone(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 90),
}) async {
  final end = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 100));
    if (finder.evaluate().isEmpty) return;
  }
  throw TestFailure('Timed out waiting for $finder to disappear');
}

/// End-to-end test against the real Rust core on Windows.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('onboarding, unlock, collections, files, notes, backup and restore', (tester) async {
    await RustLib.init();
    final tmp = Directory.systemTemp.createTempSync('jidar-e2e-');
    final vaultPath = '${tmp.path}${Platform.pathSeparator}vault';
    const passphrase = 'jidar-e2e-passphrase';

    await tester.pumpWidget(JidarApp(backend: RustVaultBackend(), vaultPath: vaultPath));
    await tester.pump(const Duration(milliseconds: 200));

    // Onboarding: passphrase.
    await pumpUntil(tester, find.byKey(const Key('passphrase-field')));
    await tester.enterText(find.byKey(const Key('passphrase-field')), passphrase);
    await tester.enterText(find.byKey(const Key('confirm-field')), passphrase);
    await tester.tap(find.byKey(const Key('continue-button')));
    await pumpUntil(tester, find.text('Your 24-word recovery phrase'));

    // Recovery phrase: read the 24 words from the chips.
    final words = <String>[];
    for (final widget in tester.widgetList<Text>(find.byType(Text))) {
      final data = widget.data;
      if (data == null) continue;
      final match = RegExp(r'^\d+\. ([a-z]+)$').firstMatch(data);
      if (match != null) words.add(match.group(1)!);
    }
    expect(words.length, 24);

    await tester.ensureVisible(find.byKey(const Key('saved-checkbox')));
    await tester.tap(find.byKey(const Key('saved-checkbox')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('phrase-continue')));
    await tester.tap(find.byKey(const Key('phrase-continue')));
    await pumpUntil(tester, find.text('Verify your phrase'));

    // Word verification.
    final labels = tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data)
        .whereType<String>()
        .where((s) => s.startsWith('Word #'))
        .toList();
    expect(labels.length, 3);
    for (final label in labels) {
      final index = int.parse(label.replaceAll('Word #', ''));
      final option = find.byKey(Key('verify-option-$index-${words[index - 1]}'));
      await tester.ensureVisible(option);
      await tester.tap(option);
      await tester.pump();
    }
    await tester.ensureVisible(find.byKey(const Key('finish-onboarding')));
    await tester.tap(find.byKey(const Key('finish-onboarding')));
    await pumpUntil(tester, find.text('Collections'), timeout: const Duration(seconds: 180));

    // Create a collection through the sidebar alongside the seeded defaults.
    await tester.tap(find.byKey(const Key('new-collection-button')));
    await pumpUntil(tester, find.byKey(const Key('collection-name-field')));
    await tester.enterText(find.byKey(const Key('collection-name-field')), 'Projects');
    await tester.tap(find.byKey(const Key('collection-save')));
    await pumpUntil(tester, find.byKey(const Key('collection-Projects')));

    // Lock, then unlock again with the passphrase.
    await tester.tap(find.byTooltip('Lock vault'));
    await pumpUntil(tester, find.text('Unlock your vault'));
    await tester.enterText(find.byKey(const Key('unlock-passphrase')), passphrase);
    await tester.tap(find.byKey(const Key('unlock-button')));
    await pumpUntil(tester, find.text('Collections'), timeout: const Duration(seconds: 120));
    expect(find.byKey(const Key('collection-Projects')), findsOneWidget);

    // The New folder dialog stores a folder and it appears in the Files view.
    await tester.tap(find.text('New folder'));
    await pumpUntil(tester, find.byKey(const Key('prompt-text-field')));
    await tester.enterText(find.byKey(const Key('prompt-text-field')), 'Receipts');
    await tester.tap(find.text('Save'));
    await pumpUntil(tester, find.byKey(const Key('folder-menu-Receipts')));

    await tester.tap(find.byKey(const Key('folder-menu-Receipts')));
    await pumpUntil(tester, find.text('Rename'));
    await tester.tap(find.text('Rename'));
    await pumpUntil(tester, find.byKey(const Key('prompt-text-field')));
    await tester.enterText(find.byKey(const Key('prompt-text-field')), 'Bills');
    await tester.tap(find.text('Save'));
    await pumpUntil(tester, find.byKey(const Key('folder-menu-Bills')));
    expect(find.byKey(const Key('folder-menu-Receipts')), findsNothing);

    await tester.tap(find.byKey(const Key('folder-menu-Bills')));
    await pumpUntil(tester, find.text('Delete'));
    await tester.tap(find.text('Delete'));
    await pumpUntilGone(tester, find.byKey(const Key('folder-menu-Bills')));

    // Files, folders, notes, tags and backups directly through the bridge.
    final backend = RustVaultBackend();
    final handle = await backend.unlock(vaultPath, passphrase);
    final collections = await backend.listCollections(handle);
    expect(
      collections.map((c) => c.name).toList(),
      ['Personal', 'Work', 'Finance', 'Learning', 'Development', 'Projects'],
    );
    final collection = collections.firstWhere((c) => c.name == 'Projects');

    final folder = await backend.createFolder(handle, collection.id, '', 'Warranty');
    expect(folder.parentId, '');
    expect(
      (await backend.listFolders(handle, collection.id)).map((f) => f.name),
      contains('Warranty'),
    );
    final temporary = await backend.createFolder(handle, collection.id, '', 'Temporary');
    await backend.deleteFolder(handle, temporary.id);
    expect(
      (await backend.listFolders(handle, collection.id)).map((f) => f.id),
      isNot(contains(temporary.id)),
    );
    await backend.renameFolder(handle, folder.id, 'Insurance');
    expect(
      (await backend.listFolders(handle, collection.id)).single.name,
      'Insurance',
    );

    final data = List<int>.generate(2 * 1024 * 1024 + 17, (i) => i % 251);
    final file = await backend.importFile(
      handle,
      collection.id,
      'payload.bin',
      'application/octet-stream',
      Uint8List.fromList(data),
    );
    final read = await backend.readFile(handle, file.id);
    expect(read.length, data.length);
    expect(read[12345], data[12345]);

    await backend.moveFile(handle, file.id, folder.id);
    expect((await backend.listFiles(handle, collection.id)).single.folderId, folder.id);

    final note = await backend.createNote(handle, collection.id, 'First note', 'secret body');
    final tag = await backend.createTag(handle, collection.id, 'urgent', '#C2453D');
    await backend.addNoteTag(handle, note.id, tag.id);
    final pairs = await backend.listNoteTags(handle, collection.id);
    expect(pairs.single.tagId, tag.id);
    await backend.updateNote(handle, note.id, 'First note', 'updated body');

    final link = await backend.addLink(
      handle,
      collection.id,
      folderId: '',
      url: 'https://youtu.be/dQw4w9WgXcQ?si=share',
      notes: 'watch later',
    );
    expect(link.kind, 'youtube_video');
    expect(link.url, 'https://www.youtube.com/watch?v=dQw4w9WgXcQ');
    expect(link.status, 'pending');
    var duplicateRejected = false;
    try {
      await backend.addLink(
        handle,
        collection.id,
        folderId: '',
        url: 'https://m.youtube.com/watch?v=dQw4w9WgXcQ&list=PL1',
        notes: '',
      );
    } catch (_) {
      duplicateRejected = true;
    }
    expect(duplicateRejected, isTrue);
    await backend.setSetting(handle, 'fetch_link_metadata', 'false');
    expect(await backend.getSetting(handle, 'fetch_link_metadata', 'true'), 'false');
    await backend.setSetting(handle, 'fetch_link_metadata', 'true');

    // Native Windows bridge answers the Hello capability probe and capture toggle.
    expect(await PlatformBridge.helloAvailable(), isA<bool>());
    expect(await PlatformBridge.setCaptureProtection(true), isTrue);
    await PlatformBridge.setCaptureProtection(false);
    await PlatformBridge.setTrayEnabled(true);
    await PlatformBridge.setTrayEnabled(false);
    final probe = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==');
    final decoded = await PlatformBridge.decodeImageToPng(Uint8List.fromList(probe));
    expect(decoded, isNotNull);
    expect(decoded!.length, greaterThan(8));

    final smart = await backend.createSmartFolder(
      handle,
      collection.id,
      name: 'Budget notes',
      query: 'First note',
      types: const ['note'],
      tagIds: const [],
      days: 0,
      favouritesOnly: false,
    );
    final smartHits = await backend.runSmartFolder(handle, smart.id);
    expect(smartHits.single.title, 'First note');
    expect(smartHits.single.itemType, 'note');
    final globalHits = await backend.searchGlobal(handle, query: 'First note');
    expect(globalHits.single.collectionId, collection.id);
    expect(globalHits.single.collectionName, isNotEmpty);
    final recent = await backend.recentItems(handle, 5);
    expect(recent, isNotEmpty);
    await backend.deleteSmartFolder(handle, smart.id);
    expect(await backend.listSmartFolders(handle, collection.id), isEmpty);

    final backupPath = '${tmp.path}${Platform.pathSeparator}backup.jbkp';
    final info = await backend.createBackup(handle, backupPath);
    expect(info.entryCount, greaterThanOrEqualTo(4));
    final summary = await backend.verifyBackup(backupPath, passphrase);
    expect(summary.entryCount, info.entryCount);

    final restoredPath = '${tmp.path}${Platform.pathSeparator}restored';
    await backend.restoreBackup(backupPath, restoredPath, passphrase);
    await backend.lock(handle);

    final restoredHandle = await backend.unlock(restoredPath, passphrase);
    final restoredFolders = await backend.listFolders(restoredHandle, collection.id);
    expect(restoredFolders.single.id, folder.id);
    expect(restoredFolders.single.name, 'Insurance');
    final restoredFiles = await backend.listFiles(restoredHandle, collection.id);
    expect(restoredFiles.single.name, 'payload.bin');
    expect(restoredFiles.single.folderId, folder.id);
    final restoredBytes = await backend.readFile(restoredHandle, restoredFiles.single.id);
    expect(restoredBytes.length, data.length);
    final restoredNotes = await backend.listNotes(restoredHandle, collection.id);
    expect(restoredNotes.single.body, 'updated body');
    final restoredLinks = await backend.listLinks(restoredHandle, collection.id);
    expect(restoredLinks.single.url, 'https://www.youtube.com/watch?v=dQw4w9WgXcQ');
    expect(restoredLinks.single.notes, 'watch later');
    await backend.lock(restoredHandle);
  });
}
