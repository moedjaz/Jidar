import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'file_grid_card.dart';
import 'file_thumbnails.dart';
import 'models.dart';

/// Small encrypted-thumbnail tile used by the ID & Cards image gallery.
class DocumentImageThumb extends StatefulWidget {
  const DocumentImageThumb({
    super.key,
    required this.file,
    required this.thumbnails,
    this.size = 56,
    this.onTap,
  });

  final VaultFile file;
  final ThumbnailService thumbnails;
  final double size;
  final VoidCallback? onTap;

  @override
  State<DocumentImageThumb> createState() => _DocumentImageThumbState();
}

class _DocumentImageThumbState extends State<DocumentImageThumb> {
  ThumbnailHandle? _handle;
  Uint8List? _thumbnail;
  String? _thumbnailFileId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant DocumentImageThumb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.file.id != widget.file.id ||
        oldWidget.file.sizeBytes != widget.file.sizeBytes ||
        oldWidget.thumbnails != widget.thumbnails) {
      _load();
    }
  }

  @override
  void dispose() {
    _handle?.cancel();
    _handle = null;
    super.dispose();
  }

  void _load() {
    final fileId = widget.file.id;
    _handle?.cancel();
    _handle = null;
    if (!thumbnailEligible(widget.file)) {
      _thumbnail = null;
      _thumbnailFileId = fileId;
      return;
    }
    final cached = widget.thumbnails.peek(fileId);
    if (cached != null) {
      _thumbnail = cached;
    } else if (_thumbnailFileId != fileId) {
      _thumbnail = null;
    }
    _thumbnailFileId = fileId;
    final handle = widget.thumbnails.request(widget.file);
    _handle = handle;
    handle.future.then((bytes) {
      if (!mounted || _handle != handle) return;
      if (bytes == null && _thumbnail != null) return;
      setState(() => _thumbnail = bytes);
    });
  }

  IconData get _placeholderIcon {
    switch (visualKindFor(widget.file)) {
      case FileVisualKind.image:
      case FileVisualKind.heic:
        return Icons.image_outlined;
      case FileVisualKind.pdf:
        return Icons.picture_as_pdf_outlined;
      case FileVisualKind.video:
        return Icons.movie_outlined;
      default:
        return Icons.insert_drive_file_outlined;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(10);
    final bytes = _thumbnail;
    return Tooltip(
      message: widget.file.name,
      child: Material(
        color: scheme.surfaceContainerHigh,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: widget.onTap,
          child: SizedBox(
            width: widget.size,
            height: widget.size,
            child: bytes != null
                ? Image.memory(
                    bytes,
                    key: Key('document-image-thumb-image-${widget.file.id}'),
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => _placeholder(scheme),
                  )
                : _placeholder(scheme),
          ),
        ),
      ),
    );
  }

  Widget _placeholder(ColorScheme scheme) {
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Center(
        child: Icon(_placeholderIcon, size: widget.size * 0.44, color: scheme.onSurfaceVariant),
      ),
    );
  }
}
