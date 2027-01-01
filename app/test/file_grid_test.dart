import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jidar/fake_backend.dart';
import 'package:jidar/file_grid_card.dart';
import 'package:jidar/file_thumbnails.dart';
import 'package:jidar/main.dart';
import 'package:jidar/models.dart';
import 'package:jidar/theme.dart';
import 'package:material_ui/material_ui.dart';

final Uint8List _pngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

VaultFile _file({
  required String id,
  required String name,
  required String mime,
  int size = 1024,
}) => VaultFile(
  id: id,
  collectionId: 'c1',
  folderId: '',
  name: name,
  mimeType: mime,
  sizeBytes: size,
  chunkCount: 1,
  deletedAt: 0,
  createdAt: 0,
  updatedAt: 0,
);

ThumbnailService _service({
  Map<String, Uint8List>? persisted,
  Map<String, Uint8List>? sources,
  ThumbnailGenerator? generator,
  void Function(String id, Uint8List bytes)? onPersist,
  void Function(String id)? onSource,
  int maxEntries = 80,
  int maxBytes = 8 * 1024 * 1024,
  int maxConcurrent = 2,
}) {
  return ThumbnailService(
    readPersisted: (id) async => persisted?[id],
    persist: (id, bytes) async {
      onPersist?.call(id, bytes);
      persisted?[id] = bytes;
    },
    readSource: (id) async {
      onSource?.call(id);
      return sources?[id] ?? Uint8List.fromList([1, 2, 3]);
    },
    generator: generator ?? (file, source) async => null,
    maxEntries: maxEntries,
    maxBytes: maxBytes,
    maxConcurrent: maxConcurrent,
  );
}

