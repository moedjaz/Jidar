import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:jidar/collection_seeds.dart';
import 'package:jidar/file_thumbnails.dart';
import 'package:jidar/main.dart';
import 'package:jidar/platform/platform_bridge.dart';
import 'package:jidar/rust_backend.dart';
import 'package:material_ui/material_ui.dart';
import 'sample_video_fixture.dart';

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

Future<void> revealCollection(WidgetTester tester, String name) async {
  final target = find.byKey(Key('collection-$name'));
  await pumpUntil(tester, target);
  await tester.ensureVisible(target);
  await tester.pump();
}

Future<(String, List<int>)> _rawHttp(
  int port,
  String method,
  String path, {
  String? range,
}) async {
  final client = HttpClient();
  try {
    final request = await client.openUrl(method, Uri.parse('http://127.0.0.1:$port$path'));
    if (range != null) request.headers.set('Range', range);
    final response = await request.close();
    final body = <int>[];
    await for (final chunk in response) {
      body.addAll(chunk);
    }
    final headers = StringBuffer('HTTP/1.1 ${response.statusCode} ${response.reasonPhrase}\r\n');
    response.headers.forEach((name, values) {
      for (final value in values) {
        headers.write('$name: $value\r\n');
      }
    });
    return (headers.toString(), body);
  } finally {
    client.close(force: true);
  }
}

(int, String) _loopbackEndpoint(String url) {
  const prefix = 'http://127.0.0.1:';
  if (!url.startsWith(prefix)) {
    throw StateError('Expected loopback URL, got $url');
  }
  final rest = url.substring(prefix.length);
  final slash = rest.indexOf('/');
  return (int.parse(rest.substring(0, slash)), rest.substring(slash));
}

Uint8List _minimalPdf() {
  final objects = <String>[
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /Contents 4 0 R /Resources << >> >>',
    '<< /Length 0 >>\nstream\nendstream',
  ];
  final buffer = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[];
  for (var i = 0; i < objects.length; i++) {
    offsets.add(buffer.length);
    buffer.write('${i + 1} 0 obj\n${objects[i]}\nendobj\n');
  }
  final xrefOffset = buffer.length;
  buffer.write('xref\n0 ${objects.length + 1}\n');
  buffer.write('0000000000 65535 f \n');
  for (final offset in offsets) {
    buffer.write('${offset.toString().padLeft(10, '0')} 00000 n \n');
  }
  buffer.write('trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\nstartxref\n$xrefOffset\n%%EOF\n');
  return Uint8List.fromList(utf8.encode(buffer.toString()));
}

