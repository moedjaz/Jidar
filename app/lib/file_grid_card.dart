import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'file_kinds.dart';
import 'file_thumbnails.dart';
import 'models.dart';

/// Coarse visual category used for a file card's placeholder and icon.
enum FileVisualKind {
  image,
  heic,
  video,
  pdf,
  word,
  spreadsheet,
  presentation,
  text,
  audio,
  archive,
  code,
  unknown,
}

String _extensionOf(String name) {
  final lower = name.toLowerCase();
  final dot = lower.lastIndexOf('.');
  if (dot < 0 || dot == lower.length - 1) return '';
  return lower.substring(dot + 1);
}

FileVisualKind visualKindFor(VaultFile file) {
  final ext = _extensionOf(file.name);
  final mime = file.mimeType.toLowerCase();
  if (ext == 'heic' ||
      ext == 'heif' ||
      mime.startsWith('image/heic') ||
      mime.startsWith('image/heif')) {
    return FileVisualKind.heic;
  }
  if (photoExtensions.contains(ext) || mime.startsWith('image/')) {
    return FileVisualKind.image;
  }
  if (videoExtensions.contains(ext) || mime.startsWith('video/')) {
    return FileVisualKind.video;
  }
  switch (ext) {
    case 'pdf':
      return FileVisualKind.pdf;
    case 'doc':
    case 'docx':
    case 'odt':
    case 'rtf':
      return FileVisualKind.word;
    case 'xls':
    case 'xlsx':
    case 'ods':
    case 'csv':
    case 'tsv':
      return FileVisualKind.spreadsheet;
    case 'ppt':
    case 'pptx':
    case 'odp':
      return FileVisualKind.presentation;
    case 'txt':
    case 'log':
    case 'md':
    case 'markdown':
    case 'json':
    case 'yaml':
    case 'yml':
    case 'env':
    case 'ini':
    case 'toml':
    case 'xml':
    case 'html':
    case 'htm':
      return FileVisualKind.text;
    case 'mp3':
    case 'wav':
    case 'flac':
    case 'aac':
    case 'ogg':
    case 'm4a':
    case 'opus':
      return FileVisualKind.audio;
    case 'zip':
    case 'rar':
    case '7z':
    case 'tar':
    case 'gz':
    case 'bz2':
    case 'xz':
    case 'iso':
      return FileVisualKind.archive;
    case 'dart':
    case 'js':
    case 'ts':
    case 'py':
    case 'rs':
    case 'go':
    case 'java':
    case 'kt':
    case 'swift':
    case 'c':
    case 'cpp':
    case 'h':
    case 'sh':
    case 'sql':
    case 'css':
      return FileVisualKind.code;
  }
  if (mime == 'application/pdf') return FileVisualKind.pdf;
  if (mime.startsWith('audio/')) return FileVisualKind.audio;
  if (mime.startsWith('text/')) return FileVisualKind.text;
  if (mime.contains('word')) return FileVisualKind.word;
  if (mime.contains('sheet')) return FileVisualKind.spreadsheet;
  if (mime.contains('presentation')) return FileVisualKind.presentation;
  if (mime.contains('zip') ||
      mime.contains('compressed') ||
      mime.contains('tar')) {
    return FileVisualKind.archive;
  }
  return FileVisualKind.unknown;
}

String fileTypeLabel(VaultFile file) {
  final kind = visualKindFor(file);
  final ext = _extensionOf(file.name).toUpperCase();
  switch (kind) {
    case FileVisualKind.image:
      return ext.isEmpty ? 'Image' : '$ext image';
    case FileVisualKind.heic:
      return ext.isEmpty ? 'HEIC image' : '$ext image';
    case FileVisualKind.video:
      return ext.isEmpty ? 'Video' : '$ext video';
    case FileVisualKind.pdf:
      return 'PDF document';
    case FileVisualKind.word:
      return ext == 'DOC' || ext == 'DOCX' ? 'Word document' : 'Document';
    case FileVisualKind.spreadsheet:
      if (ext == 'CSV' || ext == 'TSV') return '$ext file';
      return ext == 'XLS' || ext == 'XLSX'
          ? 'Excel spreadsheet'
          : 'Spreadsheet';
    case FileVisualKind.presentation:
      return ext == 'PPT' || ext == 'PPTX'
          ? 'PowerPoint presentation'
          : 'Presentation';
    case FileVisualKind.text:
      switch (ext) {
        case 'MD':
        case 'MARKDOWN':
          return 'Markdown';
        case 'JSON':
          return 'JSON file';
        case 'TXT':
          return 'Text file';
        case 'ENV':
          return 'Environment file';
      }
      return ext.isEmpty ? 'Text file' : '$ext file';
    case FileVisualKind.audio:
      return ext.isEmpty ? 'Audio' : '$ext audio';
    case FileVisualKind.archive:
      return ext.isEmpty ? 'Archive' : '$ext archive';
    case FileVisualKind.code:
      return ext.isEmpty ? 'Source file' : '$ext source';
    case FileVisualKind.unknown:
      return ext.isEmpty ? 'File' : '$ext file';
  }
}

