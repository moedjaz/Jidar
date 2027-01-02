import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart' show MethodChannel, MissingPluginException, PlatformException;
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import 'backend.dart';
import 'models.dart';
import 'platform/video_temp_files.dart';
import 'state/vault_controller.dart';
import 'theme.dart';

enum VideoPlaybackPhase { opening, playing, paused, ended, error }

class VideoPlaybackStatus {
  const VideoPlaybackStatus({
    required this.phase,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.error = '',
  });

  final VideoPlaybackPhase phase;
  final Duration position;
  final Duration duration;
  final String error;
}

/// Platform playback engine used by the video preview dialog.
abstract class VaultVideoEngine {
  Stream<VideoPlaybackStatus> get statuses;
  double? get aspectRatio;
  Widget buildSurface(BuildContext context);

  /// Opens [stream] (a loopback URL from the Rust core) in [fileName].
  Future<void> open(VaultVideoStream stream, {required String fileName});

  /// Places the native surface at [rect] (physical pixels). No-op where the
  /// player renders inside the Flutter tree.
  Future<void> setViewRect(Rect rect);
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);
  Future<void> dispose();
}

typedef VaultVideoEngineFactory = VaultVideoEngine Function();
VaultVideoEngineFactory? _debugEngineFactory;

/// Overrides the platform engine in widget tests; pass null to restore.
void debugOverrideVideoEngineFactory(VaultVideoEngineFactory? factory) {
  _debugEngineFactory = factory;
}

VaultVideoEngine createPlatformVideoEngine() {
  final debug = _debugEngineFactory;
  if (debug != null) return debug();
  if (Platform.isWindows) return _WindowsVideoEngine();
  if (Platform.isAndroid) return _AndroidVideoEngine();
  return _UnsupportedVideoEngine();
}

class _UnsupportedVideoEngine implements VaultVideoEngine {
  final _controller = StreamController<VideoPlaybackStatus>.broadcast();

  @override
  double? get aspectRatio => 16 / 9;

  @override
  Stream<VideoPlaybackStatus> get statuses => _controller.stream;

  @override
  Widget buildSurface(BuildContext context) => const SizedBox.shrink();

  @override
  Future<void> open(VaultVideoStream stream, {required String fileName}) async {
    if (!_controller.isClosed) {
      _controller.add(const VideoPlaybackStatus(
        phase: VideoPlaybackPhase.error,
        error: 'In-app video playback is not available on this platform.',
      ));
    }
  }

  @override
  Future<void> setViewRect(Rect rect) async {}

  @override
  Future<void> play() async {}

  @override
  Future<void> pause() async {}

  @override
  Future<void> seek(Duration position) async {}

  @override
  Future<void> dispose() async {
    await _controller.close();
  }
}

class _WindowsVideoEngine implements VaultVideoEngine {
  static const _channel = MethodChannel('jidar/video');
  final _controller = StreamController<VideoPlaybackStatus>.broadcast();
  VideoPlaybackStatus _last = const VideoPlaybackStatus(phase: VideoPlaybackPhase.opening);
  int? _textureId;
  double? _aspectRatio;
  bool _handlerSet = false;
  bool _disposed = false;

  void _emit(VideoPlaybackStatus status) {
    _last = status;
    if (_disposed || _controller.isClosed) return;
    _controller.add(status);
  }

