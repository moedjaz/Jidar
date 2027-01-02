import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jidar/fake_backend.dart';
import 'package:jidar/file_grid_card.dart';
import 'package:jidar/file_thumbnails.dart';
import 'package:jidar/models.dart';
import 'package:jidar/screens/vault_shell.dart';
import 'package:jidar/state/vault_controller.dart';
import 'package:jidar/theme.dart';
import 'package:material_ui/material_ui.dart';

final Uint8List _pngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

VaultFile _file({
  required String id,
  required String name,
  required String mime,
  int size = 2048,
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

class _GatedImportBackend extends FakeVaultBackend {
  final Completer<void> gate = Completer<void>();
  bool gateImports = false;

  @override
  Future<VaultFile> importFile(
    int handle,
    String collectionId,
    String name,
    String mimeType,
    Uint8List data,
  ) async {
    if (gateImports) await gate.future;
    return super.importFile(handle, collectionId, name, mimeType, data);
  }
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
          if (call.method == 'extractVideoThumbnail') return _pngBytes;
          return null;
        });
  });

  group('ThumbnailService video caching', () {
    test('caches and persists completed work when its waiter cancels', () async {
      final gate = Completer<void>();
      final started = Completer<void>();
      var sourceReads = 0;
      var generated = 0;
      var persisted = 0;
      final service = ThumbnailService(
        readPersisted: (id) async => null,
        persist: (id, bytes) async {
          persisted++;
        },
        readSource: (id) async {
          sourceReads++;
          return Uint8List.fromList([1, 2, 3]);
        },
        generator: (file, source) async {
          generated++;
          if (!started.isCompleted) started.complete();
          await gate.future;
          return _pngBytes;
        },
      );
      addTearDown(service.dispose);
      final file = _file(id: 'vid', name: 'clip.mp4', mime: 'video/mp4');

      final handle = service.request(file);
      await started.future;
      handle.cancel();
      gate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(service.peek('vid'), _pngBytes);
      final second = service.request(file);
      expect(await second.future, _pngBytes);
      expect(sourceReads, 1);
      expect(generated, 1);
      expect(persisted, 1);
    });

    test('peek returns a cached thumbnail synchronously', () async {
      var generated = 0;
      final service = ThumbnailService(
        readPersisted: (id) async => null,
        persist: (id, bytes) async {},
        readSource: (id) async => Uint8List.fromList([1, 2, 3]),
        generator: (file, source) async {
          generated++;
          return _pngBytes;
        },
      );
      addTearDown(service.dispose);
      final file = _file(id: 'vid', name: 'clip.mp4', mime: 'video/mp4');

      expect(service.peek('vid'), isNull);
      await service.request(file).future;
      expect(service.peek('vid'), _pngBytes);
      expect(generated, 1);
    });
  });

  group('video cards render stably', () {
    testWidgets(
      'a rebuilt video card keeps its extracted frame and never re-extracts',
      (tester) async {
        var generated = 0;
        final service = ThumbnailService(
          readPersisted: (id) async => null,
          persist: (id, bytes) async {},
          readSource: (id) async => Uint8List.fromList([1, 2, 3]),
          generator: (file, source) async {
            generated++;
            return _pngBytes;
          },
        );
        addTearDown(service.dispose);
        final file = _file(id: 'vid', name: 'clip.mp4', mime: 'video/mp4');

        Widget build() => MaterialApp(
          theme: buildJidarTheme(Brightness.light),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 220,
                height: 262,
                child: FileGridCard(
                  key: const ValueKey('video-card'),
                  file: file,
                  thumbnails: service,
                ),
              ),
            ),
          ),
        );

        await tester.pumpWidget(build());
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('file-thumbnail-vid')), findsOneWidget);
        expect(generated, 1);

        for (var i = 0; i < 5; i++) {
          await tester.pumpWidget(build());
          await tester.pump();
          expect(
            find.byKey(const Key('file-thumbnail-vid')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('file-type-thumbnail-vid')),
            findsNothing,
          );
        }
        expect(generated, 1);
      },
    );

    testWidgets(
      'a recreated video card shows the cached frame on its first frame',
      (tester) async {
        var generated = 0;
        final service = ThumbnailService(
          readPersisted: (id) async => null,
          persist: (id, bytes) async {},
          readSource: (id) async => Uint8List.fromList([1, 2, 3]),
          generator: (file, source) async {
            generated++;
            return _pngBytes;
          },
        );
        addTearDown(service.dispose);
        final file = _file(id: 'vid', name: 'clip.mp4', mime: 'video/mp4');
        await service.request(file).future;
        expect(generated, 1);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildJidarTheme(Brightness.light),
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 220,
                  height: 262,
                  child: FileGridCard(file: file, thumbnails: service),
                ),
              ),
            ),
          ),
        );
        // First pumped frame, before any async thumbnail future resolves.
        expect(find.byKey(const Key('file-thumbnail-vid')), findsOneWidget);
        expect(find.byKey(const Key('file-type-thumbnail-vid')), findsNothing);
        expect(generated, 1);
      },
    );

    testWidgets('MPEG videos use the same video poster and play overlay', (
      tester,
    ) async {
      final service = ThumbnailService(
        readPersisted: (id) async => null,
        persist: (id, bytes) async {},
        readSource: (id) async => Uint8List.fromList([1, 2, 3]),
        generator: (file, source) async => null,
      );
      addTearDown(service.dispose);
      final file = _file(
        id: 'mpg',
        name: 'holiday.mpg',
        mime: 'application/octet-stream',
      );
      expect(visualKindFor(file), FileVisualKind.video);
      expect(fileTypeLabel(file), 'MPG video');

      await tester.pumpWidget(
        MaterialApp(
          theme: buildJidarTheme(Brightness.light),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 220,
                height: 262,
                child: FileGridCard(file: file, thumbnails: service),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('video-play-mpg')), findsOneWidget);
      expect(find.byKey(const Key('file-type-thumbnail-mpg')), findsOneWidget);
      expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
    });
  });

  testWidgets(
    'the activity banner does not recreate video cards or re-run thumbnails',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final backend = _GatedImportBackend();
      await backend.createVault('vault', 'correct-secret');
      final controller = VaultController(backend: backend, vaultPath: 'vault');
      addTearDown(controller.dispose);
      await controller.init();
      expect(await controller.unlock('correct-secret'), isTrue);
      await controller.importFile(
        'clip.mp4',
        'video/mp4',
        Uint8List.fromList([1, 2, 3, 4]),
      );
      final video = controller.files.single;
      var generated = 0;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildJidarTheme(Brightness.light),
          home: VaultShell(
            controller: controller,
            thumbnailGenerator: (file, source) async {
              generated++;
              return _pngBytes;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('section-videos')));
      await tester.tap(find.byKey(const Key('section-videos')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('view-toggle')));
      await tester.pumpAndSettle();
      expect(find.byKey(Key('file-thumbnail-${video.id}')), findsOneWidget);
      expect(generated, 1);

      backend.gateImports = true;
      final pending = controller.importFile(
        'clip2.mp4',
        'video/mp4',
        Uint8List.fromList([5, 6, 7, 8]),
      );
      await tester.pump();
      expect(find.textContaining('Encrypting'), findsOneWidget);
      expect(find.byKey(Key('file-thumbnail-${video.id}')), findsOneWidget);
      expect(find.byKey(Key('file-type-thumbnail-${video.id}')), findsNothing);
      expect(generated, 1);

      backend.gate.complete();
      await pending;
      await tester.pump();
      // Activity ended and the list reloaded: the existing card must not flash
      // back to its placeholder or restart extraction.
      expect(find.byKey(Key('file-thumbnail-${video.id}')), findsOneWidget);
      expect(find.byKey(Key('file-type-thumbnail-${video.id}')), findsNothing);
      await tester.pumpAndSettle();
      expect(find.byKey(Key('file-thumbnail-${video.id}')), findsOneWidget);
      expect(generated, 2);
    },
  );

  test('JidarTokens have value equality for stable theme comparisons', () {
    final lightA = buildJidarTheme(Brightness.light).extension<JidarTokens>();
    final lightB = buildJidarTheme(Brightness.light).extension<JidarTokens>();
    final dark = buildJidarTheme(Brightness.dark).extension<JidarTokens>();
    expect(lightA, lightB);
    expect(lightA.hashCode, lightB.hashCode);
    expect(dark, isNot(equals(lightA)));
  });
}
