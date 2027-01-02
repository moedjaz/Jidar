import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jidar/backend.dart';
import 'package:jidar/collection_seeds.dart';
import 'package:jidar/fake_backend.dart';
import 'package:jidar/file_thumbnails.dart';
import 'package:jidar/main.dart';
import 'package:jidar/models.dart';
import 'package:jidar/platform/video_temp_files.dart';
import 'package:jidar/state/vault_controller.dart';
import 'package:jidar/video_preview.dart';
import 'package:material_ui/material_ui.dart';

final Uint8List _pngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

class FakeVideoEngine implements VaultVideoEngine {
  final _controller = StreamController<VideoPlaybackStatus>.broadcast();
  final List<String> calls = [];
  final List<Rect> rects = [];
  final List<Duration> seeks = [];
  bool failOpen = false;
  String openError =
      'Windows could not play this video (error 0xC00D5212). The format or codec may be unsupported.';

  @override
  double? get aspectRatio => 16 / 9;

  @override
  Stream<VideoPlaybackStatus> get statuses => _controller.stream;

  void emit(VideoPlaybackStatus status) {
    if (!_controller.isClosed) _controller.add(status);
  }

  @override
  Widget buildSurface(BuildContext context) => const ColoredBox(color: Colors.black);

  @override
  Future<void> open(VaultVideoStream stream, {required String fileName}) async {
    calls.add('open:${stream.url}');
    emit(const VideoPlaybackStatus(phase: VideoPlaybackPhase.opening));
    if (failOpen) {
      emit(VideoPlaybackStatus(phase: VideoPlaybackPhase.error, error: openError));
    }
  }

  @override
  Future<void> setViewRect(Rect rect) async {
    rects.add(rect);
  }

  @override
  Future<void> play() async {
    calls.add('play');
  }

  @override
  Future<void> pause() async {
    calls.add('pause');
  }

  @override
  Future<void> seek(Duration position) async {
    calls.add('seek:${position.inMilliseconds}');
    seeks.add(position);
  }

  @override
  Future<void> dispose() async {
    calls.add('dispose');
    await _controller.close();
  }
}

class _ExportingBackend extends FakeVaultBackend {
  @override
  Future<void> exportFile(int handle, String fileId, String destination) async {
    final bytes = await readFile(handle, fileId);
    File(destination).writeAsBytesSync(bytes, flush: true);
  }
}