  Future<void> _invoke(String method, [Object? arguments]) async {
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } on MissingPluginException {
      _emit(const VideoPlaybackStatus(
        phase: VideoPlaybackPhase.error,
        error: 'Windows video playback is not available in this build.',
      ));
    } on PlatformException catch (e) {
      if (_last.phase != VideoPlaybackPhase.error) {
        _emit(VideoPlaybackStatus(
          phase: VideoPlaybackPhase.error,
          error: e.message ?? 'Windows could not play this video.',
        ));
      }
    } catch (_) {}
  }

  void _ensureHandler() {
    if (_handlerSet) return;
    _handlerSet = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'videoEvent') {
        final args = call.arguments;
        if (args is Map) {
          final state = args['state'] as String? ?? '';
          final phase = switch (state) {
            'opening' => VideoPlaybackPhase.opening,
            'playing' => VideoPlaybackPhase.playing,
            'paused' => VideoPlaybackPhase.paused,
            'ended' => VideoPlaybackPhase.ended,
            'error' => VideoPlaybackPhase.error,
            _ => VideoPlaybackPhase.opening,
          };
          final aspect = (args['aspectRatio'] as num?)?.toDouble();
          if (aspect != null && aspect > 0) _aspectRatio = aspect;
          _emit(VideoPlaybackStatus(
            phase: phase,
            position: Duration(milliseconds: (args['positionMs'] as num?)?.toInt() ?? 0),
            duration: Duration(milliseconds: (args['durationMs'] as num?)?.toInt() ?? 0),
            error: args['error'] as String? ?? '',
          ));
        }
      }
      return null;
    });
  }

  @override
  double? get aspectRatio => _aspectRatio;

  @override
  Stream<VideoPlaybackStatus> get statuses => _controller.stream;

  @override
  Widget buildSurface(BuildContext context) {
    final textureId = _textureId;
    if (textureId == null) return const ColoredBox(color: Colors.black);
    return Texture(
      key: const Key('video-surface'),
      textureId: textureId,
    );
  }

  @override
  Future<void> open(VaultVideoStream stream, {required String fileName}) async {
    _ensureHandler();
    try {
      _textureId = await _channel.invokeMethod<int>('videoGetTextureId');
    } on MissingPluginException {
      // _invoke below reports the missing plugin through the status stream.
    } catch (_) {
      _textureId = null;
    }
    await _invoke('videoOpen', {'url': stream.url});
  }

  @override
  Future<void> setViewRect(Rect rect) => _invoke('videoSetRect', {
        'left': rect.left.round(),
        'top': rect.top.round(),
        'width': rect.width.round(),
        'height': rect.height.round(),
      });

  @override
  Future<void> play() => _invoke('videoPlay');

  @override
  Future<void> pause() => _invoke('videoPause');

  @override
  Future<void> seek(Duration position) => _invoke('videoSeek', {
        'positionMs': position.inMilliseconds,
      });

  @override
  Future<void> dispose() async {
    _disposed = true;
    try {
      await _channel.invokeMethod<void>('videoStop');
    } catch (_) {}
    if (!_controller.isClosed) await _controller.close();
  }
}

class _AndroidVideoEngine implements VaultVideoEngine {
  final _controller = StreamController<VideoPlaybackStatus>.broadcast();
  VideoPlayerController? _player;
  bool _disposed = false;

  void _notify() {
    final player = _player;
    if (player == null || _disposed || _controller.isClosed) return;
    final value = player.value;
    VideoPlaybackPhase phase;
    var error = '';
    if (value.hasError) {
      phase = VideoPlaybackPhase.error;
      error = value.errorDescription ?? 'The platform player could not play this video.';
    } else if (value.isCompleted) {
      phase = VideoPlaybackPhase.ended;
    } else if (value.isPlaying) {
      phase = VideoPlaybackPhase.playing;
    } else if (value.isInitialized) {
      phase = VideoPlaybackPhase.paused;
    } else {
      phase = VideoPlaybackPhase.opening;
    }
    _controller.add(VideoPlaybackStatus(
      phase: phase,
      position: value.position,
      duration: value.duration,
      error: error,
    ));
  }

  @override
  double? get aspectRatio {
    final player = _player;
    if (player == null) return null;
    final ratio = player.value.aspectRatio;
    return ratio > 0 ? ratio : null;
  }

  @override
  Stream<VideoPlaybackStatus> get statuses => _controller.stream;

  @override
  Widget buildSurface(BuildContext context) {
    final player = _player;
    if (player == null) return const ColoredBox(color: Colors.black);
    return VideoPlayer(player);
  }