IconData _iconForKind(FileVisualKind kind) {
  switch (kind) {
    case FileVisualKind.image:
    case FileVisualKind.heic:
      return Icons.image_outlined;
    case FileVisualKind.video:
      return Icons.movie_outlined;
    case FileVisualKind.pdf:
      return Icons.picture_as_pdf_outlined;
    case FileVisualKind.word:
      return Icons.description_outlined;
    case FileVisualKind.spreadsheet:
      return Icons.table_chart_outlined;
    case FileVisualKind.presentation:
      return Icons.slideshow_outlined;
    case FileVisualKind.text:
      return Icons.article_outlined;
    case FileVisualKind.audio:
      return Icons.audio_file_outlined;
    case FileVisualKind.archive:
      return Icons.folder_zip_outlined;
    case FileVisualKind.code:
      return Icons.code_outlined;
    case FileVisualKind.unknown:
      return Icons.insert_drive_file_outlined;
  }
}

String _badgeLabel(VaultFile file, FileVisualKind kind) {
  final ext = _extensionOf(file.name).toUpperCase();
  if (ext.isNotEmpty && ext.length <= 5) return ext;
  switch (kind) {
    case FileVisualKind.image:
    case FileVisualKind.heic:
      return 'IMG';
    case FileVisualKind.video:
      return 'VID';
    case FileVisualKind.pdf:
      return 'PDF';
    case FileVisualKind.word:
      return 'DOC';
    case FileVisualKind.spreadsheet:
      return 'XLS';
    case FileVisualKind.presentation:
      return 'PPT';
    case FileVisualKind.text:
      return 'TXT';
    case FileVisualKind.audio:
      return 'AUDIO';
    case FileVisualKind.archive:
      return 'ZIP';
    case FileVisualKind.code:
      return 'CODE';
    case FileVisualKind.unknown:
      return 'FILE';
  }
}

/// Grid card for a vault file with a lazy thumbnail preview, filename, type and size.
class FileGridCard extends StatefulWidget {
  const FileGridCard({
    super.key,
    required this.file,
    required this.thumbnails,
    this.onTap,
    this.trailing,
  });

  final VaultFile file;
  final ThumbnailService thumbnails;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  State<FileGridCard> createState() => _FileGridCardState();
}

class _FileGridCardState extends State<FileGridCard> {
  ThumbnailHandle? _handle;
  Uint8List? _thumbnail;
  String? _thumbnailFileId;
  bool _hovered = false;

  @override
  void initState() {
    super.initState();
    _loadThumbnail();
  }

