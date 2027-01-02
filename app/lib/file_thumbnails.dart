import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:pdfrx/pdfrx.dart';

import 'models.dart';
import 'platform/platform_bridge.dart';
import 'previews.dart';

typedef ThumbnailGenerator = Future<Uint8List?> Function(
  VaultFile file,
  Uint8List source,
);

/// Maximum edge length of a stored card thumbnail in pixels.
const int thumbnailMaxDimension = 360;

/// Files whose real visual preview can be generated locally.
bool thumbnailEligible(VaultFile file) {
  if (file.sizeBytes <= 0) return false;
  final kind = previewKindFor(file.name, file.mimeType);
  return kind == PreviewKind.image ||
      kind == PreviewKind.heic ||
      kind == PreviewKind.pdf ||
      (kind == PreviewKind.video && PlatformBridge.supported);
}

/// Cancels an in-flight or queued thumbnail request when a card scrolls away.
class ThumbnailHandle {
  ThumbnailHandle._(this.future, [this._onCancel]);

  final Future<Uint8List?> future;
  void Function()? _onCancel;

  void cancel() {
    final cancel = _onCancel;
    _onCancel = null;
    cancel?.call();
  }
}

class _ThumbnailJob {
  _ThumbnailJob(this.file);
  final VaultFile file;
  final List<Completer<Uint8List?>> waiters = [];
  bool started = false;
}

/// Lazy, bounded thumbnail loader.
///
/// Thumbnails are read from the encrypted vault store when present; otherwise
/// the source is decrypted once, reduced to a small thumbnail and persisted
/// back into the vault as an encrypted blob. Results stay in a bounded LRU
/// memory cache, only a small number of jobs run at once, and queued jobs are
/// dropped when their cards scroll away.
class ThumbnailService {
  ThumbnailService({
    required this.readPersisted,
    required this.persist,
    required this.readSource,
    ThumbnailGenerator? generator,
    this.maxEntries = 80,
    this.maxBytes = 8 * 1024 * 1024,
    this.maxConcurrent = 2,
    this.maxSourceBytes = 64 * 1024 * 1024,
  }) : generator = generator ?? generateFileThumbnail;

  final Future<Uint8List?> Function(String fileId) readPersisted;
  final Future<void> Function(String fileId, Uint8List bytes) persist;
  final Future<Uint8List> Function(String fileId) readSource;
  final ThumbnailGenerator generator;
  final int maxEntries;
  final int maxBytes;
  final int maxConcurrent;
  final int maxSourceBytes;

  final LinkedHashMap<String, Uint8List?> _cache = LinkedHashMap();
  final Map<String, _ThumbnailJob> _jobs = {};
  final List<_ThumbnailJob> _queue = [];
  int _active = 0;
  int _cachedBytes = 0;
  bool _disposed = false;

  int get cachedEntryCount => _cache.length;
  int get cachedByteCount => _cachedBytes;
  int get pendingJobCount => _jobs.length;

  /// Returns a cached thumbnail synchronously without starting any work.
  Uint8List? peek(String fileId) {
    if (!_cache.containsKey(fileId)) return null;
    final bytes = _cache.remove(fileId);
    _cache[fileId] = bytes;
    return bytes;
  }

  ThumbnailHandle request(VaultFile file) {
    if (_cache.containsKey(file.id)) {
      final bytes = _cache.remove(file.id);
      _cache[file.id] = bytes;
      return ThumbnailHandle._(Future<Uint8List?>.value(bytes));
    }
    if (_disposed) {
      return ThumbnailHandle._(Future<Uint8List?>.value(null));
    }
    if (!thumbnailEligible(file) ||
        file.sizeBytes > maxSourceBytes ||
        maxConcurrent <= 0) {
      _cachePut(file.id, null);
      return ThumbnailHandle._(Future<Uint8List?>.value(null));
    }
    final existing = _jobs[file.id];
    if (existing != null) {
      final completer = Completer<Uint8List?>();
      existing.waiters.add(completer);
      return ThumbnailHandle._(
        completer.future,
        () => _cancelWaiter(existing, completer),
      );
    }
    final job = _ThumbnailJob(file);
    final completer = Completer<Uint8List?>();
    job.waiters.add(completer);
    _jobs[file.id] = job;
    _queue.add(job);
    _pump();
    return ThumbnailHandle._(
      completer.future,
      () => _cancelWaiter(job, completer),
    );
  }

  void _cancelWaiter(_ThumbnailJob job, Completer<Uint8List?> completer) {
    if (!job.waiters.remove(completer)) return;
    if (!completer.isCompleted) completer.complete(null);
    if (job.waiters.isEmpty) {
      if (!job.started) {
        _queue.remove(job);
        if (_jobs[job.file.id] == job) _jobs.remove(job.file.id);
      }
    }
  }

  bool _stillWanted(_ThumbnailJob job) => !_disposed && job.waiters.isNotEmpty;

  void _pump() {
    while (!_disposed && _active < maxConcurrent && _queue.isNotEmpty) {
      final job = _queue.removeAt(0);
      if (job.waiters.isEmpty) {
        if (_jobs[job.file.id] == job) _jobs.remove(job.file.id);
        continue;
      }
      job.started = true;
      _active++;
      _run(job).whenComplete(() {
        _active--;
        _pump();
      });
    }
  }