  @override
  Future<void> open(VaultVideoStream stream, {required String fileName}) async {
    try {
      final player = VideoPlayerController.networkUrl(
        Uri.parse(stream.url),
        videoPlayerOptions: VideoPlayerOptions(mixWithOthers: false),
      );
      _player = player;
      player.addListener(_notify);
      _notify();
      await player.initialize();
      if (_disposed) return;
      _notify();
      await player.play();
    } catch (_) {
      if (!_disposed && !_controller.isClosed) {
        _controller.add(const VideoPlaybackStatus(
          phase: VideoPlaybackPhase.error,
          error: 'The platform player could not open this video. The format or codec may be unsupported.',
        ));
      }
    }
  }

  @override
  Future<void> setViewRect(Rect rect) async {}

  @override
  Future<void> play() async {
    final player = _player;
    if (player == null) return;
    if (player.value.isCompleted) {
      await player.seekTo(Duration.zero);
    }
    await player.play();
  }

  @override
  Future<void> pause() async {
    await _player?.pause();
  }

  @override
  Future<void> seek(Duration position) async {
    await _player?.seekTo(position);
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    final player = _player;
    _player = null;
    if (player != null) {
      player.removeListener(_notify);
      await player.dispose();
    }
    if (!_controller.isClosed) await _controller.close();
  }
}

String videoMimeForName(String name) {
  final ext = name.toLowerCase().contains('.') ? name.toLowerCase().split('.').last : '';
  switch (ext) {
    case 'mp4':
    case 'm4v':
      return 'video/mp4';
    case 'mov':
      return 'video/quicktime';
    case 'webm':
      return 'video/webm';
    case 'mkv':
      return 'video/x-matroska';
    case 'avi':
      return 'video/x-msvideo';
    case 'wmv':
      return 'video/x-ms-wmv';
    case 'mpg':
    case 'mpeg':
      return 'video/mpeg';
    case '3gp':
      return 'video/3gpp';
    default:
      return 'video/*';
  }
}

/// Video body for the preview dialog: starts a loopback decrypting stream,
/// plays it in-app, and offers an honest fallback when the platform cannot
/// decode it.
class VaultVideoPreview extends StatefulWidget {
  const VaultVideoPreview({
    super.key,
    required this.controller,
    required this.file,
    this.engine,
  });

  final VaultController controller;
  final VaultFile file;
  final VaultVideoEngine? engine;

  @override
  State<VaultVideoPreview> createState() => _VaultVideoPreviewState();
}