  @override
  void didUpdateWidget(covariant FileGridCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.file.id != widget.file.id ||
        oldWidget.file.sizeBytes != widget.file.sizeBytes ||
        oldWidget.thumbnails != widget.thumbnails) {
      _loadThumbnail();
    }
  }

  @override
  void dispose() {
    _handle?.cancel();
    _handle = null;
    super.dispose();
  }

  void _loadThumbnail() {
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
      setState(() {
        _thumbnail = bytes;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final radius = BorderRadius.circular(16);
    final kind = visualKindFor(widget.file);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: _hovered
              ? Color.alphaBlend(
                  scheme.primary.withValues(alpha: 0.05),
                  scheme.surfaceContainerLow,
                )
              : scheme.surfaceContainerLow,
          borderRadius: radius,
          border: Border.all(
            color: _hovered
                ? scheme.primary.withValues(alpha: 0.55)
                : scheme.outlineVariant,
          ),
          boxShadow: [
            BoxShadow(
              color: scheme.shadow.withValues(alpha: _hovered ? 0.20 : 0.08),
              blurRadius: _hovered ? 16 : 6,
              offset: Offset(0, _hovered ? 6 : 2),
            ),
          ],
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Material(
              type: MaterialType.transparency,
              child: InkWell(
                onTap: widget.onTap,
                borderRadius: radius,
                hoverColor: scheme.primary.withValues(alpha: 0.04),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AspectRatio(
                      aspectRatio: 16 / 10,
                      child: _buildPreview(context, kind),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(11, 9, 11, 9),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Text(
                                widget.file.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w600,
                                  height: 1.2,
                                ),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    fileTypeLabel(widget.file),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  formatBytes(widget.file.sizeBytes),
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (widget.trailing != null)
              Positioned(top: 6, right: 6, child: widget.trailing!),
          ],
        ),
      ),
    );
  }

  Widget _buildPreview(BuildContext context, FileVisualKind kind) {
    final scheme = Theme.of(context).colorScheme;
    final isVideo = kind == FileVisualKind.video;
    final bytes = _thumbnail;
    Widget content;
    if (bytes != null) {
      content = Image.memory(
        bytes,
        key: Key('file-thumbnail-${widget.file.id}'),
        fit: kind == FileVisualKind.pdf ? BoxFit.contain : BoxFit.cover,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
        errorBuilder: (context, error, stackTrace) => _TypePlaceholder(
          key: Key('file-type-thumbnail-${widget.file.id}'),
          file: widget.file,
          kind: kind,
        ),
      );
      if (kind == FileVisualKind.pdf) {
        content = Padding(padding: const EdgeInsets.all(6), child: content);
      }
    } else if (isVideo) {
      content = _VideoPoster(
        key: Key('file-type-thumbnail-${widget.file.id}'),
        file: widget.file,
      );
    } else {
      content = _TypePlaceholder(
        key: Key('file-type-thumbnail-${widget.file.id}'),
        file: widget.file,
        kind: kind,
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(color: scheme.surfaceContainerHighest),
        ),
        content,
        if (isVideo) ...[
          DecoratedBox(
            decoration: BoxDecoration(
              color: scheme.scrim.withValues(alpha: 0.20),
            ),
          ),
          Center(
            child: Container(
              key: Key('video-play-${widget.file.id}'),
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: scheme.primary,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: scheme.shadow.withValues(alpha: 0.30),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: Icon(
                Icons.play_arrow_rounded,
                color: scheme.onPrimary,
                size: 28,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _VideoPoster extends StatelessWidget {
  const _VideoPoster({super.key, required this.file});

  final VaultFile file;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ext = _extensionOf(file.name).toUpperCase();
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [scheme.surfaceContainerHighest, scheme.primaryContainer],
        ),
      ),
      child: Align(
        alignment: Alignment.bottomLeft,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.movie_outlined,
                size: 16,
                color: scheme.onSurfaceVariant,
              ),
              if (ext.isNotEmpty) ...[
                const SizedBox(width: 4),
                Text(
                  ext,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _TypePlaceholder extends StatelessWidget {
  const _TypePlaceholder({super.key, required this.file, required this.kind});

  final VaultFile file;
  final FileVisualKind kind;

  Color _accent(ColorScheme scheme) {
    switch (kind) {
      case FileVisualKind.pdf:
      case FileVisualKind.word:
      case FileVisualKind.text:
        return scheme.primaryContainer;
      case FileVisualKind.spreadsheet:
      case FileVisualKind.presentation:
        return scheme.secondaryContainer;
      case FileVisualKind.audio:
      case FileVisualKind.archive:
      case FileVisualKind.code:
        return scheme.tertiaryContainer;
      case FileVisualKind.image:
      case FileVisualKind.heic:
      case FileVisualKind.video:
      case FileVisualKind.unknown:
        return scheme.surfaceContainerHigh;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [scheme.surfaceContainerHighest, _accent(scheme)],
        ),
      ),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
          decoration: BoxDecoration(
            color: scheme.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: scheme.outlineVariant),
            boxShadow: [
              BoxShadow(
                color: scheme.shadow.withValues(alpha: 0.10),
                blurRadius: 6,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(_iconForKind(kind), size: 28, color: scheme.primary),
              const SizedBox(height: 2),
              Text(
                _badgeLabel(file, kind),
                style: theme.textTheme.labelSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.8,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