/// End-to-end tests against the real Rust core on Windows.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await RustLib.init();
  });

  testWidgets('onboarding, unlock, collections, files, notes, backup and restore', (tester) async {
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
    await pumpUntil(tester, find.text('CUSTOM COLLECTIONS'), timeout: const Duration(seconds: 180));

    // The restructured sidebar shows one hierarchy and no duplicate labels.
    expect(find.text('Everything'), findsWidgets);
    expect(find.text('Default Storage'), findsWidgets);
    expect(find.text('Notes'), findsOneWidget);
    expect(find.text('Files'), findsNothing);

    // Create a collection through the sidebar alongside the seeded defaults.
    await tester.ensureVisible(find.byKey(const Key('new-collection-button')));
    await tester.tap(find.byKey(const Key('new-collection-button')));
    await pumpUntil(tester, find.byKey(const Key('collection-name-field')));
    await tester.enterText(find.byKey(const Key('collection-name-field')), 'Projects');
    await tester.tap(find.byKey(const Key('collection-save')));
    await revealCollection(tester, 'Projects');
    expect(find.byKey(const Key('collection-Projects')), findsOneWidget);

    // Lock, then unlock again with the passphrase.
    await tester.tap(find.byTooltip('Lock vault'));
    await pumpUntil(tester, find.text('Unlock your vault'));
    await tester.enterText(find.byKey(const Key('unlock-passphrase')), passphrase);
    await tester.tap(find.byKey(const Key('unlock-button')));
    await pumpUntil(tester, find.text('CUSTOM COLLECTIONS'), timeout: const Duration(seconds: 120));
    await revealCollection(tester, 'Projects');
    expect(find.byKey(const Key('collection-Projects')), findsOneWidget);

    // The New folder dialog stores a folder and it appears in the Documents view.
    await tester.ensureVisible(find.byKey(const Key('section-documentFiles')));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.byKey(const Key('section-documentFiles')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('New folder'));
    await pumpUntil(tester, find.byKey(const Key('prompt-text-field')));
    await tester.enterText(find.byKey(const Key('prompt-text-field')), 'Receipts');
    await tester.tap(find.text('Save'));
    await pumpUntil(tester, find.byKey(const Key('folder-menu-Receipts')));

    await tester.tap(find.byKey(const Key('folder-menu-Receipts')));
    await pumpUntil(tester, find.text('Rename'));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.text('Rename'));
    await pumpUntil(tester, find.byKey(const Key('prompt-text-field')));
    await tester.enterText(find.byKey(const Key('prompt-text-field')), 'Bills');
    await tester.tap(find.text('Save'));
    await pumpUntil(tester, find.byKey(const Key('folder-menu-Bills')));
    expect(find.byKey(const Key('folder-menu-Receipts')), findsNothing);

    await tester.tap(find.byKey(const Key('folder-menu-Bills')));
    await pumpUntil(tester, find.text('Delete'));
    await tester.pump(const Duration(milliseconds: 350));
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

    // Encrypted display thumbnails round-trip through the real Rust blob store
    // and a real image is downscaled by the Flutter codec.
    final probePng = Uint8List.fromList(base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=='));
    final photo = await backend.importFile(handle, collection.id, 'photo.png', 'image/png', probePng);
    final generatedThumb = await downscaleImageToPngThumbnail(probePng);
    expect(generatedThumb, isNotNull);
    expect(generatedThumb!.length, greaterThan(8));
    expect(await backend.readFileThumbnail(handle, photo.id), isNull);
    await backend.setFileThumbnail(handle, photo.id, generatedThumb);
    expect(await backend.readFileThumbnail(handle, photo.id), generatedThumb);

    // Real first-page PDF thumbnail rendering through pdfrx.
    final pdfThumb = await renderPdfFirstPageThumbnail(_minimalPdf(), 'sample.pdf');
    expect(pdfThumb, isNotNull);
    expect(pdfThumb!.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);

    // Video files stream decrypted ranges over a loopback-only HTTP URL.
    final workCollection = collections.firstWhere((c) => c.name == 'Work');
    final videoBytes = Uint8List.fromList(base64Decode(sampleVideoBase64));
    final video = await backend.importFile(
      handle,
      workCollection.id,
      'clip.mp4',
      'video/mp4',
      videoBytes,
    );
    final videoStream = await backend.startVideoStream(handle, video.id);
    expect(videoStream.url, startsWith('http://127.0.0.1:'));
    expect(videoStream.url, isNot(contains('0.0.0.0')));
    final (streamPort, streamPath) = _loopbackEndpoint(videoStream.url);
    await tester.runAsync(() async {
      final (fullHeaders, fullBody) = await _rawHttp(streamPort, 'GET', streamPath);
      expect(fullHeaders.split('\r\n').first, 'HTTP/1.1 200 OK');
      expect(fullBody, videoBytes);
      final (rangeHeaders, rangeBody) =
          await _rawHttp(streamPort, 'GET', streamPath, range: 'bytes=100-499');
      expect(rangeHeaders, contains('206 Partial Content'));
      expect(rangeBody, videoBytes.sublist(100, 500));
      final (wrongHeaders, _) = await _rawHttp(streamPort, 'GET', '/wrong/stream.mp4');
      expect(wrongHeaders, contains('404'));
      await backend.stopVideoStream(videoStream.id);

      // Real first-frame thumbnail extraction through Media Foundation.
      final extractedFrame = await PlatformBridge.extractVideoThumbnail(videoBytes);
      expect(extractedFrame, isNotNull);
      expect(extractedFrame!.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
      final videoThumb = await generateFileThumbnail(video, videoBytes);
      expect(videoThumb, isNotNull);
      expect(videoThumb!.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
    });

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

    // Change the active passphrase after the backup was made, then restore the
    // backup over the active vault in place.
    const newActivePassphrase = 'jidar-e2e-new-passphrase';
    await backend.changePassphrase(handle, passphrase, newActivePassphrase);
    final restoreResult = await backend.restoreBackupInPlace(
      handle,
      vaultPath,
      backupPath,
      passphrase,
    );
    expect(restoreResult.safetyCopy, contains('vault.pre-restore-'));
    expect(Directory(restoreResult.safetyCopy).existsSync(), isTrue);
    var closedSessionRejected = false;
    try {
      await backend.listCollections(handle);
    } catch (_) {
      closedSessionRejected = true;
    }
    expect(closedSessionRejected, isTrue);

    final restoredHandle = await backend.unlock(vaultPath, passphrase);
    final safetyHandle = await backend.unlock(restoreResult.safetyCopy, newActivePassphrase);
    final safetyCollections = await backend.listCollections(safetyHandle);
    expect(safetyCollections.any((c) => c.id == collection.id), isTrue);
    await backend.lock(safetyHandle);
    var oldPassRejected = false;
    try {
      await backend.unlock(vaultPath, newActivePassphrase);
    } catch (_) {
      oldPassRejected = true;
    }
    expect(oldPassRejected, isTrue);
    final restoredFolders = await backend.listFolders(restoredHandle, collection.id);
    expect(restoredFolders.single.id, folder.id);
    expect(restoredFolders.single.name, 'Insurance');
    final restoredFiles = await backend.listFiles(restoredHandle, collection.id);
    expect(restoredFiles.length, 2);
    final restoredPayload = restoredFiles.singleWhere((f) => f.name == 'payload.bin');
    expect(restoredPayload.folderId, folder.id);
    final restoredBytes = await backend.readFile(restoredHandle, restoredPayload.id);
    expect(restoredBytes.length, data.length);
    final restoredPhoto = restoredFiles.singleWhere((f) => f.name == 'photo.png');
    expect(await backend.readFileThumbnail(restoredHandle, restoredPhoto.id), generatedThumb);
    final restoredNotes = await backend.listNotes(restoredHandle, collection.id);
    expect(restoredNotes.single.body, 'updated body');
    final restoredLinks = await backend.listLinks(restoredHandle, collection.id);
    expect(restoredLinks.single.url, 'https://www.youtube.com/watch?v=dQw4w9WgXcQ');
    expect(restoredLinks.single.notes, 'watch later');

    // Moving an item to another collection rewraps its key and updates listings.
    final restoredCollections = await backend.listCollections(restoredHandle);
    final personal = restoredCollections.firstWhere((c) => c.name == 'Personal');
    await backend.moveItem(restoredHandle, 'file', restoredPayload.id, personal.id);
    final remainingFiles = await backend.listFiles(restoredHandle, collection.id);
    expect(remainingFiles.single.name, 'photo.png');
    final movedFiles = await backend.listFiles(restoredHandle, personal.id);
    expect(movedFiles.single.name, 'payload.bin');
    expect((await backend.readFile(restoredHandle, movedFiles.single.id)).length, data.length);
    await backend.moveItem(restoredHandle, 'note', restoredNotes.single.id, personal.id);
    expect(await backend.listNotes(restoredHandle, collection.id), isEmpty);
    expect((await backend.listNotes(restoredHandle, personal.id)).single.body, 'updated body');
    await backend.moveItem(restoredHandle, 'link', restoredLinks.single.id, personal.id);
    expect(await backend.listLinks(restoredHandle, collection.id), isEmpty);
    expect((await backend.listLinks(restoredHandle, personal.id)).single.notes, 'watch later');
    await backend.lock(restoredHandle);
  });

  testWidgets('link vault actions work against the real Rust core offline', (tester) async {
    final tmp = Directory.systemTemp.createTempSync('jidar-link-e2e-');
    final vaultPath = '${tmp.path}${Platform.pathSeparator}vault';
    const passphrase = 'jidar-link-e2e-passphrase';

    final setup = RustVaultBackend();
    await setup.createVault(vaultPath, passphrase);
    final handle = await setup.unlock(vaultPath, passphrase);
    final collections = await seedPrebuiltCollections(setup, handle);
    final personal = collections.firstWhere((c) => c.name == 'Personal');
    final watchTag = await setup.createTag(handle, personal.id, 'watch', '#3F6B5C');
    await setup.setSetting(handle, 'fetch_link_metadata', 'false');
    await setup.setSetting(handle, 'clipboard_clear_seconds', '0');
    await setup.lock(handle);

    await tester.pumpWidget(JidarApp(backend: RustVaultBackend(), vaultPath: vaultPath));
    await pumpUntil(tester, find.text('Unlock your vault'));
    await tester.enterText(find.byKey(const Key('unlock-passphrase')), passphrase);
    await tester.tap(find.byKey(const Key('unlock-button')));
    await pumpUntil(tester, find.text('CUSTOM COLLECTIONS'), timeout: const Duration(seconds: 120));

    Future<void> go(String section) async {
      final finder = find.byKey(Key('section-$section'));
      await tester.ensureVisible(finder);
      await tester.pump();
      await tester.tap(finder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
    }

    Finder linkMenuForText(String text) {
      final tile = find.ancestor(of: find.text(text), matching: find.byType(ListTile));
      return find.descendant(of: tile, matching: find.byType(PopupMenuButton<String>));
    }

    Finder linkMenuForCard(String text) {
      final card = find.ancestor(of: find.text(text), matching: find.byType(Card));
      return find.descendant(of: card, matching: find.byType(PopupMenuButton<String>));
    }

    Future<void> chooseMenu(Finder menu, String label) async {
      await tester.tap(menu);
      await pumpUntil(tester, find.text(label));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text(label));
      await tester.pump(const Duration(milliseconds: 300));
    }

    Future<void> addLinkUi(String url, {String? notes}) async {
      await tester.tap(find.byKey(const Key('add-link-button')));
      await pumpUntil(tester, find.byKey(const Key('link-url')));
      await tester.enterText(find.byKey(const Key('link-url')), url);
      if (notes != null) {
        await tester.enterText(find.byKey(const Key('link-notes-field')), notes);
      }
      await tester.tap(find.byKey(const Key('link-save')));
      await pumpUntilGone(tester, find.byKey(const Key('link-url')));
    }

    await go('links');
    await pumpUntil(tester, find.byKey(const Key('add-link-button')));
    expect(find.textContaining('turn it on to refresh details'), findsOneWidget);

    final videoUrl = 'https://www.youtube.com/watch?v=dQw4w9WgXcQ';
    await addLinkUi('https://youtu.be/dQw4w9WgXcQ?si=share', notes: 'watch later');
    await pumpUntil(tester, find.text(videoUrl));
    await addLinkUi('https://www.youtube.com/playlist?list=PL12345');
    await pumpUntil(tester, find.text('https://www.youtube.com/playlist?list=PL12345'));
    await addLinkUi('https://example.com/guide');
    await pumpUntil(tester, find.text('https://example.com/guide'));

    await tester.tap(find.byKey(const Key('link-filter-youtube_channel')));
    await pumpUntil(tester, find.text('No channels saved yet.'));
    expect(find.text('https://example.com/guide'), findsNothing);

    await addLinkUi('https://www.youtube.com/@jidar');
    final channelUrl = 'https://www.youtube.com/@jidar/';
    await pumpUntil(tester, find.text(channelUrl));
    await pumpUntil(tester, find.text('https://example.com/guide'));
    expect(
      tester.widget<ChoiceChip>(find.byKey(const Key('link-filter-all'))).selected,
      isTrue,
    );

    await tester.tap(find.byKey(const Key('link-filter-youtube_video')));
    await pumpUntil(tester, find.text(videoUrl));
    expect(find.text('https://example.com/guide'), findsNothing);
    await tester.tap(find.byKey(const Key('link-filter-all')));
    await pumpUntil(tester, find.text('https://example.com/guide'));

    await chooseMenu(linkMenuForText('https://example.com/guide'), 'Edit note and tags');
    await pumpUntil(tester, find.byKey(const Key('link-title-field')));
    await tester.enterText(find.byKey(const Key('link-title-field')), 'Jidar guide');
    await tester.enterText(find.byKey(const Key('link-note-field')), 'read later');
    await tester.tap(find.byKey(const Key('link-tag-watch')));
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      if (tester.widget<FilterChip>(find.byKey(const Key('link-tag-watch'))).selected) break;
    }
    expect(tester.widget<FilterChip>(find.byKey(const Key('link-tag-watch'))).selected, isTrue);
    await tester.tap(find.byKey(const Key('link-update')));
    await pumpUntilGone(tester, find.byKey(const Key('link-title-field')));
    await pumpUntil(tester, find.text('Jidar guide'));

    final check = RustVaultBackend();
    final checkHandle = await check.unlock(vaultPath, passphrase);
    final backendLinks = await check.listLinks(checkHandle, personal.id);
    final guide = backendLinks.singleWhere((l) => l.title == 'Jidar guide');
    expect(guide.notes, 'read later');
    expect(guide.kind, 'web_page');
    final itemTags = await check.listItemTags(checkHandle, personal.id);
    expect(
      itemTags.any((t) => t.itemType == 'link' && t.itemId == guide.id && t.tagId == watchTag.id),
      isTrue,
    );
    final searchHits = await check.searchGlobal(checkHandle, query: 'Jidar guide');
    expect(
      searchHits.any((h) => h.itemType == 'link' && h.itemId == guide.id),
      isTrue,
    );
    expect(await check.getSetting(checkHandle, 'fetch_link_metadata', 'true'), 'false');
    var thumbnailFailed = false;
    try {
      await check.linkThumbnail(checkHandle, guide.id);
    } catch (_) {
      thumbnailFailed = true;
    }
    expect(thumbnailFailed, isTrue);
    await check.lock(checkHandle);

    await chooseMenu(linkMenuForText('Jidar guide'), 'Favourite');
    await pumpUntil(tester, find.byIcon(Icons.star));

    await go('favourites');
    await pumpUntil(tester, find.text('Jidar guide'));
    final favouriteTile = find.ancestor(
      of: find.text('Jidar guide'),
      matching: find.byType(ListTile),
    );
    await tester.tap(
      find.descendant(of: favouriteTile, matching: find.byType(IconButton)),
    );
    await pumpUntilGone(tester, find.text('Jidar guide'));

    await go('links');
    await tester.tap(find.byKey(const Key('links-view-toggle')));
    await pumpUntil(tester, find.byType(GridView));
    await chooseMenu(linkMenuForCard('Jidar guide'), 'Refresh details');
    await pumpUntil(
      tester,
      find.text('Metadata fetching is turned off in Settings.'),
    );
    await chooseMenu(linkMenuForCard('Jidar guide'), 'Delete');
    await pumpUntilGone(tester, find.text('Jidar guide'));

    await go('deleted');
    await pumpUntil(tester, find.text('Jidar guide'));
    var deletedTile = find.ancestor(
      of: find.text('Jidar guide'),
      matching: find.byType(ListTile),
    );
    await tester.tap(find.descendant(of: deletedTile, matching: find.text('Restore')));
    await pumpUntilGone(tester, find.text('Jidar guide'));

    await go('links');
    await pumpUntil(tester, find.text('Jidar guide'));
    await chooseMenu(linkMenuForCard('Jidar guide'), 'Delete');
    await pumpUntilGone(tester, find.text('Jidar guide'));
    await go('deleted');
    await pumpUntil(tester, find.text('Jidar guide'));
    deletedTile = find.ancestor(
      of: find.text('Jidar guide'),
      matching: find.byType(ListTile),
    );
    await tester.tap(
      find.descendant(
        of: deletedTile,
        matching: find.byIcon(Icons.delete_forever_outlined),
      ),
    );
    await pumpUntilGone(tester, find.text('Jidar guide'));
    await go('links');
    await pumpUntil(tester, find.text(videoUrl));
    expect(find.text('Jidar guide'), findsNothing);

    final finalCheck = RustVaultBackend();
    final finalHandle = await finalCheck.unlock(vaultPath, passphrase);
    final finalLinks = await finalCheck.listLinks(finalHandle, personal.id);
    expect(finalLinks.any((l) => l.kind == 'youtube_video' && l.notes == 'watch later'), isTrue);
    expect(finalLinks.any((l) => l.kind == 'youtube_playlist'), isTrue);
    expect(finalLinks.any((l) => l.kind == 'youtube_channel'), isTrue);
    expect(finalLinks.any((l) => l.url == 'https://example.com/guide'), isFalse);
    final allLinks = await finalCheck.listLinks(finalHandle, personal.id, includeDeleted: true);
    expect(allLinks.any((l) => l.url == 'https://example.com/guide'), isFalse);
    final purgedSearch = await finalCheck.searchGlobal(finalHandle, query: 'Jidar guide');
    expect(purgedSearch.where((h) => h.itemId == guide.id), isEmpty);
    await finalCheck.lock(finalHandle);
  });

  testWidgets('ID & Cards image storage works against the real Rust core', (tester) async {
    final tmp = Directory.systemTemp.createTempSync('jidar-doc-images-e2e-');
    final vaultPath = '${tmp.path}${Platform.pathSeparator}vault';
    const passphrase = 'jidar-doc-images-e2e-passphrase';

    final setup = RustVaultBackend();
    await setup.createVault(vaultPath, passphrase);
    final handle = await setup.unlock(vaultPath, passphrase);
    final collections = await seedPrebuiltCollections(setup, handle);
    final personal = collections.firstWhere((c) => c.name == 'Personal');
    await setup.setSetting(handle, 'clipboard_clear_seconds', '0');
    await setup.setSetting(handle, 'fetch_link_metadata', 'false');
    await setup.lock(handle);

    final probe = Uint8List.fromList(base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
    ));
    XFile picked(String name) =>
        XFile.fromData(Uint8List.fromList(probe), path: name, mimeType: 'image/png');
    var picks = 0;
    Future<List<XFile>> picker() async {
      picks++;
      if (picks == 1) return [picked('front.png'), picked('back.png')];
      return [picked('third.png')];
    }

    await tester.pumpWidget(JidarApp(
      backend: RustVaultBackend(),
      vaultPath: vaultPath,
      documentImagePicker: picker,
    ));
    await pumpUntil(tester, find.text('Unlock your vault'));
    await tester.enterText(find.byKey(const Key('unlock-passphrase')), passphrase);
    await tester.tap(find.byKey(const Key('unlock-button')));
    await pumpUntil(tester, find.text('CUSTOM COLLECTIONS'), timeout: const Duration(seconds: 120));

    Future<void> go(String section) async {
      final finder = find.byKey(Key('section-$section'));
      await tester.ensureVisible(finder);
      await tester.pump(const Duration(milliseconds: 150));
      await tester.tap(finder);
      await tester.pump(const Duration(milliseconds: 250));
    }

    await go('documents');
    await pumpUntil(tester, find.byKey(const Key('new-document-button')));
    await tester.tap(find.byKey(const Key('new-document-button')));
    await pumpUntil(tester, find.byKey(const Key('document-title')));
    await tester.enterText(find.byKey(const Key('document-title')), 'Passport');
    await tester.ensureVisible(find.byKey(const Key('document-save')));
    await tester.tap(find.byKey(const Key('document-save')));
    await pumpUntil(tester, find.byKey(const Key('document-scans-dialog')));

    await tester.ensureVisible(find.byKey(const Key('attach-scan')));
    await tester.tap(find.byKey(const Key('attach-scan')));
    await pumpUntil(tester, find.text('front.png'), timeout: const Duration(seconds: 60));
    await pumpUntil(tester, find.text('back.png'), timeout: const Duration(seconds: 60));
    await tester.pump(const Duration(milliseconds: 300));

    final check = RustVaultBackend();
    final checkHandle = await check.unlock(vaultPath, passphrase);
    final docs = await check.listDocuments(checkHandle, personal.id);
    final stored = docs.singleWhere((d) => d.title == 'Passport');
    expect(stored.attachments.map((a) => a.name).toList(), ['front.png', 'back.png']);
    expect((await check.listFiles(checkHandle, personal.id)).where((f) => f.name.contains('.png')), isEmpty);
    final frontId = stored.attachments.first.id;
    final backId = stored.attachments.last.id;
    expect(await check.readFile(checkHandle, frontId), probe);

    // Preview the image from the gallery.
    await tester.tap(find.byKey(Key('document-image-preview-$frontId')));
    await pumpUntil(tester, find.byTooltip('Close preview'));
    await tester.tap(find.byTooltip('Close preview'));
    await pumpUntilGone(tester, find.byTooltip('Close preview'));

    // Detach keeps the image as an ordinary file; delete moves it to Trash.
    await tester.tap(find.byKey(Key('document-image-detach-$frontId')));
    await pumpUntilGone(tester, find.byKey(Key('document-manage-thumb-$frontId')));
    await tester.tap(find.byKey(Key('document-image-delete-$backId')));
    await pumpUntilGone(tester, find.byKey(Key('document-manage-thumb-$backId')));
    await tester.tap(find.text('Done'));
    await pumpUntilGone(tester, find.byKey(const Key('document-scans-dialog')));

    final afterDetach = await check.listDocuments(checkHandle, personal.id);
    expect(afterDetach.single.attachments, isEmpty);
    final visibleFiles = await check.listFiles(checkHandle, personal.id);
    expect(visibleFiles.where((f) => f.id == frontId), hasLength(1));
    expect(visibleFiles.where((f) => f.id == backId), isEmpty);

    await go('deleted');
    await pumpUntil(tester, find.text('back.png'));
    await tester.tap(find.byKey(Key('restore-file-$backId')));
    await pumpUntilGone(tester, find.text('back.png'));

    await go('documents');
    await pumpUntil(tester, find.byKey(const Key('document-Passport')));
    final restored = await check.listDocuments(checkHandle, personal.id);
    expect(restored.single.attachments.map((a) => a.id).toList(), [backId]);
    expect(await check.readFile(checkHandle, backId), probe);
    await check.lock(checkHandle);
  });

  testWidgets('saved video plays in-app from a decrypting stream and explains failures',
      (tester) async {
    final tmp = Directory.systemTemp.createTempSync('jidar-video-e2e-');
    final vaultPath = '${tmp.path}${Platform.pathSeparator}vault';
    const passphrase = 'jidar-video-e2e-passphrase';

    final setup = RustVaultBackend();
    await setup.createVault(vaultPath, passphrase);
    final handle = await setup.unlock(vaultPath, passphrase);
    final collections = await seedPrebuiltCollections(setup, handle);
    final personal = collections.firstWhere((c) => c.name == 'Personal');
    final videoBytes = Uint8List.fromList(base64Decode(sampleVideoBase64));
    await setup.importFile(handle, personal.id, 'clip.mp4', 'video/mp4', videoBytes);
    await setup.importFile(
      handle,
      personal.id,
      'broken.mkv',
      'video/x-matroska',
      Uint8List.fromList(List<int>.filled(2048, 7)),
    );
    await setup.setSetting(handle, 'clipboard_clear_seconds', '0');
    await setup.lock(handle);

    await tester.pumpWidget(JidarApp(backend: RustVaultBackend(), vaultPath: vaultPath));
    await pumpUntil(tester, find.text('Unlock your vault'));
    await tester.enterText(find.byKey(const Key('unlock-passphrase')), passphrase);
    await tester.tap(find.byKey(const Key('unlock-button')));
    await pumpUntil(tester, find.text('CUSTOM COLLECTIONS'), timeout: const Duration(seconds: 120));

    final videosNav = find.byKey(const Key('section-videos'));
    await tester.ensureVisible(videosNav);
    await tester.pump();
    await tester.tap(videosNav);
    await pumpUntil(tester, find.text('clip.mp4'));
    await tester.pump(const Duration(milliseconds: 500));

    await tester.tap(find.text('clip.mp4'));
    await pumpUntil(tester, find.byKey(const Key('video-play-pause')), timeout: const Duration(seconds: 60));
    expect(find.byKey(const Key('video-preview-error')), findsNothing);
    expect(find.textContaining('No preview available'), findsNothing);

    // The native Media Foundation clock advances while the stream plays.
    var advanced = false;
    final deadline = DateTime.now().add(const Duration(seconds: 30));
    while (DateTime.now().isBefore(deadline)) {
      await tester.pump(const Duration(milliseconds: 100));
      final position = tester.widget<Text>(find.byKey(const Key('video-position'))).data;
      if (position != null && position != '0:00') {
        advanced = true;
        break;
      }
    }
    expect(advanced, isTrue, reason: 'native playback should advance the position');

    // The picture renders into a Flutter texture inside the dialog: the native
    // frame is non-black and the composited window shows those pixels where the
    // dialog placed the video surface.
    final surface = find.byKey(const Key('video-surface'));
    expect(surface, findsOneWidget);
    final surfaceRect = tester.getRect(surface);
    final paneRect = tester.getRect(find.byKey(const Key('video-preview-pane')));
    expect(surfaceRect.width, greaterThan(80));
    expect(surfaceRect.height, greaterThan(60));
    expect(paneRect.contains(surfaceRect.center), isTrue);

    Map<Object?, Object?>? diagnostics;
    await PlatformBridge.setCaptureProtection(false);
    try {
      diagnostics = await const MethodChannel('jidar/video')
          .invokeMethod<Map<Object?, Object?>>('videoDiagnostics');
    } finally {
      await PlatformBridge.setCaptureProtection(true);
    }
    expect(diagnostics, isNotNull);
    final diag = diagnostics!;
    expect(diag['hasFrame'], isTrue);
    expect(diag['frameWidth'], greaterThan(0));
    expect(diag['frameHeight'], greaterThan(0));
    expect((diag['frameNonBlackRatio'] as num).toDouble(), greaterThan(0.1));
    expect(diag['frameDistinctColors'], greaterThanOrEqualTo(3));
    expect(diag['surfaceRectValid'], isTrue);
    expect(diag['surfaceWidth'], greaterThan(80));
    expect(diag['surfaceHeight'], greaterThan(60));
    expect(diag['captureProtected'], isFalse);
    expect(diag['captured'], isTrue);
    expect((diag['capturedNonBlackRatio'] as num).toDouble(), greaterThan(0.05));
    expect(diag['capturedDistinctColors'], greaterThanOrEqualTo(3));
    expect((diag['aspectRatio'] as num).toDouble(), closeTo(4 / 3, 0.01));

    await tester.tap(find.byTooltip('Close preview'));
    await pumpUntilGone(tester, find.byKey(const Key('video-preview-pane')));

    // A corrupted video shows an accurate error with the default-player fallback.
    await tester.tap(find.text('broken.mkv'));
    await pumpUntil(tester, find.byKey(const Key('video-preview-error')), timeout: const Duration(seconds: 60));
    expect(find.byKey(const Key('video-open-default-player')), findsOneWidget);
    expect(find.textContaining('No preview available'), findsNothing);
    await tester.tap(find.byTooltip('Close preview'));
    await pumpUntilGone(tester, find.byKey(const Key('video-preview-pane')));
  });

  testWidgets('file operations from Documents, Photos and Videos persist after reopening',
      (tester) async {
    final tmp = Directory.systemTemp.createTempSync('jidar-sections-file-ops-e2e-');
    final vaultPath = '${tmp.path}${Platform.pathSeparator}vault';
    const passphrase = 'jidar-sections-e2e-passphrase';

    final setup = RustVaultBackend();
    await setup.createVault(vaultPath, passphrase);
    final handle = await setup.unlock(vaultPath, passphrase);
    final collections = await seedPrebuiltCollections(setup, handle);
    final personal = collections.firstWhere((c) => c.name == 'Personal');
    final work = collections.firstWhere((c) => c.name == 'Work');
    final finance = collections.firstWhere((c) => c.name == 'Finance');
    await setup.createFolder(handle, personal.id, '', 'Bills');
    await setup.importFile(handle, personal.id, 'lease.pdf', 'application/pdf', Uint8List.fromList([1, 2, 3]));
    await setup.importFile(handle, personal.id, 'receipt.pdf', 'application/pdf', Uint8List.fromList([4, 5]));
    await setup.importFile(handle, personal.id, 'holiday.jpg', 'image/jpeg', Uint8List.fromList([6, 7]));
    await setup.importFile(handle, personal.id, 'clip.mp4', 'video/mp4', Uint8List.fromList([8, 9]));
    await setup.setSetting(handle, 'clipboard_clear_seconds', '0');
    await setup.lock(handle);

    await tester.pumpWidget(JidarApp(backend: RustVaultBackend(), vaultPath: vaultPath));
    await pumpUntil(tester, find.text('Unlock your vault'));
    await tester.enterText(find.byKey(const Key('unlock-passphrase')), passphrase);
    await tester.tap(find.byKey(const Key('unlock-button')));
    await pumpUntil(tester, find.text('CUSTOM COLLECTIONS'), timeout: const Duration(seconds: 120));

    Future<void> go(String section) async {
      final finder = find.byKey(Key('section-$section'));
      await tester.ensureVisible(finder);
      await tester.pump(const Duration(milliseconds: 150));
      await tester.tap(finder);
      await tester.pump(const Duration(milliseconds: 300));
    }

    Future<void> chooseFileMenu(String name, String label) async {
      final menu = find.byKey(Key('file-menu-$name'));
      await pumpUntil(tester, menu);
      await tester.ensureVisible(menu);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(menu);
      await pumpUntil(tester, find.text(label));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.text(label));
      await tester.pump(const Duration(milliseconds: 350));
    }

    Future<void> renameFile(String name, String newName) async {
      await chooseFileMenu(name, 'Rename');
      await pumpUntil(tester, find.byKey(const Key('prompt-text-field')));
      await tester.enterText(find.byKey(const Key('prompt-text-field')), newName);
      await tester.tap(find.text('Save'));
      await pumpUntil(tester, find.text(newName));
    }

    // Documents: rename one file, move a file into a folder, and move another
    // file to the Work collection.
    await go('documentFiles');
    await pumpUntil(tester, find.text('lease.pdf'));
    await renameFile('lease.pdf', 'lease-2027.pdf');
    await chooseFileMenu('lease-2027.pdf', 'Move to folder…');
    final folderOption = find.descendant(
      of: find.byType(SimpleDialog),
      matching: find.text('Bills'),
    );
    await pumpUntil(tester, folderOption);
    await tester.tap(folderOption);
    await tester.pump(const Duration(milliseconds: 350));
    await chooseFileMenu('receipt.pdf', 'Move to collection…');
    await pumpUntil(tester, find.byKey(const Key('move-to-Work')));
    await tester.tap(find.byKey(const Key('move-to-Work')));
    await pumpUntilGone(tester, find.text('receipt.pdf'));

    // Photos: rename a photo and move it to Finance.
    await go('photos');
    await pumpUntil(tester, find.text('holiday.jpg'));
    await renameFile('holiday.jpg', 'beach.jpg');
    await chooseFileMenu('beach.jpg', 'Move to collection…');
    await pumpUntil(tester, find.byKey(const Key('move-to-Finance')));
    await tester.tap(find.byKey(const Key('move-to-Finance')));
    await pumpUntilGone(tester, find.text('beach.jpg'));

    // Videos: delete the clip into Trash.
    await go('videos');
    await pumpUntil(tester, find.text('clip.mp4'));
    await chooseFileMenu('clip.mp4', 'Delete');
    await pumpUntilGone(tester, find.text('clip.mp4'));

    // Close the app and reopen it from the same vault directory.
    await tester.tap(find.byTooltip('Lock vault'));
    await pumpUntil(tester, find.text('Unlock your vault'));
    await tester.pumpWidget(JidarApp(backend: RustVaultBackend(), vaultPath: vaultPath));
    await pumpUntil(tester, find.text('Unlock your vault'));
    await tester.enterText(find.byKey(const Key('unlock-passphrase')), passphrase);
    await tester.tap(find.byKey(const Key('unlock-button')));
    await pumpUntil(tester, find.text('CUSTOM COLLECTIONS'), timeout: const Duration(seconds: 120));

    await go('documentFiles');
    await pumpUntil(tester, find.text('lease-2027.pdf'));
    expect(find.text('lease.pdf'), findsNothing);
    expect(find.text('receipt.pdf'), findsNothing);
    expect(find.text('holiday.jpg'), findsNothing);
    expect(find.text('clip.mp4'), findsNothing);

    await go('videos');
    expect(find.text('clip.mp4'), findsNothing);
    await go('deleted');
    await pumpUntil(tester, find.text('clip.mp4'));

    await revealCollection(tester, 'Work');
    await tester.tap(find.byKey(const Key('collection-Work')));
    await pumpUntil(tester, find.text('receipt.pdf'));

    await revealCollection(tester, 'Finance');
    await tester.tap(find.byKey(const Key('collection-Finance')));
    await pumpUntil(tester, find.text('beach.jpg'));

    final check = RustVaultBackend();
    final checkHandle = await check.unlock(vaultPath, passphrase);
    final defaultFiles = await check.listFiles(checkHandle, personal.id);
    final lease = defaultFiles.singleWhere((f) => f.name == 'lease-2027.pdf');
    final folders = await check.listFolders(checkHandle, personal.id);
    final bills = folders.singleWhere((f) => f.name == 'Bills');
    expect(lease.folderId, bills.id);
    expect(defaultFiles.any((f) => f.name == 'holiday.jpg'), isFalse);
    final allDefault = await check.listFiles(checkHandle, personal.id, includeDeleted: true);
    expect(allDefault.any((f) => f.name == 'clip.mp4' && f.isDeleted), isTrue);
    expect((await check.listFiles(checkHandle, work.id)).single.name, 'receipt.pdf');
    expect((await check.listFiles(checkHandle, finance.id)).single.name, 'beach.jpg');
    await check.lock(checkHandle);
  });

  testWidgets('reminders save, edit, complete, delete and persist after reopening',
      (tester) async {
    final tmp = Directory.systemTemp.createTempSync('jidar-reminders-e2e-');
    final vaultPath = '${tmp.path}${Platform.pathSeparator}vault';
    const passphrase = 'jidar-reminders-e2e-passphrase';

    final setup = RustVaultBackend();
    await setup.createVault(vaultPath, passphrase);
    final handle = await setup.unlock(vaultPath, passphrase);
    final collections = await seedPrebuiltCollections(setup, handle);
    final personal = collections.firstWhere((c) => c.name == 'Personal');
    final expiry = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 5 * 86400;
    await setup.createDocument(
      handle,
      personal.id,
      folderId: '',
      category: 'passport',
      title: 'Passport',
      number: 'P-1',
      issueDate: 0,
      expiry: expiry,
      notes: '',
      customFields: const [],
    );
    await setup.setSetting(handle, 'clipboard_clear_seconds', '0');
    await setup.lock(handle);

    await tester.pumpWidget(JidarApp(backend: RustVaultBackend(), vaultPath: vaultPath));
    await pumpUntil(tester, find.text('Unlock your vault'));
    await tester.enterText(find.byKey(const Key('unlock-passphrase')), passphrase);
    await tester.tap(find.byKey(const Key('unlock-button')));
    await pumpUntil(tester, find.text('CUSTOM COLLECTIONS'), timeout: const Duration(seconds: 120));

    Future<void> go(String section) async {
      final finder = find.byKey(Key('section-$section'));
      await tester.ensureVisible(finder);
      await tester.pump(const Duration(milliseconds: 150));
      await tester.tap(finder);
      await tester.pump(const Duration(milliseconds: 300));
    }

    Future<void> addReminder(String title, String note) async {
      await tester.tap(find.byKey(const Key('new-reminder-button')));
      await pumpUntil(tester, find.byKey(const Key('reminder-title')));
      await tester.enterText(find.byKey(const Key('reminder-title')), title);
      await tester.enterText(find.byKey(const Key('reminder-note')), note);
      await tester.tap(find.byKey(const Key('reminder-save')));
      await pumpUntilGone(tester, find.byKey(const Key('reminder-title')));
      await pumpUntil(tester, find.text(title));
    }

    await go('expiring');
    await pumpUntil(tester, find.byKey(const Key('new-reminder-button')));
    expect(find.byKey(const Key('expiring-document-Passport')), findsOneWidget);
    await addReminder('Renew passport', 'Bring the old passport');
    await pumpUntil(tester, find.text('Bring the old passport'));
    expect(find.text('Upcoming'), findsOneWidget);

    final check = RustVaultBackend();
    final checkHandle = await check.unlock(vaultPath, passphrase);
    var stored = await check.listReminders(checkHandle, personal.id);
    expect(stored.single.title, 'Renew passport');
    expect(stored.single.note, 'Bring the old passport');
    final reminderId = stored.single.id;

    // Edit the saved reminder.
    final tile = find.byKey(Key('reminder-$reminderId'));
    await pumpUntil(tester, tile);
    await tester.ensureVisible(tile);
    await tester.tap(tile);
    await pumpUntil(tester, find.text('Edit reminder'));
    await tester.enterText(find.byKey(const Key('reminder-title')), 'Renew passport (urgent)');
    await tester.tap(find.byKey(const Key('reminder-save')));
    await pumpUntilGone(tester, find.byKey(const Key('reminder-title')));
    await pumpUntil(tester, find.text('Renew passport (urgent)'));

    // Mark it done and add a second upcoming reminder.
    await tester.tap(find.byKey(Key('reminder-done-$reminderId')));
    await pumpUntil(tester, find.text('Done'));
    await addReminder('Call the bank', 'Ask about the fee');
    await pumpUntil(tester, find.text('Ask about the fee'));
    expect(find.text('Upcoming'), findsOneWidget);

    stored = await check.listReminders(checkHandle, personal.id);
    expect(stored.length, 2);
    expect(stored.singleWhere((r) => r.id == reminderId).title, 'Renew passport (urgent)');
    expect(stored.singleWhere((r) => r.id == reminderId).done, isTrue);
    final bankId = stored.singleWhere((r) => r.title == 'Call the bank').id;
    await check.lock(checkHandle);

    // Close and reopen the app; both reminders and their states remain.
    await tester.tap(find.byTooltip('Lock vault'));
    await pumpUntil(tester, find.text('Unlock your vault'));
    await tester.pumpWidget(JidarApp(backend: RustVaultBackend(), vaultPath: vaultPath));
    await pumpUntil(tester, find.text('Unlock your vault'));
    await tester.enterText(find.byKey(const Key('unlock-passphrase')), passphrase);
    await tester.tap(find.byKey(const Key('unlock-button')));
    await pumpUntil(tester, find.text('CUSTOM COLLECTIONS'), timeout: const Duration(seconds: 120));

    await go('expiring');
    await pumpUntil(tester, find.text('Renew passport (urgent)'));
    expect(find.text('Call the bank'), findsOneWidget);
    expect(find.text('Ask about the fee'), findsOneWidget);
    expect(find.byKey(const Key('expiring-document-Passport')), findsOneWidget);

    // Delete after reopening and verify it stays gone.
    final bankMenu = find.byKey(Key('reminder-menu-$bankId'));
    await pumpUntil(tester, bankMenu);
    await tester.ensureVisible(bankMenu);
    await tester.tap(bankMenu);
    await pumpUntil(tester, find.text('Delete'));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.text('Delete'));
    await pumpUntilGone(tester, find.text('Call the bank'));

    final finalCheck = RustVaultBackend();
    final finalHandle = await finalCheck.unlock(vaultPath, passphrase);
    final finalReminders = await finalCheck.listReminders(finalHandle, personal.id);
    expect(finalReminders.length, 1);
    expect(finalReminders.single.title, 'Renew passport (urgent)');
    expect(finalReminders.single.done, isTrue);
    await finalCheck.lock(finalHandle);
  });
}