class _VaultVideoPreviewState extends State<VaultVideoPreview> {
  final GlobalKey _surfaceKey = GlobalKey();
  VaultVideoEngine? _engine;
  StreamSubscription<VideoPlaybackStatus>? _subscription;
  VaultVideoStream? _stream;
  VideoPlaybackStatus _status = const VideoPlaybackStatus(phase: VideoPlaybackPhase.opening);
  String _streamError = '';
  String? _tempPath;
  bool _externalBusy = false;
  double? _dragMs;
  bool _rectScheduled = false;
  Rect? _reportedRect;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    try {
      final stream = await widget.controller.startVideoStream(widget.file.id);
      if (!mounted) {
        unawaited(widget.controller.stopVideoStream(stream.id));
        return;
      }
      _stream = stream;
      final engine = widget.engine ?? createPlatformVideoEngine();
      _engine = engine;
      _subscription = engine.statuses.listen(_onStatus);
      await engine.open(stream, fileName: widget.file.name);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _streamError = widget.controller.friendlyError(e);
        _status = VideoPlaybackStatus(phase: VideoPlaybackPhase.error, error: _streamError);
      });
    }
  }

  void _onStatus(VideoPlaybackStatus status) {
    if (!mounted) return;
    setState(() => _status = status);
    if (_isSurfaceVisible(status.phase)) {
      _scheduleRect();
    } else {
      _hideNativeSurface();
    }
  }

  bool _isSurfaceVisible(VideoPlaybackPhase phase) =>
      phase == VideoPlaybackPhase.playing ||
      phase == VideoPlaybackPhase.paused ||
      phase == VideoPlaybackPhase.ended;

  void _scheduleRect() {
    if (_rectScheduled) return;
    _rectScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _rectScheduled = false;
      if (!mounted) return;
      _reportRect();
    });
  }

  void _hideNativeSurface() {
    final engine = _engine;
    if (engine == null) return;
    if (_reportedRect == Rect.zero) return;
    _reportedRect = Rect.zero;
    unawaited(engine.setViewRect(Rect.zero));
  }

  void _reportRect() {
    final engine = _engine;
    if (engine == null) return;
    final context = _surfaceKey.currentContext;
    final box = context?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || box.size.isEmpty) {
      _hideNativeSurface();
      return;
    }
    final origin = box.localToGlobal(Offset.zero);
    final dpr = MediaQuery.of(context!).devicePixelRatio;
    final rect = Rect.fromLTWH(
      origin.dx * dpr,
      origin.dy * dpr,
      box.size.width * dpr,
      box.size.height * dpr,
    );
    // Status ticks fire many times a second while playing; only touch the
    // native surface when its rectangle actually changed.
    if (_reportedRect == rect) return;
    _reportedRect = rect;
    unawaited(engine.setViewRect(rect));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_isSurfaceVisible(_status.phase)) _scheduleRect();
  }

  @override
  void dispose() {
    _subscription?.cancel();
    final engine = _engine;
    if (engine != null) unawaited(engine.dispose());
    final stream = _stream;
    if (stream != null) unawaited(widget.controller.stopVideoStream(stream.id));
    final temp = _tempPath;
    _tempPath = null;
    if (temp != null) unawaited(VideoTempFiles.release(temp));
    super.dispose();
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openWithDefaultPlayer() async {
    if (_externalBusy) return;
    setState(() => _externalBusy = true);
    try {
      final path = await VideoTempFiles.prepare(
        exportFile: (destination) => widget.controller.exportFile(widget.file.id, destination),
        fileName: widget.file.name,
      );
      if (path == null) {
        _toast('Could not prepare a temporary copy for the default player.');
        return;
      }
      _tempPath = path;
      final mime = widget.file.mimeType.trim().isNotEmpty
          ? widget.file.mimeType
          : videoMimeForName(widget.file.name);
      final opened = await VideoTempFiles.openExternally(path, mime);
      if (!opened) {
        await VideoTempFiles.release(path);
        _tempPath = null;
        _toast('No app on this device can open this video. Export it from the file menu instead.');
        return;
      }
      _toast('Opened in your default player. The temporary copy is deleted when you close this dialog or lock Jidar.');
    } catch (e) {
      _toast('Could not open the default player: ${widget.controller.friendlyError(e)}');
    } finally {
      if (mounted) setState(() => _externalBusy = false);
    }
  }

  Future<void> _togglePlay() async {
    final engine = _engine;
    if (engine == null) return;
    switch (_status.phase) {
      case VideoPlaybackPhase.playing:
        await engine.pause();
      case VideoPlaybackPhase.paused:
      case VideoPlaybackPhase.ended:
        await engine.play();
      case VideoPlaybackPhase.opening:
      case VideoPlaybackPhase.error:
        break;
    }
  }

  String _formatClock(Duration d) {
    final total = d.inSeconds < 0 ? 0 : d.inSeconds;
    final hours = total ~/ 3600;
    final minutes = (total % 3600) ~/ 60;
    final seconds = total % 60;
    if (hours > 0) {
      return '$hours:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
    }
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  String _caption() {
    switch (_status.phase) {
      case VideoPlaybackPhase.error:
        return 'Plays from the encrypted vault — no plaintext copy is kept.';
      case VideoPlaybackPhase.opening:
        return 'Decrypting on demand — no plaintext video file is saved.';
      case VideoPlaybackPhase.playing:
      case VideoPlaybackPhase.paused:
      case VideoPlaybackPhase.ended:
        return 'Playing from the encrypted vault — no plaintext file is saved.';
    }
  }

  Widget _errorBody(BuildContext context) {
    final theme = Theme.of(context);
    final detail = _status.error.isNotEmpty ? _status.error : _streamError;
    final guidance = Platform.isWindows
        ? 'Windows Media Foundation could not decode this video in the app. It may use a format or codec Windows '
            'does not include (for example MKV, WebM or HEVC). Opening it with your default player uses the codecs you '
            'already have installed, or you can export the file from its menu.'
        : Platform.isAndroid
            ? "The device's built-in player could not decode this video. Open it with another player installed on this "
                'device, or export the file from its menu to use a different app.'
            : 'In-app video playback is not available on this platform. Export the file from its menu to play it externally.';
    return Center(
      key: const Key('video-preview-error'),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.videocam_off_outlined, size: 44, color: theme.colorScheme.primary),
            const SizedBox(height: 12),
            Text(
              "Can't play this video in Jidar",
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            if (detail.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                detail,
                key: const Key('video-preview-error-detail'),
                style: theme.textTheme.bodySmall,
                textAlign: TextAlign.center,
              ),
            ],
            const SizedBox(height: 10),
            Text(
              guidance,
              key: const Key('video-preview-error-guidance'),
              style: theme.textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  Widget _loadingBody(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      key: const Key('video-loading'),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 14),
          Text('Preparing secure playback…', style: theme.textTheme.titleSmall),
          const SizedBox(height: 4),
          Text(
            'The video is decrypted in small chunks as it plays.',
            style: theme.textTheme.bodySmall,
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  Widget _playerBody(BuildContext context) {
    final theme = Theme.of(context);
    final engine = _engine;
    final durationMs = _status.duration.inMilliseconds;
    final positionMs = (_dragMs ?? _status.position.inMilliseconds.toDouble()).clamp(0.0, durationMs > 0 ? durationMs.toDouble() : 1.0);
    final aspectRatio = engine?.aspectRatio ?? (16 / 9);
    return Column(
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              _scheduleRect();
              return Center(
                child: AspectRatio(
                  aspectRatio: aspectRatio,
                  child: ClipRRect(
                    key: _surfaceKey,
                    borderRadius: BorderRadius.circular(8),
                    child: ColoredBox(
                      color: Colors.black,
                      child: engine?.buildSurface(context) ?? const ColoredBox(color: Colors.black),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 2, 8, 0),
          child: Row(
            children: [
              IconButton(
                key: const Key('video-play-pause'),
                tooltip: _status.phase == VideoPlaybackPhase.playing ? 'Pause' : 'Play',
                onPressed: _togglePlay,
                icon: Icon(
                  _status.phase == VideoPlaybackPhase.playing
                      ? Icons.pause
                      : _status.phase == VideoPlaybackPhase.ended
                          ? Icons.replay
                          : Icons.play_arrow,
                ),
              ),
              Text(
                _formatClock(Duration(milliseconds: positionMs.round())),
                key: const Key('video-position'),
                style: theme.textTheme.bodySmall,
              ),
              Expanded(
                child: Slider(
                  key: const Key('video-seek'),
                  value: positionMs,
                  max: durationMs > 0 ? durationMs.toDouble() : 1.0,
                  onChanged: durationMs > 0 ? (value) => setState(() => _dragMs = value) : null,
                  onChangeEnd: durationMs > 0
                      ? (value) {
                          setState(() => _dragMs = null);
                          unawaited(_engine?.seek(Duration(milliseconds: value.round())));
                        }
                      : null,
                ),
              ),
              Text(
                durationMs > 0 ? _formatClock(_status.duration) : '--:--',
                key: const Key('video-duration'),
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = JidarTokens.of(context);
    Widget body;
    if (_streamError.isNotEmpty || _status.phase == VideoPlaybackPhase.error) {
      body = _errorBody(context);
    } else if (_status.phase == VideoPlaybackPhase.opening) {
      body = _loadingBody(context);
    } else {
      body = _playerBody(context);
    }
    return Column(
      key: const Key('video-preview-pane'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: body),
        Divider(height: 1, color: tokens.cardBorder),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 2, 6, 2),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _caption(),
                  style: theme.textTheme.bodySmall,
                ),
              ),
              TextButton.icon(
                key: const Key('video-open-default-player'),
                onPressed: _externalBusy ? null : _openWithDefaultPlayer,
                icon: _externalBusy
                    ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.open_in_new, size: 18),
                label: const Text('Open with default player'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