class _FailingStreamBackend extends FakeVaultBackend {
  @override
  Future<VaultVideoStream> startVideoStream(int handle, String fileId) async {
    throw StateError('vault is locked');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final openedFiles = <String>[];
  final openedUrls = <String>[];
  var platformOpenFileResult = true;
  var platformOpenExternalUrlResult = true;
  Uint8List? videoThumbnailResponse;

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('jidar/platform'), (call) async {
      switch (call.method) {
        case 'helloAvailable':
        case 'helloHasKey':
          return false;
        case 'setCaptureProtection':
          return false;
        case 'openFile':
          openedFiles.add((call.arguments as Map)['path'] as String);
          return platformOpenFileResult;
        case 'openExternalUrl':
          openedUrls.add((call.arguments as Map)['url'] as String);
          return platformOpenExternalUrlResult;
        case 'extractVideoThumbnail':
          return videoThumbnailResponse;
        default:
          return null;
      }
    });
  });

  setUp(() {
    openedFiles.clear();
    openedUrls.clear();
    platformOpenFileResult = true;
    platformOpenExternalUrlResult = true;
    videoThumbnailResponse = null;
  });

  tearDown(() {
    debugOverrideVideoEngineFactory(null);
    VideoTempFiles.debugCacheDirectory = null;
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

  Future<FakeVaultBackend> seedApp(
    WidgetTester tester, {
    FakeVaultBackend? backend,
    String fileName = 'clip.mp4',
  }) async {
    final b = backend ?? FakeVaultBackend();
    await b.createVault('vault', 'correct-secret');
    final handle = await b.unlock('vault', 'correct-secret');
    final collections = await seedPrebuiltCollections(b, handle);
    final personal = collections.firstWhere((c) => c.name == 'Personal');
    await b.importFile(handle, personal.id, fileName, 'video/mp4', Uint8List.fromList([1, 2, 3, 4]));
    await b.setSetting(handle, 'clipboard_clear_seconds', '0');
    await b.lock(handle);
    return b;
  }

  testWidgets('video preview starts a decrypting stream, plays, seeks and stops on close',
      (tester) async {
    final backend = await seedApp(tester);
    final engine = FakeVideoEngine();
    debugOverrideVideoEngineFactory(() => engine);
    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    await unlock(tester);
    await go(tester, VaultSection.videos);

    await tester.tap(find.text('clip.mp4'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(backend.startedStreamIds, ['stream-1']);
    expect(engine.calls.first, startsWith('open:http://127.0.0.1:'));
    expect(engine.calls.first, contains('/cap-stream-1/stream.mp4'));
    expect(find.byKey(const Key('video-preview-pane')), findsOneWidget);
    expect(find.byKey(const Key('video-loading')), findsOneWidget);
    expect(find.textContaining('No preview available'), findsNothing);

    engine.emit(const VideoPlaybackStatus(
      phase: VideoPlaybackPhase.playing,
      position: Duration(seconds: 2),
      duration: Duration(seconds: 60),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('video-play-pause')), findsOneWidget);
    expect(find.byKey(const Key('video-seek')), findsOneWidget);
    expect(find.text('0:02'), findsOneWidget);
    expect(find.text('1:00'), findsOneWidget);
    final lastRect = engine.rects.last;
    expect(lastRect.width, greaterThan(0));
    expect(lastRect.height, greaterThan(0));

    // Position ticks must not move or repaint the native surface again.
    final rectCalls = engine.rects.length;
    for (var i = 1; i <= 5; i++) {
      engine.emit(VideoPlaybackStatus(
        phase: VideoPlaybackPhase.playing,
        position: Duration(seconds: 2 + i),
        duration: const Duration(seconds: 60),
      ));
    }
    await tester.pumpAndSettle();
    expect(engine.rects.length, rectCalls);
    expect(find.text('0:07'), findsOneWidget);

    // Pause, resume and replay reach the engine.
    await tester.tap(find.byKey(const Key('video-play-pause')));
    await tester.pump();
    expect(engine.calls, contains('pause'));
    engine.emit(const VideoPlaybackStatus(
      phase: VideoPlaybackPhase.paused,
      position: Duration(seconds: 2),
      duration: Duration(seconds: 60),
    ));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.play_arrow), findsOneWidget);
    await tester.tap(find.byKey(const Key('video-play-pause')));
    await tester.pump();
    expect(engine.calls, contains('play'));
    engine.emit(const VideoPlaybackStatus(
      phase: VideoPlaybackPhase.ended,
      position: Duration(seconds: 60),
      duration: Duration(seconds: 60),
    ));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.replay), findsOneWidget);

    // Seeking updates the preview and the engine.
    var slider = tester.widget<Slider>(find.byKey(const Key('video-seek')));
    slider.onChanged!(30000);
    await tester.pump();
    expect(find.text('0:30'), findsOneWidget);
    slider = tester.widget<Slider>(find.byKey(const Key('video-seek')));
    slider.onChangeEnd!(30000);
    await tester.pumpAndSettle();
    expect(engine.seeks.last, const Duration(seconds: 30));

    await tester.tap(find.byTooltip('Close preview'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('video-preview-pane')), findsNothing);
    expect(backend.stoppedStreamIds, contains('stream-1'));
    expect(engine.calls, contains('dispose'));
  });

  testWidgets('video playback failure explains itself and opens the default player',
      (tester) async {
    final tempDir = Directory.systemTemp.createTempSync('jidar-video-temp-');
    addTearDown(() {
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    });
    VideoTempFiles.debugCacheDirectory = tempDir;
    final backend = await seedApp(tester, backend: _ExportingBackend());
    final engine = FakeVideoEngine()..failOpen = true;
    debugOverrideVideoEngineFactory(() => engine);
    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    await unlock(tester);
    await go(tester, VaultSection.videos);

    await tester.tap(find.text('clip.mp4'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('video-preview-error')), findsOneWidget);
    expect(find.text("Can't play this video in Jidar"), findsOneWidget);
    expect(find.textContaining('format or codec may be unsupported'), findsOneWidget);
    expect(find.textContaining('Windows Media Foundation'), findsOneWidget);
    expect(find.textContaining('No preview available'), findsNothing);
    expect(find.byKey(const Key('video-open-default-player')), findsOneWidget);

    await tester.tap(find.byKey(const Key('video-open-default-player')));
    await tester.pumpAndSettle();
    expect(openedFiles, hasLength(1));
    final path = openedFiles.single;
    expect(path, contains('${Platform.pathSeparator}playback${Platform.pathSeparator}'));
    expect(path, endsWith('clip.mp4'));
    expect(File(path).existsSync(), isTrue);
    expect(find.textContaining('Opened in your default player'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Close preview'));
    await tester.pumpAndSettle();
    expect(File(path).existsSync(), isFalse, reason: 'temp plaintext must be deleted on close');
  });

  testWidgets('default player fallback deletes the temp copy when no player accepts it',
      (tester) async {
    final tempDir = Directory.systemTemp.createTempSync('jidar-video-temp-');
    addTearDown(() {
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    });
    VideoTempFiles.debugCacheDirectory = tempDir;
    platformOpenFileResult = false;
    final backend = await seedApp(tester, backend: _ExportingBackend());
    final engine = FakeVideoEngine()..failOpen = true;
    debugOverrideVideoEngineFactory(() => engine);
    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    await unlock(tester);
    await go(tester, VaultSection.videos);

    await tester.tap(find.text('clip.mp4'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('video-open-default-player')));
    await tester.pumpAndSettle();
    expect(openedFiles, hasLength(1));
    expect(find.textContaining('No app on this device can open this video'), findsOneWidget);
    expect(File(openedFiles.single).existsSync(), isFalse);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('stream start failure shows an accurate error instead of a generic preview message',
      (tester) async {
    final backend = await seedApp(tester, backend: _FailingStreamBackend());
    final engine = FakeVideoEngine();
    debugOverrideVideoEngineFactory(() => engine);
    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    await unlock(tester);
    await go(tester, VaultSection.videos);

    await tester.tap(find.text('clip.mp4'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('video-preview-error')), findsOneWidget);
    expect(find.byKey(const Key('video-preview-error-detail')), findsOneWidget);
    expect(find.text('The vault is locked.'), findsOneWidget);
    expect(find.byKey(const Key('video-open-default-player')), findsOneWidget);
    expect(find.textContaining('No preview available'), findsNothing);
    expect(engine.calls, isEmpty);
  });

  testWidgets('link vault video link opens the browser, with a Windows shell fallback',
      (tester) async {
    var launchResult = false;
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
      if (call.method == 'launch' || call.method == 'launchUrl') return launchResult;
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
    final collections = await seedPrebuiltCollections(backend, handle);
    final personal = collections.firstWhere((c) => c.name == 'Personal');
    final link = await backend.addLink(
      handle,
      personal.id,
      folderId: '',
      url: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
      notes: '',
    );
    await backend.enrichLink(handle, link.id);
    await backend.setSetting(handle, 'clipboard_clear_seconds', '0');
    await backend.lock(handle);

    await tester.pumpWidget(JidarApp(backend: backend, vaultPath: 'vault'));
    await tester.pumpAndSettle();
    await unlock(tester);
    await go(tester, VaultSection.links);
    expect(find.text('YouTube video'), findsOneWidget);

    // url_launcher fails: the Windows shell hands the URL to the browser.
    launchResult = false;
    platformOpenExternalUrlResult = true;
    await tester.tap(find.text('YouTube video'));
    await tester.pumpAndSettle();
    expect(openedUrls, ['https://www.youtube.com/watch?v=dQw4w9WgXcQ']);
    expect(find.textContaining('Could not open the browser'), findsNothing);
    expect(clipboardText, isNull);

    // url_launcher succeeds: no shell fallback and no error.
    openedUrls.clear();
    launchResult = true;
    await tester.tap(find.text('YouTube video'));
    await tester.pumpAndSettle();
    expect(openedUrls, isEmpty);
    expect(find.textContaining('Could not open the browser'), findsNothing);
    expect(clipboardText, isNull);
  });

  test('video thumbnail generator uses the Media Foundation frame and falls back to null', () async {
    final file = VaultFile(
      id: 'vid',
      collectionId: 'c1',
      folderId: '',
      name: 'clip.mp4',
      mimeType: 'video/mp4',
      sizeBytes: 4096,
      chunkCount: 1,
      deletedAt: 0,
      createdAt: 0,
      updatedAt: 0,
    );
    if (!Platform.isWindows) {
      expect(thumbnailEligible(file), isFalse);
      expect(await generateFileThumbnail(file, Uint8List.fromList([1, 2, 3])), isNull);
      return;
    }
    expect(thumbnailEligible(file), isTrue);
    videoThumbnailResponse = _pngBytes;
    final thumb = await generateFileThumbnail(file, Uint8List.fromList([1, 2, 3]));
    expect(thumb, isNotNull);
    expect(thumb!.length, greaterThan(8));
    videoThumbnailResponse = null;
    expect(await generateFileThumbnail(file, Uint8List.fromList([1, 2, 3])), isNull);
  });

  testWidgets('Windows video engine shows decoded frames in a Flutter texture', (tester) async {
    if (!Platform.isWindows) return;
    debugOverrideVideoEngineFactory(null);
    final calls = <MethodCall>[];
    const codec = StandardMethodCodec();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('jidar/video'), (call) async {
      calls.add(call);
      if (call.method == 'videoGetTextureId') return 7;
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('jidar/video'), null);
    });

    final engine = createPlatformVideoEngine();
    final statuses = <VideoPlaybackStatus>[];
    final subscription = engine.statuses.listen(statuses.add);
    addTearDown(subscription.cancel);

    late StateSetter rebuild;
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: StatefulBuilder(builder: (context, setState) {
        rebuild = setState;
        return engine.buildSurface(context);
      }),
    ));
    expect(find.byKey(const Key('video-surface')), findsNothing);
    expect(engine.aspectRatio, isNull);

    await engine.open(
      const VaultVideoStream(
        id: 'stream-1',
        url: 'http://127.0.0.1:4321/video/stream-1',
        mimeType: 'video/mp4',
        sizeBytes: 4096,
      ),
      fileName: 'clip.mp4',
    );
    expect(
      calls.map((call) => call.method).toList(),
      containsAllInOrder(['videoGetTextureId', 'videoOpen']),
    );
    expect((calls[1].arguments as Map)['url'], 'http://127.0.0.1:4321/video/stream-1');

    rebuild(() {});
    await tester.pump();
    expect(find.byKey(const Key('video-surface')), findsOneWidget);
    final texture = tester.widget<Texture>(find.byKey(const Key('video-surface')));
    expect(texture.textureId, 7);

    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
      'jidar/video',
      codec.encodeMethodCall(const MethodCall('videoEvent', {
        'state': 'playing',
        'positionMs': 120,
        'durationMs': 2000,
        'error': '',
        'aspectRatio': 1.5,
      })),
      (_) {},
    );
    await tester.pump();
    expect(statuses.last.phase, VideoPlaybackPhase.playing);
    expect(statuses.last.position, const Duration(milliseconds: 120));
    expect(engine.aspectRatio, 1.5);

    await engine.setViewRect(const Rect.fromLTWH(12, 24, 640, 360));
    expect(calls.last.method, 'videoSetRect');
    expect(calls.last.arguments, {'left': 12, 'top': 24, 'width': 640, 'height': 360});

    await engine.dispose();
    expect(calls.last.method, 'videoStop');
  });

  test('VideoTempFiles removes decrypted temp copies on cleanup', () async {
    final tempDir = Directory.systemTemp.createTempSync('jidar-video-temp-');
    addTearDown(() => tempDir.deleteSync(recursive: true));
    VideoTempFiles.debugCacheDirectory = tempDir;
    final path = await VideoTempFiles.prepare(
      exportFile: (destination) => File(destination).writeAsString('plaintext-video'),
      fileName: 'my clip.mp4',
    );
    expect(path, isNotNull);
    expect(File(path!).existsSync(), isTrue);
    await VideoTempFiles.cleanupAll();
    expect(File(path).existsSync(), isFalse);
  });
}