Future<void> _pumpCard(
  WidgetTester tester,
  FileGridCard card, {
  Brightness brightness = Brightness.light,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: buildJidarTheme(brightness),
      home: Scaffold(
        body: Center(child: SizedBox(width: 220, height: 262, child: card)),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('jidar/platform'), (
          call,
        ) async {
          if (call.method == 'helloAvailable' || call.method == 'helloHasKey') {
            return false;
          }
          if (call.method == 'setCaptureProtection') return false;
          if (call.method == 'decodeImageToPng') return null;
          return null;
        });
  });

  group('ThumbnailService', () {
    test('uses a persisted thumbnail without decrypting the source', () async {
      var persistedReads = 0;
      var sourceReads = 0;
      var generated = 0;
      var persisted = 0;
      final stored = Uint8List.fromList([1, 2, 3, 4]);
      final service = ThumbnailService(
        readPersisted: (id) async {
          persistedReads++;
          return stored;
        },
        persist: (id, bytes) async {
          persisted++;
        },
        readSource: (id) async {
          sourceReads++;
          return Uint8List(0);
        },
        generator: (file, source) async {
          generated++;
          return Uint8List.fromList([9]);
        },
      );
      addTearDown(service.dispose);
      final file = _file(id: 'a', name: 'a.png', mime: 'image/png');

      expect(await service.request(file).future, stored);
      expect(persistedReads, 1);
      expect(sourceReads, 0);
      expect(generated, 0);
      expect(persisted, 0);

      // Second request is served from the bounded memory cache.
      expect(await service.request(file).future, stored);
      expect(persistedReads, 1);
    });

    test('generates, persists and caches a missing thumbnail', () async {
      var sourceReads = 0;
      var generated = 0;
      final persistedCalls = <String>[];
      final thumb = Uint8List.fromList([5, 6, 7]);
      final service = _service(
        sources: {
          'a': Uint8List.fromList([1, 2, 3]),
        },
        generator: (file, source) async {
          generated++;
          return thumb;
        },
        onSource: (_) => sourceReads++,
        onPersist: (id, bytes) => persistedCalls.add(id),
      );
      addTearDown(service.dispose);
      final file = _file(id: 'a', name: 'a.jpg', mime: 'image/jpeg');

      expect(await service.request(file).future, thumb);
      expect(sourceReads, 1);
      expect(generated, 1);
      expect(persistedCalls, ['a']);

      expect(await service.request(file).future, thumb);
      expect(sourceReads, 1);
      expect(generated, 1);
      expect(persistedCalls, ['a']);
    });

    test(
      'skips source reads for types with no local thumbnail renderer',
      () async {
        var sourceReads = 0;
        var generated = 0;
        final service = _service(
          onSource: (_) => sourceReads++,
          generator: (file, source) async {
            generated++;
            return _pngBytes;
          },
        );
        addTearDown(service.dispose);
        for (final file in [
          _file(
            id: 'd',
            name: 'contract.docx',
            mime: 'application/octet-stream',
          ),
          _file(id: 'u', name: 'mystery.xyz', mime: 'application/octet-stream'),
          _file(id: 'empty', name: 'empty.png', mime: 'image/png', size: 0),
          _file(
            id: 'huge',
            name: 'huge.png',
            mime: 'image/png',
            size: 200 * 1024 * 1024,
          ),
        ]) {
          expect(await service.request(file).future, isNull);
        }
        expect(sourceReads, 0);
        expect(generated, 0);
      },
    );

    test('handles read, generator and persist failures gracefully', () async {
      final service = ThumbnailService(
        readPersisted: (id) async {
          if (id == 'throws-persisted') throw StateError('corrupt cache');
          return null;
        },
        persist: (id, bytes) async => throw StateError('disk full'),
        readSource: (id) async {
          if (id == 'throws-source') throw StateError('cannot decrypt');
          return Uint8List.fromList([1, 2, 3]);
        },
        generator: (file, source) async {
          if (file.id == 'throws-generator') throw StateError('bad image');
          return Uint8List.fromList([4, 5, 6]);
        },
      );
      addTearDown(service.dispose);

      expect(
        await service
            .request(
              _file(id: 'throws-persisted', name: 'a.png', mime: 'image/png'),
            )
            .future,
        [4, 5, 6],
      );
      expect(
        await service
            .request(
              _file(id: 'throws-source', name: 'b.png', mime: 'image/png'),
            )
            .future,
        isNull,
      );
      expect(
        await service
            .request(
              _file(id: 'throws-generator', name: 'c.png', mime: 'image/png'),
            )
            .future,
        isNull,
      );
    });

    test('bounds the memory cache by entries and bytes', () async {
      var persistedReads = 0;
      final service = ThumbnailService(
        readPersisted: (id) async {
          persistedReads++;
          return null;
        },
        persist: (id, bytes) async {},
        readSource: (id) async => Uint8List.fromList([1]),
        generator: (file, source) async => Uint8List(4),
        maxEntries: 2,
        maxBytes: 8,
      );
      addTearDown(service.dispose);
      for (final id in ['a', 'b', 'c']) {
        expect(
          await service
              .request(_file(id: id, name: '$id.png', mime: 'image/png'))
              .future,
          Uint8List(4),
        );
      }
      expect(service.cachedEntryCount, 2);
      expect(service.cachedByteCount, 8);

      final before = persistedReads;
      await service
          .request(_file(id: 'a', name: 'a.png', mime: 'image/png'))
          .future;
      expect(persistedReads, before + 1);

      final byteBound = _service(
        maxBytes: 6,
        maxEntries: 10,
        generator: (file, source) async => Uint8List(4),
      );
      addTearDown(byteBound.dispose);
      for (final id in ['a', 'b']) {
        await byteBound
            .request(_file(id: id, name: '$id.png', mime: 'image/png'))
            .future;
      }
      expect(byteBound.cachedEntryCount, 1);
      expect(byteBound.cachedByteCount, 4);
    });

    test('cancels a queued thumbnail job when the card scrolls away', () async {
      final gate = Completer<Uint8List?>();
      final started = Completer<void>();
      final sourceReads = <String>[];
      final generated = <String>[];
      final service = ThumbnailService(
        readPersisted: (id) async => null,
        persist: (id, bytes) async {},
        readSource: (id) async {
          sourceReads.add(id);
          return Uint8List.fromList([1, 2, 3]);
        },
        generator: (file, source) async {
          generated.add(file.id);
          if (file.id == 'a') {
            started.complete();
            return gate.future;
          }
          return Uint8List.fromList([9]);
        },
        maxConcurrent: 1,
      );
      addTearDown(service.dispose);
      final handleA = service.request(
        _file(id: 'a', name: 'a.png', mime: 'image/png'),
      );
      await started.future;
      final handleB = service.request(
        _file(id: 'b', name: 'b.png', mime: 'image/png'),
      );
      handleB.cancel();
      expect(await handleB.future, isNull);

      gate.complete(Uint8List.fromList([7]));
      expect(await handleA.future, [7]);
      await Future<void>.delayed(Duration.zero);

      expect(sourceReads, ['a']);
      expect(generated, ['a']);
      expect(service.pendingJobCount, 0);
    });

    test('dispose cancels pending work and clears the cache', () async {
      final gate = Completer<void>();
      final service = ThumbnailService(
        readPersisted: (id) async => null,
        persist: (id, bytes) async {},
        readSource: (id) async {
          await gate.future;
          return Uint8List.fromList([1]);
        },
        generator: (file, source) async => Uint8List.fromList([2]),
      );
      final handle = service.request(
        _file(id: 'a', name: 'a.png', mime: 'image/png'),
      );
      service.dispose();
      expect(await handle.future, isNull);
      expect(service.cachedEntryCount, 0);
      gate.complete();
    });
  });

  group('FileGridCard', () {
    testWidgets('image card shows decrypted thumbnail, name, type and size', (
      tester,
    ) async {
      final service = _service(persisted: {'img': _pngBytes});
      addTearDown(service.dispose);
      await _pumpCard(
        tester,
        FileGridCard(
          file: _file(
            id: 'img',
            name: 'holiday.png',
            mime: 'image/png',
            size: 1536,
          ),
          thumbnails: service,
        ),
      );
      final image = tester.widget<Image>(
        find.byKey(const Key('file-thumbnail-img')),
      );
      expect(image.image, isA<MemoryImage>());
      expect(image.fit, BoxFit.cover);
      expect(find.byKey(const Key('file-type-thumbnail-img')), findsNothing);
      expect(find.text('holiday.png'), findsOneWidget);
      expect(find.text('PNG image'), findsOneWidget);
      expect(find.text('1.5 KB'), findsOneWidget);
    });

    testWidgets('image card generates and persists a thumbnail lazily', (
      tester,
    ) async {
      final persisted = <String>{};
      final service = _service(
        sources: {
          'img': Uint8List.fromList([1, 2, 3]),
        },
        generator: (file, source) async => Uint8List.fromList(_pngBytes),
        onPersist: (id, bytes) => persisted.add(id),
      );
      addTearDown(service.dispose);
      await _pumpCard(
        tester,
        FileGridCard(
          file: _file(id: 'img', name: 'scan.jpg', mime: 'image/jpeg'),
          thumbnails: service,
        ),
      );
      expect(find.byKey(const Key('file-thumbnail-img')), findsOneWidget);
      expect(persisted, {'img'});
    });

    testWidgets(
      'image card falls back to a type placeholder when decoding fails',
      (tester) async {
        final service = _service(
          sources: {
            'img': Uint8List.fromList([1, 2, 3]),
          },
          generator: (file, source) async => null,
        );
        addTearDown(service.dispose);
        await _pumpCard(
          tester,
          FileGridCard(
            file: _file(id: 'img', name: 'broken.png', mime: 'image/png'),
            thumbnails: service,
          ),
        );
        expect(find.byKey(const Key('file-thumbnail-img')), findsNothing);
        expect(
          find.byKey(const Key('file-type-thumbnail-img')),
          findsOneWidget,
        );
        expect(find.byIcon(Icons.image_outlined), findsOneWidget);
        expect(find.text('PNG image'), findsOneWidget);
      },
    );

    testWidgets(
      'image card replaces a corrupt thumbnail with the placeholder',
      (tester) async {
        final service = _service(
          persisted: {
            'img': Uint8List.fromList([1, 2, 3, 4]),
          },
        );
        addTearDown(service.dispose);
        await _pumpCard(
          tester,
          FileGridCard(
            file: _file(id: 'img', name: 'corrupt.png', mime: 'image/png'),
            thumbnails: service,
          ),
        );
        // The error builder swaps the broken image for the type placeholder.
        expect(
          find.byKey(const Key('file-type-thumbnail-img')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'heic card uses the persisted thumbnail and falls back gracefully',
      (tester) async {
        final withThumb = _service(persisted: {'heic': _pngBytes});
        addTearDown(withThumb.dispose);
        await _pumpCard(
          tester,
          FileGridCard(
            key: const ValueKey('heic-card'),
            file: _file(id: 'heic', name: 'camera.heic', mime: 'image/heic'),
            thumbnails: withThumb,
          ),
        );
        expect(find.byKey(const Key('file-thumbnail-heic')), findsOneWidget);
        expect(find.text('HEIC image'), findsOneWidget);

        final withoutThumb = _service();
        addTearDown(withoutThumb.dispose);
        await _pumpCard(
          tester,
          FileGridCard(
            key: const ValueKey('heic-card-2'),
            file: _file(id: 'heic2', name: 'camera.heic', mime: 'image/heic'),
            thumbnails: withoutThumb,
          ),
        );
        expect(find.byKey(const Key('file-thumbnail-heic2')), findsNothing);
        expect(
          find.byKey(const Key('file-type-thumbnail-heic2')),
          findsOneWidget,
        );
        expect(find.text('HEIC'), findsOneWidget);
      },
    );

    testWidgets(
      'video card shows the extracted first frame with a play overlay',
      (tester) async {
        var sourceReads = 0;
        var generated = 0;
        final service = _service(
          onSource: (_) => sourceReads++,
          generator: (file, source) async {
            generated++;
            return _pngBytes;
          },
        );
        addTearDown(service.dispose);
        await _pumpCard(
          tester,
          FileGridCard(
            file: _file(
              id: 'vid',
              name: 'clip.mp4',
              mime: 'video/mp4',
              size: 2 * 1024 * 1024,
            ),
            thumbnails: service,
          ),
        );
        expect(find.byKey(const Key('file-thumbnail-vid')), findsOneWidget);
        expect(find.byKey(const Key('video-play-vid')), findsOneWidget);
        expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
        expect(find.byKey(const Key('file-type-thumbnail-vid')), findsNothing);
        expect(find.text('clip.mp4'), findsOneWidget);
        expect(find.text('MP4 video'), findsOneWidget);
        expect(find.text('2.0 MB'), findsOneWidget);
        expect(sourceReads, 1);
        expect(generated, 1);
      },
    );

    testWidgets(
      'video card falls back to the poster when no frame can be decoded',
      (tester) async {
        var sourceReads = 0;
        var generated = 0;
        final service = _service(
          onSource: (_) => sourceReads++,
          generator: (file, source) async {
            generated++;
            return null;
          },
        );
        addTearDown(service.dispose);
        await _pumpCard(
          tester,
          FileGridCard(
            file: _file(
              id: 'vid',
              name: 'clip.mp4',
              mime: 'video/mp4',
              size: 2 * 1024 * 1024,
            ),
            thumbnails: service,
          ),
        );
        expect(
          find.byKey(const Key('file-type-thumbnail-vid')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('video-play-vid')), findsOneWidget);
        expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
        expect(find.byKey(const Key('file-thumbnail-vid')), findsNothing);
        expect(sourceReads, 1);
        expect(generated, 1);
      },
    );

    testWidgets('pdf card shows the first-page thumbnail with contain fit', (
      tester,
    ) async {
      final service = _service(persisted: {'pdf': _pngBytes});
      addTearDown(service.dispose);
      await _pumpCard(
        tester,
        FileGridCard(
          file: _file(
            id: 'pdf',
            name: 'scan.pdf',
            mime: 'application/pdf',
            size: 4096,
          ),
          thumbnails: service,
        ),
      );
      final image = tester.widget<Image>(
        find.byKey(const Key('file-thumbnail-pdf')),
      );
      expect(image.fit, BoxFit.contain);
      expect(find.byKey(const Key('file-type-thumbnail-pdf')), findsNothing);
      expect(find.text('scan.pdf'), findsOneWidget);
      expect(find.text('PDF document'), findsOneWidget);
      expect(find.text('4.0 KB'), findsOneWidget);
    });

    testWidgets(
      'pdf card falls back to an attractive document thumbnail when rendering fails',
      (tester) async {
        final service = _service(
          sources: {
            'pdf': Uint8List.fromList([1, 2, 3]),
          },
          generator: (file, source) async => null,
        );
        addTearDown(service.dispose);
        await _pumpCard(
          tester,
          FileGridCard(
            file: _file(id: 'pdf', name: 'scan.pdf', mime: 'application/pdf'),
            thumbnails: service,
          ),
        );
        expect(find.byKey(const Key('file-thumbnail-pdf')), findsNothing);
        expect(
          find.byKey(const Key('file-type-thumbnail-pdf')),
          findsOneWidget,
        );
        expect(find.byIcon(Icons.picture_as_pdf_outlined), findsOneWidget);
        expect(find.text('PDF'), findsOneWidget);
        expect(find.text('PDF document'), findsOneWidget);
      },
    );

    testWidgets(
      'document card shows a document-type thumbnail without decrypting',
      (tester) async {
        var sourceReads = 0;
        final service = _service(onSource: (_) => sourceReads++);
        addTearDown(service.dispose);
        await _pumpCard(
          tester,
          FileGridCard(
            file: _file(
              id: 'doc',
              name: 'contract.docx',
              mime: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
            ),
            thumbnails: service,
          ),
        );
        expect(
          find.byKey(const Key('file-type-thumbnail-doc')),
          findsOneWidget,
        );
        expect(find.byIcon(Icons.description_outlined), findsOneWidget);
        expect(find.text('DOCX'), findsOneWidget);
        expect(find.text('contract.docx'), findsOneWidget);
        expect(find.text('Word document'), findsOneWidget);
        expect(sourceReads, 0);
      },
    );

    testWidgets('unknown card shows an appropriate file-type icon card', (
      tester,
    ) async {
      var sourceReads = 0;
      final service = _service(onSource: (_) => sourceReads++);
      addTearDown(service.dispose);
      await _pumpCard(
        tester,
        FileGridCard(
          file: _file(
            id: 'bin',
            name: 'mystery.xyz',
            mime: 'application/octet-stream',
            size: 512,
          ),
          thumbnails: service,
        ),
      );
      expect(find.byKey(const Key('file-type-thumbnail-bin')), findsOneWidget);
      expect(find.byIcon(Icons.insert_drive_file_outlined), findsOneWidget);
      expect(find.text('XYZ'), findsOneWidget);
      expect(find.text('mystery.xyz'), findsOneWidget);
      expect(find.text('XYZ file'), findsOneWidget);
      expect(find.text('512 B'), findsOneWidget);
      expect(sourceReads, 0);
    });

    testWidgets('card uses theme tokens and lights up on hover', (
      tester,
    ) async {
      final service = _service();
      addTearDown(service.dispose);
      await _pumpCard(
        tester,
        FileGridCard(
          file: _file(id: 'pdf', name: 'scan.pdf', mime: 'application/pdf'),
          thumbnails: service,
        ),
        brightness: Brightness.dark,
      );
      final containerFinder = find.descendant(
        of: find.byType(FileGridCard),
        matching: find.byType(AnimatedContainer),
      );
      BoxDecoration decoration() =>
          tester.widget<AnimatedContainer>(containerFinder).decoration!
              as BoxDecoration;
      final scheme = buildJidarTheme(Brightness.dark).colorScheme;
      expect(decoration().color, scheme.surfaceContainerLow);
      expect((decoration().border! as Border).top.color, scheme.outlineVariant);
      final before = decoration().boxShadow!.first.color.a;

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(find.byType(FileGridCard)));
      await tester.pumpAndSettle();
      final after = decoration().boxShadow!.first.color.a;
      expect(after, greaterThan(before));
      await mouse.removePointer();
    });
  });

  testWidgets('files page keeps list view and toggles to the preview grid', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    final seedHandle = await backend.unlock('vault', 'correct-secret');
    final collection = await backend.createCollection(
      seedHandle,
      'Projects',
      'folder',
      '#3F6B5C',
      0,
    );
    final image = await backend.importFile(
      seedHandle,
      collection.id,
      'holiday.png',
      'image/png',
      Uint8List.fromList(_pngBytes),
    );
    await backend.setFileThumbnail(
      seedHandle,
      image.id,
      Uint8List.fromList(_pngBytes),
    );
    final video = await backend.importFile(
      seedHandle,
      collection.id,
      'clip.mp4',
      'video/mp4',
      Uint8List(2048),
    );
    final pdf = await backend.importFile(
      seedHandle,
      collection.id,
      'scan.pdf',
      'application/pdf',
      Uint8List(4096),
    );
    await backend.setFileThumbnail(
      seedHandle,
      pdf.id,
      Uint8List.fromList(_pngBytes),
    );
    final doc = await backend.importFile(
      seedHandle,
      collection.id,
      'contract.docx',
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      Uint8List(1024),
    );
    final unknown = await backend.importFile(
      seedHandle,
      collection.id,
      'archive.xyz',
      'application/octet-stream',
      Uint8List(512),
    );
    await backend.lock(seedHandle);
    final allFiles = [image, video, pdf, doc, unknown];

    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('unlock-passphrase')),
      'correct-secret',
    );
    await tester.tap(find.byKey(const Key('unlock-button')));
    await tester.pumpAndSettle();
    final allFilesNav = find.byKey(const Key('section-files'));
    await tester.ensureVisible(allFilesNav);
    await tester.pumpAndSettle();
    await tester.tap(allFilesNav);
    await tester.pumpAndSettle();

    // Default list view is unchanged: ListTiles with name and size/date only.
    expect(find.byKey(const Key('file-list')), findsOneWidget);
    expect(find.byKey(const Key('file-grid')), findsNothing);
    final list = find.byKey(const Key('file-list'));
    expect(
      find.descendant(of: list, matching: find.byType(ListTile)),
      findsNWidgets(allFiles.length),
    );
    expect(
      find.descendant(of: list, matching: find.byType(Image)),
      findsNothing,
    );
    for (final file in allFiles) {
      expect(
        find.descendant(of: list, matching: find.text(file.name)),
        findsOneWidget,
      );
      expect(find.byKey(Key('file-card-${file.id}')), findsNothing);
    }
    expect(
      find.descendant(
        of: list,
        matching: find.textContaining(formatBytes(image.sizeBytes)),
      ),
      findsOneWidget,
    );

    // Toggle to grid: preview cards for every file type.
    await tester.tap(find.byKey(const Key('view-toggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('file-grid')), findsOneWidget);
    expect(find.byKey(const Key('file-list')), findsNothing);
    for (final file in allFiles) {
      expect(find.byKey(Key('file-card-${file.id}')), findsOneWidget);
    }
    expect(find.byKey(Key('file-thumbnail-${image.id}')), findsOneWidget);
    expect(find.byKey(Key('file-thumbnail-${pdf.id}')), findsOneWidget);
    expect(find.byKey(Key('video-play-${video.id}')), findsOneWidget);
    expect(find.byKey(Key('file-type-thumbnail-${doc.id}')), findsOneWidget);
    expect(
      find.byKey(Key('file-type-thumbnail-${unknown.id}')),
      findsOneWidget,
    );
    expect(find.text('PNG image'), findsOneWidget);
    expect(find.text('MP4 video'), findsOneWidget);
    expect(find.text('PDF document'), findsOneWidget);
    expect(find.text('Word document'), findsOneWidget);
    expect(find.text('XYZ file'), findsOneWidget);

    // Toggle back to list view.
    await tester.tap(find.byKey(const Key('view-toggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('file-list')), findsOneWidget);
    expect(find.byKey(const Key('file-grid')), findsNothing);
    expect(find.byKey(Key('file-card-${image.id}')), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const Key('file-list')),
        matching: find.byType(ListTile),
      ),
      findsNWidgets(allFiles.length),
    );
  });

  testWidgets(
    'real PNG thumbnail generation reduces an image with the engine codec',
    (tester) async {
      final thumbnail = await tester.runAsync(
        () => downscaleImageToPngThumbnail(
          Uint8List.fromList(_pngBytes),
          maxDimension: 1,
        ),
      );
      expect(thumbnail, isNotNull);
      expect(thumbnail!.length, greaterThan(8));
    },
  );
}