  Future<void> _run(_ThumbnailJob job) async {
    Uint8List? result;
    var loadedFromStore = false;
    try {
      if (!_stillWanted(job)) return;
      try {
        final persisted = await readPersisted(job.file.id);
        if (persisted != null && persisted.isNotEmpty) {
          result = persisted;
          loadedFromStore = true;
        }
      } catch (_) {
        result = null;
      }
      if (result == null && _stillWanted(job)) {
        Uint8List? source;
        try {
          source = await readSource(job.file.id);
        } catch (_) {
          source = null;
        }
        if (source != null && source.isNotEmpty && _stillWanted(job)) {
          try {
            result = await generator(job.file, source);
          } catch (_) {
            result = null;
          }
          if (result != null && result.isEmpty) result = null;
        }
      }
      if (result != null && !loadedFromStore) {
        try {
          await persist(job.file.id, result);
        } catch (_) {}
      }
    } finally {
      if (_jobs[job.file.id] == job) _jobs.remove(job.file.id);
      final wanted = _stillWanted(job);
      if (result != null || wanted) _cachePut(job.file.id, result);
      final waiters = List<Completer<Uint8List?>>.from(job.waiters);
      job.waiters.clear();
      for (final waiter in waiters) {
        if (!waiter.isCompleted) waiter.complete(wanted ? result : null);
      }
    }
  }

  void _cachePut(String fileId, Uint8List? bytes) {
    if (_disposed) return;
    final previous = _cache.remove(fileId);
    if (previous != null) _cachedBytes -= previous.length;
    _cache[fileId] = bytes;
    if (bytes != null) _cachedBytes += bytes.length;
    while ((_cache.length > maxEntries || _cachedBytes > maxBytes) &&
        _cache.isNotEmpty) {
      final oldest = _cache.keys.first;
      final removed = _cache.remove(oldest);
      if (removed != null) _cachedBytes -= removed.length;
    }
    if (_cachedBytes < 0) _cachedBytes = 0;
  }

  void dispose() {
    _disposed = true;
    _queue.clear();
    final jobs = _jobs.values.toList();
    _jobs.clear();
    for (final job in jobs) {
      final waiters = List<Completer<Uint8List?>>.from(job.waiters);
      job.waiters.clear();
      for (final waiter in waiters) {
        if (!waiter.isCompleted) waiter.complete(null);
      }
    }
    _cache.clear();
    _cachedBytes = 0;
  }
}

Future<void>? _pdfrxInitialization;

Future<void> _ensurePdfrx() async {
  final pending = _pdfrxInitialization ??= pdfrxFlutterInitialize();
  try {
    await pending;
  } catch (_) {
    if (identical(_pdfrxInitialization, pending)) _pdfrxInitialization = null;
    rethrow;
  }
}

/// Generates a small PNG thumbnail from a decrypted source file.
///
/// Returns `null` for types without a local renderer or unsupported content so
/// the card falls back to its type placeholder.
Future<Uint8List?> generateFileThumbnail(
  VaultFile file,
  Uint8List source,
) async {
  final kind = previewKindFor(file.name, file.mimeType);
  try {
    switch (kind) {
      case PreviewKind.image:
        return await downscaleImageToPngThumbnail(source);
      case PreviewKind.heic:
        final decoded = await PlatformBridge.decodeImageToPng(source);
        if (decoded != null && decoded.isNotEmpty) {
          return await downscaleImageToPngThumbnail(decoded);
        }
        return await downscaleImageToPngThumbnail(source);
      case PreviewKind.pdf:
        return await renderPdfFirstPageThumbnail(source, file.name);
      case PreviewKind.video:
        if (!PlatformBridge.supported) return null;
        final frame = await PlatformBridge.extractVideoThumbnail(source);
        if (frame != null && frame.isNotEmpty) {
          return await downscaleImageToPngThumbnail(frame);
        }
        return null;
      default:
        return null;
    }
  } catch (_) {
    return null;
  }
}

/// Decodes an image with Flutter's native codec at a reduced target size so a
/// full-resolution bitmap is never materialised for a card.
Future<Uint8List?> downscaleImageToPngThumbnail(
  Uint8List bytes, {
  int maxDimension = thumbnailMaxDimension,
}) async {
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? image;
  try {
    buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final width = descriptor.width;
    final height = descriptor.height;
    if (width <= 0 || height <= 0) return null;
    final longest = math.max(width, height);
    final scale = longest > maxDimension ? maxDimension / longest : 1.0;
    final targetWidth = math.max(1, (width * scale).round());
    final targetHeight = math.max(1, (height * scale).round());
    codec = await descriptor.instantiateCodec(
      targetWidth: targetWidth,
      targetHeight: targetHeight,
    );
    final frame = await codec.getNextFrame();
    image = frame.image;
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) return null;
    return Uint8List.fromList(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
  } catch (_) {
    return null;
  } finally {
    image?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer?.dispose();
  }
}

/// Renders the first page of a PDF with pdfrx into a small PNG thumbnail.
Future<Uint8List?> renderPdfFirstPageThumbnail(
  Uint8List bytes,
  String sourceName, {
  int maxDimension = thumbnailMaxDimension,
}) async {
  PdfDocument? document;
  ui.Image? image;
  try {
    await _ensurePdfrx();
    document = await PdfDocument.openData(
      bytes,
      sourceName: sourceName,
      useProgressiveLoading: false,
    );
    if (document.pages.isEmpty) return null;
    final page = document.pages.first;
    final pageWidth = page.width;
    final pageHeight = page.height;
    if (pageWidth <= 0 || pageHeight <= 0) return null;
    final longest = math.max(pageWidth, pageHeight);
    final scale = longest > maxDimension ? maxDimension / longest : 1.0;
    final rendered = await page.render(
      fullWidth: pageWidth * scale,
      fullHeight: pageHeight * scale,
    );
    if (rendered == null) return null;
    try {
      image = await rendered.createImage();
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) return null;
      return Uint8List.fromList(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
    } finally {
      rendered.dispose();
    }
  } catch (_) {
    return null;
  } finally {
    image?.dispose();
    await document?.dispose();
  }
}
