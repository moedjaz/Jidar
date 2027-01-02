import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:pdfrx/pdfrx.dart';
import 'package:url_launcher/url_launcher.dart';

import '../document_image_thumb.dart';
import '../file_grid_card.dart';
import '../file_kinds.dart';
import '../file_thumbnails.dart';
import '../models.dart';
import '../platform/platform_bridge.dart';
import '../platform/android_bridge.dart';
import '../previews.dart';
import '../state/vault_controller.dart';
import '../theme.dart';
import '../version.dart';
import '../video_preview.dart';
import '../widgets/brand.dart';
import '../widgets/coffee_ambient.dart';
import '../widgets/jidar_credit.dart';

enum _FileSectionKind { all, documents, photos, videos }

typedef DocumentImagePicker = Future<List<XFile>> Function();
typedef BackupPicker = Future<XFile?> Function();
typedef ExportLocationPicker = Future<String?> Function(String suggestedName);

class VaultShell extends StatefulWidget {
  const VaultShell({
    super.key,
    required this.controller,
    this.thumbnailGenerator,
    this.documentImagePicker,
    this.backupPicker,
    this.exportLocationPicker,
  });

  final VaultController controller;
  final ThumbnailGenerator? thumbnailGenerator;
  final DocumentImagePicker? documentImagePicker;
  final BackupPicker? backupPicker;
  final ExportLocationPicker? exportLocationPicker;

  @override
  State<VaultShell> createState() => _VaultShellState();
}

class _VaultShellState extends State<VaultShell> {
  String _folderFilter = '';
  String _lastViewKey = '';
  String _tagFilter = '';
  String _linkKindFilter = '';
  String _collectionTypeFilter = '';
  bool _dragging = false;
  bool _documentDragging = false;
  late final ThumbnailService _thumbnails;
  bool _helloBusy = false;
  final TextEditingController _documentSearchCtrl = TextEditingController();
  final TextEditingController _secretSearchCtrl = TextEditingController();

  VaultController get c => widget.controller;
  bool _sharedDialogOpen = false;

  @override
  void initState() {
    super.initState();
    _thumbnails = ThumbnailService(
      readPersisted: c.readFileThumbnail,
      persist: c.saveFileThumbnail,
      readSource: c.readFile,
      generator: widget.thumbnailGenerator,
    );
  }

  @override
  void dispose() {
    _thumbnails.dispose();
    _documentSearchCtrl.dispose();
    _secretSearchCtrl.dispose();
    super.dispose();
  }

  Future<bool> _guard(BuildContext context, Future<void> Function() action) async {
    try {
      await action();
      return true;
    } catch (e) {
      if (context.mounted) _toast(context, c.friendlyError(e));
      return false;
    }
  }

  void _maybeConfirmSharedLink(BuildContext context) {
    if (_sharedDialogOpen || c.pendingSharedLink == null) return;
    _sharedDialogOpen = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) {
        _sharedDialogOpen = false;
        return;
      }
      final url = c.pendingSharedLink;
      if (url == null) {
        _sharedDialogOpen = false;
        return;
      }
      final save = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Save shared link?'),
          content: Text(
            'Another app shared this link with Jidar:\n\n$url\n\n'
            'Save it to “${c.currentCollection == null ? 'this collection' : c.collectionDisplayName(c.currentCollection!)}”?',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Discard')),
            FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Save')),
          ],
        ),
      );
      _sharedDialogOpen = false;
      if (!context.mounted) return;
      if (save == true) {
        final error = await c.acceptSharedLink();
        if (error != null && context.mounted) _toast(context, error);
      } else {
        c.dismissSharedLink();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        _maybeConfirmSharedLink(context);
        final viewKey = '${c.section.name}:${c.currentCollection?.id}';
        if (_lastViewKey != viewKey) {
          _lastViewKey = viewKey;
          _folderFilter = '';
        }
        final theme = Theme.of(context);
        final narrow = MediaQuery.sizeOf(context).width < 720;
        final targetLabel = c.currentCollection == null
            ? 'this collection'
            : c.collectionDisplayName(c.currentCollection!);
        final content = _dragging
            ? Padding(
                padding: const EdgeInsets.all(jidarPagePadding),
                child: Container(
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(jidarRadiusLg),
                    border: Border.all(
                      color: theme.colorScheme.primary.withValues(alpha: 0.45),
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.file_download_outlined, size: 40, color: theme.colorScheme.primary),
                      const SizedBox(height: 12),
                      Text(
                        'Drop files to import them into $targetLabel',
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: theme.colorScheme.onPrimaryContainer,
                        ),
                      ),
                    ],
                  ),
                ),
              )
            : AnimatedSwitcher(
                duration: const Duration(milliseconds: 180),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: const Offset(0, 0.012),
                      end: Offset.zero,
                    ).animate(animation),
                    child: child,
                  ),
                ),
                child: KeyedSubtree(
                  key: ValueKey(c.section),
                  child: _sectionContent(context),
                ),
              );
        // Keep the content slot stable so showing or hiding the activity banner
        // never rebuilds the page (and its grid cards/thumbnails) from scratch.
        final body = Column(
          children: [
            if (c.activity != null)
              _ActivityBanner(label: c.activity!)
            else
              const SizedBox.shrink(),
            Expanded(child: content),
          ],
        );
        return CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.keyK, control: true): () => _quickOpen(context),
            const SingleActivator(LogicalKeyboardKey.keyK, meta: true): () => _quickOpen(context),
            const SingleActivator(LogicalKeyboardKey.keyL, control: true): () => c.lock(),
            const SingleActivator(LogicalKeyboardKey.keyL, meta: true): () => c.lock(),
          },
          child: Focus(
            autofocus: true,
            child: narrow
                ? _mobileScaffold(context, body)
                : Scaffold(
                    body: Row(
                      children: [
                        _Sidebar(controller: c, onLock: () => c.lock()),
                        Expanded(
                          child: CoffeeAmbientBackdrop(
                            richness: CoffeeAmbientRichness.subtle,
                            child: body,
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
        );
      },
    );
  }

  Widget _mobileScaffold(BuildContext context, Widget body) {
    const primary = [
      VaultSection.everything,
      VaultSection.notes,
      VaultSection.links,
      VaultSection.search,
    ];
    final theme = Theme.of(context);
    final tokens = JidarTokens.of(context);
    final index = primary.indexOf(c.section);
    return Scaffold(
      appBar: AppBar(
        title: PopupMenuButton<String>(
          key: const Key('mobile-collection-menu'),
          tooltip: 'Switch collection',
          onSelected: (id) => _guard(context, () => c.selectCollection(id)),
          color: theme.colorScheme.primary,
          itemBuilder: (_) => [
            for (final col in c.collections)
              PopupMenuItem(value: col.id, child: Text(c.collectionDisplayName(col))),
          ],
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.folder_outlined, size: 18, color: theme.colorScheme.primary),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  c.currentCollection == null
                      ? 'Jidar'
                      : c.collectionDisplayName(c.currentCollection!),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(height: 1, color: tokens.navBarBorder),
        ),
        actions: [
          IconButton(
            key: const Key('mobile-search'),
            tooltip: 'Search',
            icon: const Icon(Icons.search),
            onPressed: () => c.selectSection(VaultSection.search),
          ),
          IconButton(
            key: const Key('mobile-more'),
            tooltip: 'More',
            icon: const Icon(Icons.more_vert),
            onPressed: () => _showMoreSheet(context),
          ),
        ],
      ),
      body: body,
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          color: tokens.navBarBackground,
          border: Border(top: BorderSide(color: tokens.navBarBorder)),
        ),
        child: NavigationBar(
          selectedIndex: index < 0 ? 0 : index,
          onDestinationSelected: (i) => c.selectSection(primary[i]),
          destinations: const [
            NavigationDestination(icon: Icon(Icons.inventory_2_outlined), label: 'Everything'),
            NavigationDestination(icon: Icon(Icons.sticky_note_2_outlined), label: 'Notes'),
            NavigationDestination(icon: Icon(Icons.link_outlined), label: 'Links'),
            NavigationDestination(icon: Icon(Icons.search), label: 'Search'),
          ],
        ),
      ),
    );
  }

  Future<void> _showMoreSheet(BuildContext context) async {
    const more = [
      (VaultSection.documentFiles, Icons.description_outlined, 'Documents'),
      (VaultSection.photos, Icons.photo_library_outlined, 'Photos'),
      (VaultSection.videos, Icons.video_library_outlined, 'Videos'),
      (VaultSection.recent, Icons.history, 'Recent'),
      (VaultSection.documents, Icons.badge_outlined, 'IDs & Cards'),
      (VaultSection.secrets, Icons.key_outlined, 'Secrets'),
      (VaultSection.expiring, Icons.event_outlined, 'Reminders'),
      (VaultSection.favourites, Icons.star_outline, 'Favourites'),
      (VaultSection.deleted, Icons.delete_outline, 'Trash'),
      (VaultSection.smart, Icons.filter_alt_outlined, 'Smart folders'),
      (VaultSection.settings, Icons.settings_outlined, 'Settings'),
    ];
    await showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) {
        final isDark = Theme.of(sheetContext).brightness == Brightness.dark;
        final scheme = Theme.of(sheetContext).colorScheme;
        return SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 8),
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(top: 10, bottom: 8),
                decoration: BoxDecoration(
                  color: scheme.outline.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            ListTile(
              key: const Key('mobile-new-collection'),
              leading: const Icon(Icons.create_new_folder_outlined),
              title: const Text('New collection'),
              onTap: () async {
                Navigator.pop(sheetContext);
                final name = await _promptText(context, title: 'New collection', label: 'Collection name');
                if (name == null || name.trim().isEmpty) return;
                if (!context.mounted) return;
                await _guard(
                  context,
                  () => c.createCollection(
                    name.trim(),
                    'lock',
                    jidarColours[c.collections.length % jidarColours.length],
                  ),
                );
              },
            ),
            for (final entry in more)
              ListTile(
                key: Key('mobile-section-${entry.$1.name}'),
                leading: Icon(entry.$2),
                title: Text(entry.$3),
                onTap: () {
                  Navigator.pop(sheetContext);
                  c.selectSection(entry.$1);
                },
              ),
            const Divider(height: 1),
            ListTile(
              key: const Key('mobile-theme-toggle'),
              leading: Icon(isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
              title: Text(isDark ? 'Switch to light mode' : 'Switch to dark mode'),
              onTap: () {
                Navigator.pop(sheetContext);
                c.toggleAppearance(isDark ? Brightness.dark : Brightness.light);
              },
            ),
            const Divider(height: 1),
            ListTile(
              key: const Key('mobile-lock'),
              leading: const Icon(Icons.lock_outline),
              title: const Text('Lock vault'),
              onTap: () {
                Navigator.pop(sheetContext);
                c.lock();
              },
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: JidarCredit(
                  key: const Key('mobile-credit'),
                  fontSize: 10.5,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      );
      },
    );
  }

  Widget _sectionContent(BuildContext context) {
    switch (c.section) {
      case VaultSection.everything:
        return _everythingPage(context);
      case VaultSection.files:
        return _fileSectionPage(context, _FileSectionKind.all);
      case VaultSection.documentFiles:
        return _fileSectionPage(context, _FileSectionKind.documents);
      case VaultSection.photos:
        return _fileSectionPage(context, _FileSectionKind.photos);
      case VaultSection.videos:
        return _fileSectionPage(context, _FileSectionKind.videos);
      case VaultSection.notes:
        return _notesPage(context);
      case VaultSection.secrets:
        return _secretsPage(context);
      case VaultSection.documents:
        return _documentsPage(context);
      case VaultSection.links:
        return _linksPage(context);
      case VaultSection.expiring:
        return _remindersPage(context);
      case VaultSection.favourites:
        return _favouritesPage(context);
      case VaultSection.smart:
        return _smartPage(context);
      case VaultSection.recent:
        return _recentPage(context);
      case VaultSection.deleted:
        return _deletedPage(context);
      case VaultSection.search:
        return _searchPage(context);
      case VaultSection.settings:
        return _settingsPage(context);
      case VaultSection.collection:
        return _collectionPage(context);
    }
  }

  // ---------------------------------------------------------------- files

  Widget _everythingPage(BuildContext context) {
    final collection = c.currentCollection;
    if (collection == null) {
      return const _EmptyState(
        icon: Icons.collections_bookmark_outlined,
        title: 'No collection selected',
        hint: '',
      );
    }
    final tiles = <Widget>[
      for (final file in c.files) _fileTile(context, file),
      for (final note in c.notes) _noteTile(context, note),
      for (final doc in c.documents) _documentTile(context, doc),
      for (final secret in c.secrets) _secretTile(context, secret),
      for (final link in c.links) _linkTile(context, link),
    ];
    return DropTarget(
      onDragEntered: (_) => setState(() => _dragging = true),
      onDragExited: (_) => setState(() => _dragging = false),
      onDragDone: (detail) => _importDropped(context, detail, _FileSectionKind.all),
      child: Padding(
        padding: const EdgeInsets.all(jidarPagePadding),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _PageHeader(
              title: 'Everything',
              subtitle: 'All items in Default Storage',
              actions: [
                FilledButton.icon(
                  key: const Key('import-button'),
                  onPressed: () => _importFiles(context, _FileSectionKind.all),
                  icon: const Icon(Icons.upload_file, size: 18),
                  label: const Text('Import'),
                ),
              ],
            ),
            Expanded(
              child: tiles.isEmpty
                  ? const _EmptyState(
                      icon: Icons.inventory_2_outlined,
                      title: 'Default Storage is empty',
                      hint: 'Import files or add notes, IDs, secrets and links in the sections on the left.',
                    )
                  : ListView.separated(
                      itemCount: tiles.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, i) => tiles[i],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _fileSectionPage(BuildContext context, _FileSectionKind kind) {
    final theme = Theme.of(context);
    final collection = c.currentCollection;
    if (collection == null) {
      return const _EmptyState(
        icon: Icons.collections_bookmark_outlined,
        title: 'No collection selected',
        hint: '',
      );
    }
    final title = switch (kind) {
      _FileSectionKind.documents => 'Documents',
      _FileSectionKind.photos => 'Photos',
      _FileSectionKind.videos => 'Videos',
      _FileSectionKind.all => 'All files',
    };
    final subtitle = switch (kind) {
      _FileSectionKind.documents => 'Default Storage · PDFs, Office files and text documents',
      _FileSectionKind.photos => 'Default Storage · image files',
      _FileSectionKind.videos => 'Default Storage · video files',
      _FileSectionKind.all => 'Default Storage · every file',
    };
    final importLabel = switch (kind) {
      _FileSectionKind.photos => 'Import photos',
      _FileSectionKind.videos => 'Import videos',
      _FileSectionKind.documents => 'Import documents',
      _FileSectionKind.all => 'Import',
    };
    final showFolders =
        kind == _FileSectionKind.all || kind == _FileSectionKind.documents;
    final activeFolder =
        showFolders && c.folders.any((f) => f.id == _folderFilter) ? _folderFilter : '';
    final files = c.files.where((f) {
      if (activeFolder.isNotEmpty && f.folderId != activeFolder) return false;
      return switch (kind) {
        _FileSectionKind.all => true,
        _FileSectionKind.documents => isDocumentFile(f),
        _FileSectionKind.photos => isPhotoFile(f),
        _FileSectionKind.videos => isVideoFile(f),
      };
    }).toList();

    return DropTarget(
      onDragEntered: (_) => setState(() => _dragging = true),
      onDragExited: (_) => setState(() => _dragging = false),
      onDragDone: (detail) => _importDropped(context, detail, kind),
      child: Padding(
        padding: const EdgeInsets.all(jidarPagePadding),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _PageHeader(
              title: title,
              subtitle: subtitle,
              actions: [
                IconButton(
                  key: const Key('view-toggle'),
                  tooltip: c.viewMode == ItemViewMode.list ? 'Grid view' : 'List view',
                  icon: Icon(c.viewMode == ItemViewMode.list ? Icons.grid_view : Icons.view_list),
                  onPressed: () => c.setViewMode(
                    c.viewMode == ItemViewMode.list ? ItemViewMode.grid : ItemViewMode.list,
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  key: const Key('import-button'),
                  onPressed: () => _importFiles(context, kind),
                  icon: const Icon(Icons.upload_file, size: 18),
                  label: Text(importLabel),
                ),
              ],
            ),
            if (showFolders) ...[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (c.folders.isNotEmpty) ...[
                    ChoiceChip(
                      label: const Text('All'),
                      selected: activeFolder.isEmpty,
                      onSelected: (_) => setState(() => _folderFilter = ''),
                    ),
                    for (final folder in c.folders)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ChoiceChip(
                            label: Text(folder.name),
                            selected: activeFolder == folder.id,
                            onSelected: (_) => setState(() => _folderFilter = folder.id),
                          ),
                          PopupMenuButton<String>(
                            key: Key('folder-menu-${folder.name}'),
                            tooltip: 'Folder actions',
                            icon: Icon(
                              Icons.more_horiz,
                              size: 18,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                            onSelected: (action) => _folderAction(context, folder, action),
                            itemBuilder: (_) => const [
                              PopupMenuItem(value: 'rename', child: Text('Rename')),
                              PopupMenuItem(value: 'delete', child: Text('Delete')),
                            ],
                          ),
                        ],
                      ),
                  ],
                  ActionChip(
                    avatar: const Icon(Icons.create_new_folder_outlined, size: 18),
                    label: const Text('New folder'),
                    onPressed: () => _createFolder(context),
                  ),
                ],
              ),
              const SizedBox(height: jidarSectionGap),
            ],
            Expanded(
              child: files.isEmpty
                  ? _EmptyState(
                      icon: switch (kind) {
                        _FileSectionKind.photos => Icons.photo_library_outlined,
                        _FileSectionKind.videos => Icons.video_library_outlined,
                        _FileSectionKind.documents => Icons.description_outlined,
                        _FileSectionKind.all => Icons.folder_open_outlined,
                      },
                      title: switch (kind) {
                        _FileSectionKind.photos => 'No photos yet.',
                        _FileSectionKind.videos => 'No videos yet.',
                        _FileSectionKind.documents => 'No documents yet.',
                        _FileSectionKind.all => 'No files yet',
                      },
                      hint: switch (kind) {
                        _FileSectionKind.photos =>
                          'Import photos — they stay in Default Storage and appear here by file type.',
                        _FileSectionKind.videos =>
                          'Import videos — they stay in Default Storage and appear here by file type.',
                        _FileSectionKind.documents =>
                          'Import PDFs, Office files or text documents — they stay in Default Storage.',
                        _FileSectionKind.all =>
                          'Import files, or drag and drop them onto this window.',
                      },
                    )
                  : c.viewMode == ItemViewMode.list
                      ? ListView.separated(
                          key: const Key('file-list'),
                          itemCount: files.length,
                          separatorBuilder: (_, _) => const Divider(height: 1),
                          itemBuilder: (context, i) => _fileTile(context, files[i]),
                        )
                      : GridView.builder(
                          key: const Key('file-grid'),
                          padding: const EdgeInsets.only(bottom: 8),
                          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 236,
                            childAspectRatio: 0.84,
                            crossAxisSpacing: 14,
                            mainAxisSpacing: 14,
                          ),
                          itemCount: files.length,
                          itemBuilder: (context, i) => FileGridCard(
                            key: ValueKey('file-card-${files[i].id}'),
                            file: files[i],
                            thumbnails: _thumbnails,
                            onTap: () => _previewFile(context, files[i]),
                            trailing: _fileMenu(context, files[i], compact: true),
                          ),
                        ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _noteTile(BuildContext context, VaultNote note) {
    final theme = Theme.of(context);
    final tagIds = c.tagsForNote(note.id);
    final tagNames = {for (final t in c.tags) t.id: t.name};
    final fav = c.favourites.any((f) => f.itemType == 'note' && f.itemId == note.id);
    final title = note.title.isEmpty ? 'Untitled note' : note.title;
    return ListTile(
      key: Key('note-${note.id}'),
      leading: const _IconBadge(icon: Icons.sticky_note_2_outlined),
      title: Text(title),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _mutedText(theme, note.body, maxLines: 1),
          if (tagIds.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Wrap(
                spacing: 6,
                children: [
                  for (final id in tagIds)
                    if (tagNames.containsKey(id))
                      Chip(
                        label: Text(tagNames[id]!),
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                ],
              ),
            ),
        ],
      ),
      onTap: () => _editNote(context, note),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            key: Key('note-favourite-${note.id}'),
            tooltip: fav ? 'Remove favourite' : 'Add favourite',
            icon: Icon(fav ? Icons.star : Icons.star_outline, size: 20),
            onPressed: () => _guard(context, () => c.toggleFavourite('note', note.id)),
          ),
          PopupMenuButton<String>(
            key: Key('note-menu-$title'),
            tooltip: 'Note actions',
            icon: Icon(Icons.more_horiz, size: 20, color: theme.colorScheme.onSurfaceVariant),
            onSelected: (action) async {
              switch (action) {
                case 'move':
                  await _moveItemToCollection(context, 'note', note.id, title);
                case 'delete':
                  await c.deleteNote(note.id);
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'move', child: Text('Move to collection…')),
              PopupMenuItem(value: 'delete', child: Text('Delete')),
            ],
          ),
        ],
      ),
    );
  }

  Widget _collectionPage(BuildContext context) {
    final theme = Theme.of(context);
    final collection = c.currentCollection;
    if (collection == null) {
      return const _EmptyState(
        icon: Icons.collections_bookmark_outlined,
        title: 'No collection selected',
        hint: '',
      );
    }
    final filter = _collectionTypeFilter;
    final showFolders = filter.isEmpty || filter == 'file';
    final activeFolder =
        showFolders && c.folders.any((f) => f.id == _folderFilter) ? _folderFilter : '';
    final tiles = <Widget>[];
    if (activeFolder.isNotEmpty) {
      for (final file in c.files.where((f) => f.folderId == activeFolder)) {
        tiles.add(_fileTile(context, file));
      }
    } else {
      if (filter.isEmpty || filter == 'file') {
        for (final file in c.files) {
          tiles.add(_fileTile(context, file));
        }
      }
      if (filter.isEmpty || filter == 'note') {
        for (final note in c.notes) {
          tiles.add(_noteTile(context, note));
        }
      }
      if (filter.isEmpty || filter == 'document') {
        for (final doc in c.documents) {
          tiles.add(_documentTile(context, doc));
        }
      }
      if (filter.isEmpty || filter == 'secret') {
        for (final secret in c.secrets) {
          tiles.add(_secretTile(context, secret));
        }
      }
      if (filter.isEmpty || filter == 'link') {
        for (final link in c.links) {
          tiles.add(_linkTile(context, link));
        }
      }
    }
    const typeFilters = [
      ('', 'All'),
      ('file', 'Files'),
      ('note', 'Notes'),
      ('document', 'IDs & Cards'),
      ('secret', 'Secrets'),
      ('link', 'Links'),
    ];
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(
            jidarPagePadding,
            jidarPagePadding,
            jidarPagePadding,
            0,
          ),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _PageHeader(
                  title: collection.name,
                  subtitle: 'Custom collection',
                  actions: [
                    CircleAvatar(
                      radius: 20,
                      backgroundColor: jidarColour(collection.colour),
                      child: Icon(
                        jidarIcon(collection.icon),
                        size: 19,
                        color: onJidarColour(jidarColour(collection.colour)),
                      ),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      key: const Key('import-button'),
                      onPressed: () async {
                        final before = c.files.length;
                        await _importFiles(context, _FileSectionKind.all);
                        if (mounted && c.files.length > before && _collectionTypeFilter.isNotEmpty) {
                          setState(() => _collectionTypeFilter = '');
                        }
                      },
                      icon: const Icon(Icons.upload_file),
                      label: const Text('Import files'),
                    ),
                    OutlinedButton.icon(
                      key: const Key('new-note-button'),
                      onPressed: () async {
                        final before = c.notes.length;
                        final ok = await _guard(context, () => c.createNote());
                        if (ok && mounted && c.notes.length > before && _collectionTypeFilter.isNotEmpty) {
                          setState(() => _collectionTypeFilter = '');
                        }
                      },
                      icon: const Icon(Icons.add),
                      label: const Text('New note'),
                    ),
                    OutlinedButton.icon(
                      key: const Key('new-document-button'),
                      onPressed: () async {
                        final before = c.documents.length;
                        await _editDocument(context, null);
                        if (mounted && c.documents.length > before && _collectionTypeFilter.isNotEmpty) {
                          setState(() => _collectionTypeFilter = '');
                        }
                      },
                      icon: const Icon(Icons.badge_outlined),
                      label: const Text('New ID / card'),
                    ),
                    OutlinedButton.icon(
                      key: const Key('new-secret-button'),
                      onPressed: () async {
                        final before = c.secrets.length;
                        await _editSecret(context, null);
                        if (mounted && c.secrets.length > before && _collectionTypeFilter.isNotEmpty) {
                          setState(() => _collectionTypeFilter = '');
                        }
                      },
                      icon: const Icon(Icons.key_outlined),
                      label: const Text('New secret'),
                    ),
                    OutlinedButton.icon(
                      key: const Key('add-link-button'),
                      onPressed: () async {
                        final before = c.links.length;
                        await _addLink(context);
                        if (mounted && c.links.length > before && _collectionTypeFilter.isNotEmpty) {
                          setState(() => _collectionTypeFilter = '');
                        }
                      },
                      icon: const Icon(Icons.add_link),
                      label: const Text('Add link'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final entry in typeFilters)
                      ChoiceChip(
                        key: Key('collection-filter-${entry.$1.isEmpty ? 'all' : entry.$1}'),
                        label: Text(entry.$2),
                        selected: filter == entry.$1,
                        onSelected: (_) => setState(() => _collectionTypeFilter = entry.$1),
                      ),
                  ],
                ),
                if (showFolders) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (c.folders.isNotEmpty) ...[
                        ChoiceChip(
                          label: const Text('All folders'),
                          selected: activeFolder.isEmpty,
                          onSelected: (_) => setState(() => _folderFilter = ''),
                        ),
                        for (final folder in c.folders)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ChoiceChip(
                                label: Text(folder.name),
                                selected: activeFolder == folder.id,
                                onSelected: (_) => setState(() => _folderFilter = folder.id),
                              ),
                              PopupMenuButton<String>(
                                key: Key('folder-menu-${folder.name}'),
                                tooltip: 'Folder actions',
                                icon: Icon(
                                  Icons.more_horiz,
                                  size: 18,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                                onSelected: (action) => _folderAction(context, folder, action),
                                itemBuilder: (_) => const [
                                  PopupMenuItem(value: 'rename', child: Text('Rename')),
                                  PopupMenuItem(value: 'delete', child: Text('Delete')),
                                ],
                              ),
                            ],
                          ),
                      ],
                      ActionChip(
                        avatar: const Icon(Icons.create_new_folder_outlined, size: 18),
                        label: const Text('New folder'),
                        onPressed: () => _createFolder(context),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: jidarSectionGap),
              ],
            ),
          ),
        ),
        if (tiles.isEmpty)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: _EmptyState(
              icon: Icons.folder_open_outlined,
              title: 'Nothing in this collection yet.',
              hint: 'Import files or add a note, ID, secret or link.',
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              jidarPagePadding,
              0,
              jidarPagePadding,
              jidarPagePadding,
            ),
            sliver: SliverList.separated(
              itemCount: tiles.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, i) => tiles[i],
            ),
          ),
      ],
    );
  }

  String _mimeFor(String name) {
    final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
    switch (ext) {
      case 'png':
        return 'image/png';
      case 'jpg':
      case 'jpeg':
        return 'image/jpeg';
      case 'gif':
        return 'image/gif';
      case 'webp':
        return 'image/webp';
      case 'txt':
      case 'md':
      case 'json':
      case 'csv':
      case 'log':
      case 'yaml':
      case 'yml':
        return 'text/plain';
      case 'pdf':
        return 'application/pdf';
      case 'docx':
        return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
      case 'xlsx':
        return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
      case 'pptx':
        return 'application/vnd.openxmlformats-officedocument.presentationml.presentation';
      case 'heic':
        return 'image/heic';
      case 'heif':
        return 'image/heif';
      case 'bmp':
        return 'image/bmp';
      case 'mp4':
        return 'video/mp4';
      case 'mov':
        return 'video/quicktime';
      case 'mkv':
        return 'video/x-matroska';
      case 'webm':
        return 'video/webm';
      case 'avi':
        return 'video/x-msvideo';
      case 'm4v':
        return 'video/x-m4v';
      case 'doc':
        return 'application/msword';
      case 'xls':
        return 'application/vnd.ms-excel';
      case 'ppt':
        return 'application/vnd.ms-powerpoint';
      case 'odt':
        return 'application/vnd.oasis.opendocument.text';
      case 'ods':
        return 'application/vnd.oasis.opendocument.spreadsheet';
      case 'odp':
        return 'application/vnd.oasis.opendocument.presentation';
      case 'rtf':
        return 'application/rtf';
      default:
        return 'application/octet-stream';
    }
  }

  Future<T?> _withPicker<T>(Future<T?> Function() action) async {
    c.beginNativePicker();
    try {
      return await action();
    } finally {
      c.endNativePicker();
    }
  }

  List<XTypeGroup> _acceptedTypesFor(_FileSectionKind kind) {
    switch (kind) {
      case _FileSectionKind.documents:
        final extensions = documentExtensions.toList()..sort();
        return [XTypeGroup(label: 'Documents', extensions: extensions)];
      case _FileSectionKind.photos:
        final extensions = photoExtensions.toList()..sort();
        return [XTypeGroup(label: 'Photos', extensions: extensions)];
      case _FileSectionKind.videos:
        final extensions = videoExtensions.toList()..sort();
        return [XTypeGroup(label: 'Videos', extensions: extensions)];
      case _FileSectionKind.all:
        return const [XTypeGroup(label: 'All files')];
    }
  }

  Future<void> _importFiles(BuildContext context, _FileSectionKind kind) async {
    List<XFile> picked;
    try {
      picked = await _withPicker(() => openFiles(
            acceptedTypeGroups: _acceptedTypesFor(kind),
          )) ??
          const <XFile>[];
    } catch (e) {
      if (context.mounted) _toast(context, 'Could not open the file picker: ${c.friendlyError(e)}');
      return;
    }
    if (picked.isEmpty) return;
    if (mounted) setState(() => _folderFilter = '');
    if (!context.mounted) return;
    await _importPicked(context, picked, kind);
  }

  Future<void> _importPicked(
    BuildContext context,
    List<XFile> picked,
    _FileSectionKind kind,
  ) async {
    for (final file in picked) {
      try {
        final bytes = await file.readAsBytes();
        final mime = _mimeFor(file.name);
        final imported = await c.importFile(file.name, mime, bytes);
        if (!context.mounted) return;
        if (imported != null && kind != _FileSectionKind.all) {
          final actual = fileKindFor(file.name, mime);
          final expected = switch (kind) {
            _FileSectionKind.documents => VaultFileKind.document,
            _FileSectionKind.photos => VaultFileKind.photo,
            _FileSectionKind.videos => VaultFileKind.video,
            _FileSectionKind.all => VaultFileKind.other,
          };
          if (actual != expected) {
            final destination = switch (actual) {
              VaultFileKind.photo => 'Photos',
              VaultFileKind.video => 'Videos',
              VaultFileKind.document => 'Documents',
              VaultFileKind.other => 'Everything',
            };
            _toast(context, '${file.name} was saved to Default Storage and appears under $destination.');
          }
        }
      } catch (e) {
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not import ${file.name}: ${c.friendlyError(e)}')),
        );
      }
    }
  }

  Future<void> _importDropped(
    BuildContext context,
    DropDoneDetails detail,
    _FileSectionKind kind,
  ) async {
    setState(() {
      _dragging = false;
      if (detail.files.isNotEmpty) _folderFilter = '';
    });
    await _importPicked(context, detail.files, kind);
  }

  Future<void> _moveItemToCollection(
    BuildContext context,
    String itemType,
    String itemId,
    String title,
  ) async {
    final currentId = c.currentCollection?.id;
    final targets = <VaultCollection>[
      if (c.defaultCollection != null && c.defaultCollection!.id != currentId)
        c.defaultCollection!,
      for (final col in c.customCollections)
        if (col.id != currentId) col,
    ];
    if (targets.isEmpty) {
      _toast(context, 'Create a custom collection first to move items between collections.');
      return;
    }
    final targetId = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text('Move "$title" to…'),
        children: [
          for (final col in targets)
            SimpleDialogOption(
              key: Key(col.id == c.defaultCollection?.id
                  ? 'move-to-default'
                  : 'move-to-${col.name}'),
              onPressed: () => Navigator.of(context).pop(col.id),
              child: Text(c.collectionDisplayName(col)),
            ),
        ],
      ),
    );
    if (targetId == null || !context.mounted) return;
    final error = await c.moveItemToCollection(itemType, itemId, targetId);
    if (error != null && context.mounted) {
      _toast(context, error);
    } else if (context.mounted) {
      final target = c.collections.where((col) => col.id == targetId).firstOrNull;
      if (target != null) {
        _toast(context, 'Moved "$title" to ${c.collectionDisplayName(target)}.');
      }
    }
  }

  Future<void> _createFolder(BuildContext context) async {
    final name = await _promptText(context, title: 'New folder', label: 'Folder name');
    if (name == null || name.trim().isEmpty) return;
    if (!context.mounted) return;
    await _guard(context, () => c.createFolder(name.trim()));
  }

  Future<void> _folderAction(BuildContext context, VaultFolder folder, String action) async {
    if (action == 'rename') {
      final name = await _promptText(
        context,
        title: 'Rename folder',
        label: 'Folder name',
        initial: folder.name,
      );
      if (name == null || name.trim().isEmpty) return;
      if (!context.mounted) return;
      await _guard(context, () => c.renameFolder(folder.id, name.trim()));
    } else if (action == 'delete') {
      if (_folderFilter == folder.id) setState(() => _folderFilter = '');
      if (!context.mounted) return;
      await _guard(context, () => c.deleteFolder(folder.id));
    }
  }

  Future<void> _moveFileInto(BuildContext context, VaultFile file) async {
    final folderId = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text('Move "${file.name}" to folder'),
        children: [
          SimpleDialogOption(
            key: const Key('move-to-root'),
            onPressed: () => Navigator.of(context).pop(''),
            child: const Text('Collection root'),
          ),
          for (final folder in c.folders)
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(folder.id),
              child: Text(folder.name),
            ),
        ],
      ),
    );
    if (folderId != null && context.mounted) {
      await _guard(context, () => c.moveFile(file.id, folderId));
    }
  }

  Widget _fileTile(BuildContext context, VaultFile file) {
    final theme = Theme.of(context);
    return ListTile(
      leading: _IconBadge(icon: _iconFor(file)),
      title: Text(file.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: _mutedText(
        theme,
        '${formatBytes(file.sizeBytes)} · ${_dateLabel(file.updatedAt)}',
        maxLines: 1,
      ),
      onTap: () => _previewFile(context, file),
      trailing: _fileMenu(context, file),
    );
  }

  /// Shared file action menu used by both the list row and the grid card so
  /// every file section exposes the same operations.
  Widget _fileMenu(BuildContext context, VaultFile file, {bool compact = false}) {
    final theme = Theme.of(context);
    final menu = PopupMenuButton<String>(
      key: Key('file-menu-${file.name}'),
      tooltip: 'File actions',
      padding: compact ? EdgeInsets.zero : const EdgeInsets.all(8),
      iconSize: compact ? 18 : null,
      icon: Icon(Icons.more_horiz, size: compact ? 18 : 20, color: theme.colorScheme.onSurfaceVariant),
      onSelected: (action) => _fileAction(context, file, action),
      itemBuilder: (_) => const [
        PopupMenuItem(value: 'preview', child: Text('Preview')),
        PopupMenuItem(value: 'rename', child: Text('Rename')),
        PopupMenuItem(value: 'move', child: Text('Move to folder…')),
        PopupMenuItem(value: 'collection', child: Text('Move to collection…')),
        PopupMenuItem(value: 'export', child: Text('Export')),
        PopupMenuItem(value: 'favourite', child: Text('Toggle favourite')),
        PopupMenuItem(value: 'delete', child: Text('Delete')),
      ],
    );
    if (!compact) return menu;
    return Material(
      color: theme.colorScheme.surface.withValues(alpha: 0.88),
      shape: const CircleBorder(),
      elevation: 1,
      clipBehavior: Clip.antiAlias,
      child: SizedBox(width: 32, height: 32, child: menu),
    );
  }

  IconData _iconFor(VaultFile file) {
    if (file.mimeType.startsWith('image/')) return Icons.image_outlined;
    if (file.mimeType == 'application/pdf') return Icons.picture_as_pdf_outlined;
    if (file.mimeType.startsWith('text/')) return Icons.article_outlined;
    return Icons.insert_drive_file_outlined;
  }

  String _dateLabel(int seconds) {
    if (seconds <= 0) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  Future<void> _fileAction(BuildContext context, VaultFile file, String action) async {
    switch (action) {
      case 'preview':
        await _previewFile(context, file);
        break;
      case 'rename':
        final name = await _promptText(context, title: 'Rename file', initial: file.name);
        if (name == null || name.trim().isEmpty) break;
        if (!context.mounted) return;
        await _guard(context, () => c.renameFile(file.id, name.trim()));
        break;
      case 'move':
        await _moveFileInto(context, file);
        break;
      case 'collection':
        await _moveItemToCollection(context, 'file', file.id, file.name);
        break;
      case 'export':
        try {
          final destination = await _withPicker(() => _exportDestination(file.name));
          if (destination != null && context.mounted) {
            final ok = await _guard(context, () => c.exportFile(file.id, destination));
            if (ok && context.mounted) _toast(context, 'Exported "${file.name}".');
          }
        } catch (e) {
          if (context.mounted) _toast(context, 'Could not export: ${c.friendlyError(e)}');
        }
        break;
      case 'favourite':
        await _guard(context, () => c.toggleFavourite('file', file.id));
        break;
      case 'delete':
        await _guard(context, () => c.deleteFile(file.id));
        break;
    }
  }

  Future<String?> _exportDestination(String suggestedName) async {
    final picker = widget.exportLocationPicker;
    if (picker != null) return picker(suggestedName);
    final location = await getSaveLocation(suggestedName: suggestedName);
    return location?.path;
  }

  Future<void> _previewFile(BuildContext context, VaultFile file) async {
    final kind = previewKindFor(file.name, file.mimeType);
    if (kind == PreviewKind.video) {
      await _showPreviewDialog(context, file, (_) => VaultVideoPreview(controller: c, file: file));
      return;
    }
    try {
      final bytes = await c.readFile(file.id);
      if (!context.mounted) return;
      await _showPreviewDialog(context, file, (dialogContext) => _previewBody(dialogContext, file, bytes));
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Preview failed: ${c.friendlyError(e)}')));
      }
    }
  }

  Future<void> _showPreviewDialog(BuildContext context, VaultFile file, WidgetBuilder bodyBuilder) async {
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) {
        final theme = Theme.of(context);
        final tokens = JidarTokens.of(context);
        return Dialog(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760, maxHeight: 660),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
                  child: Row(
                    children: [
                      _IconBadge(icon: _iconFor(file)),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              file.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${formatBytes(file.sizeBytes)} · ${_dateLabel(file.updatedAt)}',
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close preview',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: tokens.cardBorder),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(jidarRadiusMd),
                        border: Border.all(color: theme.colorScheme.outlineVariant),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(jidarRadiusMd),
                        child: Builder(builder: bodyBuilder),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _previewBody(BuildContext context, VaultFile file, Uint8List bytes) {
    final theme = Theme.of(context);
    final tokens = JidarTokens.of(context);
    final kind = previewKindFor(file.name, file.mimeType);
    final mono = TextStyle(fontFamily: 'monospace', fontSize: 12.5, color: theme.colorScheme.onSurface);
    switch (kind) {
      case PreviewKind.image:
        return Padding(
          padding: const EdgeInsets.all(8),
          child: Center(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(jidarRadiusSm),
              child: Image.memory(
                bytes,
                fit: BoxFit.contain,
                errorBuilder: (context, error, stackTrace) => Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'Could not display this image.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Theme.of(context).colorScheme.onSurface),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      case PreviewKind.heic:
        return _heicPreview(bytes);
      case PreviewKind.video:
        return _noPreview(bytes);
      case PreviewKind.pdf:
        return PdfViewer.data(
          bytes,
          sourceName: file.name,
          params: PdfViewerParams(
            backgroundColor: tokens.pdfPageBackground,
            matchTextColor: tokens.pdfMatchText,
            activeMatchTextColor: tokens.pdfActiveMatchText,
            pageDropShadow: BoxShadow(
              color: tokens.pdfPageShadow,
              blurRadius: 8,
              spreadRadius: 1,
              offset: const Offset(0, 2),
            ),
            errorBannerBuilder: (context, error, stackTrace, documentRef) => Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Could not display this PDF: $error',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Theme.of(context).colorScheme.onSurface),
                ),
              ),
            ),
          ),
        );
      case PreviewKind.markdown:
        return SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: buildMarkdown(context, decodeText(bytes)),
        );
      case PreviewKind.json:
        return SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: SelectableText(prettyJson(decodeText(bytes)), style: mono),
        );
      case PreviewKind.text:
        return SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: SelectableText(decodeText(bytes), style: mono),
        );
      case PreviewKind.csv:
        return _csvPreview(context, parseCsv(decodeText(bytes)));
      case PreviewKind.docx:
        final paragraphs = extractDocxParagraphs(bytes);
        if (paragraphs.isEmpty) return _noPreview(bytes);
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            for (final p in paragraphs)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: SelectableText(p),
              ),
          ],
        );
      case PreviewKind.xlsx:
        final rows = extractXlsxRows(bytes);
        if (rows.isEmpty) return _noPreview(bytes);
        return _tablePreview(context, rows);
      case PreviewKind.pptx:
        final slides = extractPptxSlides(bytes);
        if (slides.isEmpty) return _noPreview(bytes);
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            for (var i = 0; i < slides.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Slide ${i + 1}', style: Theme.of(context).textTheme.labelLarge),
                    const SizedBox(height: 4),
                    SelectableText(slides[i].isEmpty ? '(no text)' : slides[i]),
                  ],
                ),
              ),
          ],
        );
      case PreviewKind.none:
        return _noPreview(bytes);
    }
  }

  Widget _heicPreview(Uint8List bytes) {
    if (!Platform.isWindows) {
      return Center(
        child: Text('HEIC preview needs a platform decoder (available on Windows 10/11 with HEIF Image Extensions).'),
      );
    }
    return FutureBuilder<Uint8List?>(
      future: PlatformBridge.decodeImageToPng(bytes),
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final png = snap.data;
        if (png == null || png.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                'This PC cannot decode HEIC/HEIF images. Install the free “HEIF Image Extensions” from the Microsoft Store (with the HEVC codec) to enable previews.',
                textAlign: TextAlign.center,
              ),
            ),
          );
        }
        return Center(
          child: Image.memory(
            png,
            fit: BoxFit.contain,
            errorBuilder: (context, error, stackTrace) => Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                'Could not display this image.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Theme.of(context).colorScheme.onSurface),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _noPreview(Uint8List bytes) {
    return Center(
      child: Text('No preview available (${formatBytes(bytes.length)}).'),
    );
  }

  Widget _csvPreview(BuildContext context, List<List<String>> rows) => _tablePreview(context, rows);

  Widget _tablePreview(BuildContext context, List<List<String>> rows) {
    if (rows.isEmpty) return _noPreview(Uint8List(0));
    final theme = Theme.of(context);
    final width = rows.map((r) => r.length).fold<int>(0, (a, b) => a > b ? a : b);
    final header = rows.first;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(12),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          headingRowHeight: 36,
          dataRowMinHeight: 28,
          dataRowMaxHeight: 40,
          columns: [
            for (var c = 0; c < width; c++)
              DataColumn(label: Text(c < header.length ? header[c] : '', style: TextStyle(fontWeight: FontWeight.bold, color: theme.colorScheme.onSurface))),
          ],
          rows: [
            for (final row in rows.skip(1))
              DataRow(
                cells: [
                  for (var c = 0; c < width; c++)
                    DataCell(SelectableText(c < row.length ? row[c] : '', style: TextStyle(color: theme.colorScheme.onSurface))),
                ],
              ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- notes

  Widget _notesPage(BuildContext context) {
    final activeTag = c.tags.any((t) => t.id == _tagFilter) ? _tagFilter : '';
    final notes = activeTag.isEmpty
        ? c.notes
        : c.notes.where((n) => c.tagsForNote(n.id).contains(activeTag)).toList();
    return Padding(
      padding: const EdgeInsets.all(jidarPagePadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _PageHeader(
            title: 'Notes',
            actions: [
              FilledButton.icon(
                key: const Key('new-note-button'),
                onPressed: () async {
                  final created = await _guard(context, () => c.createNote());
                  if (created && mounted && _tagFilter.isNotEmpty) {
                    setState(() => _tagFilter = '');
                  }
                },
                icon: const Icon(Icons.add, size: 18),
                label: const Text('New note'),
              ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                key: const Key('tag-filter-all'),
                label: const Text('All'),
                selected: activeTag.isEmpty,
                onSelected: (_) => setState(() => _tagFilter = ''),
              ),
              for (final tag in c.tags)
                InputChip(
                  key: Key('tag-filter-${tag.name}'),
                  label: Text(tag.name),
                  selected: activeTag == tag.id,
                  onSelected: (_) => setState(() => _tagFilter = tag.id),
                  onDeleted: () async {
                    if (_tagFilter == tag.id) setState(() => _tagFilter = '');
                    await _guard(context, () => c.deleteTag(tag.id));
                  },
                ),
              ActionChip(
                key: const Key('new-tag-button'),
                avatar: const Icon(Icons.sell_outlined, size: 18),
                label: const Text('New tag'),
                onPressed: () => _createTag(context),
              ),
            ],
          ),
          const SizedBox(height: jidarSectionGap),
          Expanded(
            child: notes.isEmpty
                ? const _EmptyState(
                    icon: Icons.sticky_note_2_outlined,
                    title: 'No notes yet.',
                    hint: 'Create a note to capture anything — Markdown formatting is supported.',
                  )
                : ListView.separated(
                    itemCount: notes.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, i) => _noteTile(context, notes[i]),
                  ),
          ),
        ],
      ),
    );
  }

  Future<void> _createTag(BuildContext context) async {
    final name = await _promptText(context, title: 'New tag', label: 'Tag name');
    if (name == null || name.trim().isEmpty) return;
    if (!context.mounted) return;
    final colour = jidarColours[c.tags.length % jidarColours.length];
    await _guard(context, () => c.createTag(name.trim(), colour));
  }

  Future<void> _editNote(BuildContext context, VaultNote note) async {
    await showDialog<void>(
      context: context,
      builder: (context) => _NoteEditor(controller: c, note: note),
    );
  }

  // ------------------------------------------------------------ documents

  String _documentQuery = '';

  IconData _documentIcon(String category) {
    switch (category) {
      case 'passport':
        return Icons.menu_book_outlined;
      case 'id_card':
        return Icons.badge_outlined;
      case 'driving_licence':
        return Icons.directions_car_outlined;
      case 'certificate':
        return Icons.workspace_premium_outlined;
      case 'payment_card':
        return Icons.credit_card_outlined;
      case 'financial_document':
        return Icons.receipt_long_outlined;
      default:
        return Icons.description_outlined;
    }
  }

  Widget _documentsPage(BuildContext context) {
    final query = _documentQuery.trim().toLowerCase();
    final docs = c.documents.where((d) {
      if (query.isEmpty) return true;
      return d.title.toLowerCase().contains(query) ||
          d.number.toLowerCase().contains(query) ||
          d.notes.toLowerCase().contains(query) ||
          d.customFields.any((f) =>
              f.label.toLowerCase().contains(query) || f.value.toLowerCase().contains(query)) ||
          d.attachments.any((a) => a.name.toLowerCase().contains(query));
    }).toList();
    return DropTarget(
      onDragEntered: (_) => setState(() => _documentDragging = true),
      onDragExited: (_) => setState(() => _documentDragging = false),
      onDragDone: (detail) async {
        setState(() => _documentDragging = false);
        await _importDroppedDocumentImages(context, detail.files, c.documents);
      },
      child: Padding(
        padding: const EdgeInsets.all(jidarPagePadding),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _PageHeader(
              title: 'IDs & Cards',
              subtitle: 'Default Storage · document records and scans',
              actions: [
                FilledButton.icon(
                  key: const Key('new-document-button'),
                  onPressed: () => _editDocument(context, null),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('New ID / card'),
                ),
              ],
            ),
            if (_documentDragging)
              Container(
                key: const Key('document-drop-banner'),
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(jidarRadiusMd),
                ),
                child: const Text('Drop images here to attach them to an ID / card.'),
              ),
            TextField(
              key: const Key('document-search'),
              controller: _documentSearchCtrl,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search, size: 20),
                hintText: 'Search titles, numbers, notes, fields and image names',
              ),
              onChanged: (v) => setState(() => _documentQuery = v),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: docs.isEmpty
                  ? const _EmptyState(
                      icon: Icons.badge_outlined,
                      title: 'No IDs or cards yet.',
                      hint: 'Add a record to track its number, dates and attached images.',
                    )
                  : ListView.separated(
                      itemCount: docs.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, i) => _documentTile(context, docs[i]),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Future<List<XFile>> _pickDocumentImageFiles(BuildContext context) async {
    final injected = widget.documentImagePicker;
    if (injected != null) return injected();
    try {
      final extensions = photoExtensions.toList()..sort();
      return await _withPicker(
            () => openFiles(
              acceptedTypeGroups: [
                XTypeGroup(label: 'Images', extensions: extensions),
              ],
            ),
          ) ??
          const <XFile>[];
    } catch (e) {
      if (context.mounted) {
        _toast(context, 'Could not open the image picker: ${c.friendlyError(e)}');
      }
      return const <XFile>[];
    }
  }

  Future<void> _importPickedDocumentImages(
    BuildContext context,
    VaultDocument doc,
    List<XFile> files,
  ) async {
    var imported = 0;
    var skipped = 0;
    for (final file in files) {
      try {
        final mime = _mimeFor(file.name);
        if (fileKindFor(file.name, mime) != VaultFileKind.photo) {
          skipped++;
          continue;
        }
        final bytes = await file.readAsBytes();
        if (!mounted) return;
        final result = await c.importDocumentImage(doc.id, file.name, mime, bytes);
        if (result != null) imported++;
      } catch (e) {
        if (context.mounted) {
          _toast(context, 'Could not add ${file.name}: ${c.friendlyError(e)}');
        }
      }
    }
    if (context.mounted) {
      if (imported > 0) {
        _toast(
          context,
          'Added $imported image${imported == 1 ? '' : 's'} to "${doc.title.isEmpty ? 'Untitled document' : doc.title}".',
        );
      }
      if (skipped > 0) {
        _toast(context, 'Only images can be attached to an ID or card.');
      }
    }
  }

  Future<void> _pickAndImportDocumentImages(
    BuildContext context,
    VaultDocument doc,
  ) async {
    final picked = await _pickDocumentImageFiles(context);
    if (picked.isEmpty || !context.mounted) return;
    await _importPickedDocumentImages(context, doc, picked);
  }

  Future<void> _importDroppedDocumentImages(
    BuildContext context,
    List<XFile> files,
    List<VaultDocument> docs,
  ) async {
    final images = files
        .where((f) => fileKindFor(f.name, _mimeFor(f.name)) == VaultFileKind.photo)
        .toList();
    if (!context.mounted) return;
    if (images.isEmpty) {
      _toast(context, 'Drop image files to attach them to an ID or card.');
      return;
    }
    if (docs.isEmpty) {
      _toast(context, 'Create an ID or card first, then drop images onto it.');
      return;
    }
    VaultDocument? target;
    if (docs.length == 1) {
      target = docs.first;
    } else {
      target = await showDialog<VaultDocument>(
        context: context,
        builder: (context) => SimpleDialog(
          title: const Text('Attach images to…'),
          children: [
            for (final doc in docs)
              SimpleDialogOption(
                key: Key('drop-to-${doc.id}'),
                onPressed: () => Navigator.of(context).pop(doc),
                child: Text(doc.title.isEmpty ? 'Untitled document' : doc.title),
              ),
          ],
        ),
      );
    }
    if (target == null || !context.mounted) return;
    await _importPickedDocumentImages(context, target, images);
  }

  Widget _documentTile(BuildContext context, VaultDocument doc) {
    final theme = Theme.of(context);
    final tagIds = c.tagsForItem('document', doc.id);
    final tagNames = {for (final t in c.tags) t.id: t.name};
    final parts = <String>[
      documentCategoryLabel(doc.category),
      if (doc.number.isNotEmpty) 'No. ${doc.number}',
      if (doc.expiry > 0) 'expires ${_dateLabel(doc.expiry)}',
      if (doc.attachments.isNotEmpty)
        '${doc.attachments.length} image${doc.attachments.length == 1 ? '' : 's'}',
    ];
    return ListTile(
      key: Key('document-${doc.title}'),
      leading: _IconBadge(icon: _documentIcon(doc.category)),
      title: Text(doc.title.isEmpty ? 'Untitled document' : doc.title),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _mutedText(theme, parts.join(' · '), maxLines: 1),
          if (tagIds.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Wrap(
                spacing: 6,
                children: [
                  for (final id in tagIds)
                    if (tagNames.containsKey(id))
                      Chip(
                        label: Text(tagNames[id]!),
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                ],
              ),
            ),
          if (doc.attachments.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: SizedBox(
                height: 54,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: doc.attachments.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 6),
                  itemBuilder: (context, i) {
                    final image = doc.attachments[i];
                    return DocumentImageThumb(
                      key: Key('document-thumb-${doc.id}-${image.id}'),
                      file: image,
                      thumbnails: _thumbnails,
                      size: 52,
                      onTap: () => _previewFile(context, image),
                    );
                  },
                ),
              ),
            ),
        ],
      ),
      onTap: () => _editDocument(context, doc),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            key: Key('document-add-image-${doc.title}'),
            tooltip: 'Add images',
            icon: Icon(Icons.add_photo_alternate_outlined,
                size: 20, color: theme.colorScheme.onSurfaceVariant),
            onPressed: () => _pickAndImportDocumentImages(context, doc),
          ),
          PopupMenuButton<String>(
            key: Key('document-menu-${doc.title}'),
            tooltip: 'Document actions',
            icon: Icon(Icons.more_horiz, size: 20, color: theme.colorScheme.onSurfaceVariant),
            onSelected: (action) => _documentAction(context, doc, action),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'edit', child: Text('Edit')),
              PopupMenuItem(value: 'images', child: Text('Manage images…')),
              PopupMenuItem(value: 'move', child: Text('Move to collection…')),
              PopupMenuItem(value: 'favourite', child: Text('Toggle favourite')),
              PopupMenuItem(value: 'delete', child: Text('Delete')),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _documentAction(BuildContext context, VaultDocument doc, String action) async {
    switch (action) {
      case 'edit':
        await _editDocument(context, doc);
        break;
      case 'images':
        await _manageDocumentImages(context, doc);
        break;
      case 'move':
        await _moveItemToCollection(
          context,
          'document',
          doc.id,
          doc.title.isEmpty ? 'Untitled document' : doc.title,
        );
        break;
      case 'favourite':
        await _guard(context, () => c.toggleFavourite('document', doc.id));
        break;
      case 'delete':
        await _guard(context, () => c.deleteDocument(doc.id));
        break;
    }
  }

  void _clearDocumentSearch() {
    _documentSearchCtrl.clear();
    if (mounted) setState(() => _documentQuery = '');
  }

  Future<void> _editDocument(BuildContext context, VaultDocument? existing) async {
    final titleCtrl = TextEditingController(text: existing?.title ?? '');
    final numberCtrl = TextEditingController(text: existing?.number ?? '');
    final notesCtrl = TextEditingController(text: existing?.notes ?? '');
    String category = existing?.category ?? 'other';
    String folderId = existing?.folderId ?? '';
    int issueDate = existing?.issueDate ?? 0;
    int expiry = existing?.expiry ?? 0;
    final fields = List<DocumentField>.from(existing?.customFields ?? const []);
    final selectedTags = existing == null ? <String>{} : c.tagsForItem('document', existing.id);
    String? validationError;
    var fieldsVersion = 0;

    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text(existing == null ? 'New document' : 'Edit document'),
          content: SizedBox(
            width: 500,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DropdownButtonFormField<String>(
                    key: const Key('document-category'),
                    initialValue: category,
                    decoration: const InputDecoration(labelText: 'Category'),
                    items: [
                      for (final cat in documentCategories)
                        DropdownMenuItem(value: cat, child: Text(documentCategoryLabel(cat))),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => category = v);
                    },
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('document-title'),
                    controller: titleCtrl,
                    onChanged: (_) {
                      if (validationError != null) setState(() => validationError = null);
                    },
                    decoration: const InputDecoration(labelText: 'Title'),
                  ),
                  if (validationError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        validationError!,
                        key: const Key('document-error'),
                        style: TextStyle(color: Theme.of(context).colorScheme.error),
                      ),
                    ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('document-number'),
                    controller: numberCtrl,
                    decoration: const InputDecoration(labelText: 'Document number'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('document-notes'),
                    controller: notesCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(labelText: 'Notes'),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: Text(issueDate > 0 ? 'Issued ${_dateLabel(issueDate)}' : 'No issue date'),
                      ),
                      TextButton(
                        key: const Key('document-issue-pick'),
                        onPressed: () async {
                          final picked = await showDatePicker(
                            context: context,
                            firstDate: DateTime(1950),
                            lastDate: DateTime(2100),
                            initialDate: issueDate > 0
                                ? DateTime.fromMillisecondsSinceEpoch(issueDate * 1000)
                                : DateTime.now(),
                          );
                          if (picked != null) {
                            setState(() => issueDate = picked.millisecondsSinceEpoch ~/ 1000);
                          }
                        },
                        child: const Text('Issue date'),
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: Text(expiry > 0 ? 'Expires ${_dateLabel(expiry)}' : 'No expiry date'),
                      ),
                      TextButton(
                        key: const Key('document-expiry-pick'),
                        onPressed: () async {
                          final picked = await showDatePicker(
                            context: context,
                            firstDate: DateTime(1950),
                            lastDate: DateTime(2100),
                            initialDate: expiry > 0
                                ? DateTime.fromMillisecondsSinceEpoch(expiry * 1000)
                                : DateTime.now(),
                          );
                          if (picked != null) {
                            setState(() => expiry = picked.millisecondsSinceEpoch ~/ 1000);
                          }
                        },
                        child: const Text('Expiry date'),
                      ),
                      if (expiry > 0)
                        TextButton(
                          onPressed: () => setState(() => expiry = 0),
                          child: const Text('Clear'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text('Custom fields', style: Theme.of(context).textTheme.labelLarge),
                  KeyedSubtree(
                    key: ValueKey(fieldsVersion),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (var i = 0; i < fields.length; i++) ...[
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              Expanded(
                                child: TextFormField(
                                  key: Key('doc-field-label-$i'),
                                  initialValue: fields[i].label,
                                  decoration: const InputDecoration(labelText: 'Label'),
                                  onChanged: (v) =>
                                      fields[i] = DocumentField(label: v, value: fields[i].value),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: TextFormField(
                                  key: Key('doc-field-value-$i'),
                                  initialValue: fields[i].value,
                                  decoration: const InputDecoration(labelText: 'Value'),
                                  onChanged: (v) =>
                                      fields[i] = DocumentField(label: fields[i].label, value: v),
                                ),
                              ),
                              IconButton(
                                onPressed: () => setState(() {
                                  fields.removeAt(i);
                                  fieldsVersion++;
                                }),
                                icon: const Icon(Icons.remove_circle_outline),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      key: const Key('add-doc-field'),
                      onPressed: () => setState(() {
                        fields.add(const DocumentField(label: '', value: ''));
                        fieldsVersion++;
                      }),
                      icon: const Icon(Icons.add),
                      label: const Text('Add custom field'),
                    ),
                  ),
                  if (c.folders.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    DropdownButtonFormField<String>(
                      initialValue: folderId,
                      decoration: const InputDecoration(labelText: 'Folder'),
                      items: [
                        const DropdownMenuItem(value: '', child: Text('No folder')),
                        for (final f in c.folders) DropdownMenuItem(value: f.id, child: Text(f.name)),
                      ],
                      onChanged: (v) => setState(() => folderId = v ?? ''),
                    ),
                  ],
                  if (c.tags.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final tag in c.tags)
                          FilterChip(
                            key: Key('document-tag-${tag.name}'),
                            label: Text(tag.name),
                            selected: selectedTags.contains(tag.id),
                            onSelected: (_) => setState(() {
                              if (selectedTags.contains(tag.id)) {
                                selectedTags.remove(tag.id);
                              } else {
                                selectedTags.add(tag.id);
                              }
                            }),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
            FilledButton(
              key: const Key('document-save'),
              onPressed: () {
                if (titleCtrl.text.trim().isEmpty) {
                  setState(() => validationError = 'A title is required.');
                  return;
                }
                Navigator.of(context).pop(true);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (saved != true) return;
    final cleanedFields = fields
        .where((f) => f.label.trim().isNotEmpty || f.value.trim().isNotEmpty)
        .map((f) => DocumentField(label: f.label.trim(), value: f.value.trim()))
        .toList();
    try {
      VaultDocument? target;
      if (existing == null) {
        target = await c.createDocument(
          category: category,
          title: titleCtrl.text.trim(),
          number: numberCtrl.text.trim(),
          issueDate: issueDate,
          expiry: expiry,
          notes: notesCtrl.text,
          customFields: cleanedFields,
          folderId: folderId,
        );
        _clearDocumentSearch();
      } else {
        await c.updateDocument(
          existing.id,
          folderId: folderId,
          category: category,
          title: titleCtrl.text.trim(),
          number: numberCtrl.text.trim(),
          issueDate: issueDate,
          expiry: expiry,
          notes: notesCtrl.text,
          customFields: cleanedFields,
        );
        target = existing;
      }
      if (target != null && c.tags.isNotEmpty) {
        final current = c.tagsForItem('document', target.id);
        for (final tag in c.tags) {
          final want = selectedTags.contains(tag.id);
          final has = current.contains(tag.id);
          if (want != has) {
            await c.toggleItemTag('document', target.id, tag.id);
          }
        }
      }
      if (target != null && context.mounted) await _manageDocumentImages(context, target);
    } catch (e) {
      if (context.mounted) _toast(context, c.friendlyError(e));
    }
  }

  Future<void> _manageDocumentImages(BuildContext context, VaultDocument doc) async {
    if (!context.mounted) return;
    var dragging = false;
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) {
          final current = c.documents.where((d) => d.id == doc.id).firstOrNull;
          final title = (current ?? doc).title;
          final displayTitle = title.isEmpty ? 'Untitled document' : title;
          final images = current?.attachments ?? const <VaultFile>[];
          final theme = Theme.of(context);
          return DropTarget(
            onDragEntered: (_) => setState(() => dragging = true),
            onDragExited: (_) => setState(() => dragging = false),
            onDragDone: (detail) async {
              setState(() => dragging = false);
              await _importPickedDocumentImages(context, current ?? doc, detail.files);
              if (context.mounted) setState(() {});
            },
            child: AlertDialog(
              key: const Key('document-scans-dialog'),
              title: Text('Images for "$displayTitle"'),
              content: SizedBox(
                width: 520,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (dragging)
                        Container(
                          key: const Key('document-images-drop-banner'),
                          width: double.infinity,
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.primaryContainer,
                            borderRadius: BorderRadius.circular(jidarRadiusMd),
                          ),
                          child: const Text('Drop images to attach them to this ID / card.'),
                        ),
                      if (images.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 8),
                          child: Text('No images attached yet.'),
                        )
                      else
                        Wrap(
                          spacing: 12,
                          runSpacing: 12,
                          children: [
                            for (final image in images)
                              _documentImageCard(
                                context,
                                current ?? doc,
                                image,
                                setState,
                              ),
                          ],
                        ),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        key: const Key('attach-scan'),
                        onPressed: () async {
                          final picked = await _pickDocumentImageFiles(context);
                          if (picked.isEmpty || !context.mounted) return;
                          await _importPickedDocumentImages(context, current ?? doc, picked);
                          if (context.mounted) setState(() {});
                        },
                        icon: const Icon(Icons.add_photo_alternate_outlined),
                        label: const Text('Add images'),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Done'),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _documentImageCard(
    BuildContext context,
    VaultDocument doc,
    VaultFile image,
    StateSetter setDialogState,
  ) {
    final theme = Theme.of(context);
    return SizedBox(
      width: 148,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DocumentImageThumb(
            key: Key('document-manage-thumb-${image.id}'),
            file: image,
            thumbnails: _thumbnails,
            size: 120,
            onTap: () => _previewFile(context, image),
          ),
          const SizedBox(height: 6),
          Text(
            image.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall,
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                key: Key('document-image-preview-${image.id}'),
                tooltip: 'Preview',
                icon: const Icon(Icons.zoom_in_outlined, size: 18),
                onPressed: () => _previewFile(context, image),
              ),
              IconButton(
                key: Key('document-image-detach-${image.id}'),
                tooltip: 'Detach (keep as file)',
                icon: const Icon(Icons.link_off, size: 18),
                onPressed: () async {
                  try {
                    await c.detachDocumentFile(doc.id, image.id);
                    if (context.mounted) {
                      setDialogState(() {});
                      _toast(context, 'Detached ${image.name}. It stays under Files.');
                    }
                  } catch (e) {
                    if (context.mounted) _toast(context, c.friendlyError(e));
                  }
                },
              ),
              IconButton(
                key: Key('document-image-delete-${image.id}'),
                tooltip: 'Delete image',
                icon: Icon(Icons.delete_outline, size: 18, color: theme.colorScheme.error),
                onPressed: () async {
                  try {
                    await c.deleteFile(image.id);
                    if (context.mounted) {
                      setDialogState(() {});
                      _toast(context, 'Moved ${image.name} to Trash.');
                    }
                  } catch (e) {
                    if (context.mounted) _toast(context, c.friendlyError(e));
                  }
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------- links

  IconData _linkIcon(String kind) {
    switch (kind) {
      case 'youtube_video':
        return Icons.play_circle_outline;
      case 'youtube_playlist':
        return Icons.playlist_play;
      case 'youtube_channel':
        return Icons.smart_display_outlined;
      default:
        return Icons.language_outlined;
    }
  }

  void _toast(BuildContext context, String message) {
    final messenger = ScaffoldMessenger.of(context);
    messenger.clearSnackBars();
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  String _linkKindPlural(String kind) {
    switch (kind) {
      case 'youtube_video':
        return 'videos';
      case 'youtube_playlist':
        return 'playlists';
      case 'youtube_channel':
        return 'channels';
      default:
        return 'web pages';
    }
  }

  Widget _linkThumb(VaultLink link, {double size = 48, bool expand = false}) {
    final theme = Theme.of(context);
    final placeholder = Container(
      width: expand ? double.infinity : size,
      height: expand ? double.infinity : size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(jidarRadiusMd),
        color: theme.colorScheme.surfaceContainerHigh,
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      alignment: Alignment.center,
      child: Icon(
        _linkIcon(link.kind),
        size: expand ? 40 : 22,
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
    if (!link.hasThumbnail) return placeholder;
    return FutureBuilder<Uint8List?>(
      future: c.linkThumbnail(link.id),
      builder: (context, snap) {
        final bytes = snap.data;
        if (bytes == null || bytes.isEmpty) return placeholder;
        return ClipRRect(
          borderRadius: BorderRadius.circular(jidarRadiusMd),
          child: Image.memory(
            bytes,
            width: expand ? double.infinity : size,
            height: expand ? double.infinity : size,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => placeholder,
          ),
        );
      },
    );
  }

  String _linkSubtitle(VaultLink link) {
    final tagNames = {for (final t in c.tags) t.id: t.name};
    final names = c.tagsForItem('link', link.id).map((id) => tagNames[id] ?? '').where((n) => n.isNotEmpty);
    final parts = <String>[
      linkKindLabel(link.kind),
      if (link.site.isNotEmpty) link.site,
      if (link.status != 'enriched') linkStatusLabel(link.status),
      ...names,
    ];
    return parts.join(' · ');
  }

  Future<void> _openLink(BuildContext context, VaultLink link) async {
    final uri = Uri.tryParse(link.url.trim());
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https') || uri.host.isEmpty) {
      if (context.mounted) _toast(context, 'This link is not an http or https web address.');
      return;
    }
    var opened = false;
    try {
      opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      opened = false;
    }
    if (!opened && Platform.isWindows) {
      opened = await PlatformBridge.openExternalUrl(uri.toString());
    }
    if (!opened && Platform.isAndroid) {
      opened = await AndroidBridge.openExternalUrl(uri.toString());
    }
    if (opened) return;
    try {
      await c.copyToClipboard(link.url);
      if (context.mounted) _toast(context, 'Could not open the browser — link copied instead.');
    } catch (_) {
      if (context.mounted) _toast(context, 'Could not open the link.');
    }
  }

  Widget _linkMenu(BuildContext context, VaultLink link) {
    final fav = c.favourites.any((f) => f.itemType == 'link' && f.itemId == link.id);
    return PopupMenuButton<String>(
      key: Key('link-menu-${link.id}'),
      tooltip: 'Link actions',
      onSelected: (action) async {
        try {
          switch (action) {
            case 'open':
              await _openLink(context, link);
            case 'copy':
              await c.copyToClipboard(link.url);
              if (context.mounted) _toast(context, 'Link copied.');
            case 'refresh':
              final error = await c.refreshLink(link.id);
              if (context.mounted) {
                _toast(context, error ?? 'Link details refreshed.');
              }
            case 'edit':
              await _editLink(context, link);
            case 'move':
              await _moveItemToCollection(context, 'link', link.id, link.displayTitle);
            case 'favourite':
              await c.toggleFavourite('link', link.id);
            case 'delete':
              await c.deleteLink(link.id);
          }
        } catch (e) {
          if (context.mounted) _toast(context, c.friendlyError(e));
        }
      },
      itemBuilder: (_) => [
        const PopupMenuItem(value: 'open', child: Text('Open in browser')),
        const PopupMenuItem(value: 'copy', child: Text('Copy link')),
        const PopupMenuItem(value: 'refresh', child: Text('Refresh details')),
        const PopupMenuItem(value: 'edit', child: Text('Edit note and tags')),
        const PopupMenuItem(value: 'move', child: Text('Move to collection…')),
        PopupMenuItem(value: 'favourite', child: Text(fav ? 'Remove favourite' : 'Favourite')),
        const PopupMenuItem(value: 'delete', child: Text('Delete')),
      ],
    );
  }

  Widget _linkTile(BuildContext context, VaultLink link) {
    final theme = Theme.of(context);
    final fav = c.favourites.any((f) => f.itemType == 'link' && f.itemId == link.id);
    return ListTile(
      key: Key('link-tile-${link.id}'),
      leading: _linkThumb(link),
      title: Text(link.displayTitle, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: _mutedText(theme, _linkSubtitle(link), maxLines: 1),
      onTap: () => _openLink(context, link),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (fav) Icon(Icons.star, size: 18, color: theme.colorScheme.primary),
          _linkMenu(context, link),
        ],
      ),
    );
  }

  Widget _linkCard(BuildContext context, VaultLink link) {
    final theme = Theme.of(context);
    return _HoverCard(
      key: Key('link-card-${link.id}'),
      onTap: () => _openLink(context, link),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: SizedBox(width: double.infinity, child: _linkThumb(link, expand: true)),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 2, 4, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  link.displayTitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _linkSubtitle(link),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                    _linkMenu(context, link),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _linksPage(BuildContext context) {
    final theme = Theme.of(context);
    final collection = c.currentCollection;
    if (collection == null) {
      return const _EmptyState(
        icon: Icons.collections_bookmark_outlined,
        title: 'No collection selected',
        hint: '',
      );
    }
    final activeKind = linkKinds.contains(_linkKindFilter) ? _linkKindFilter : '';
    final links = activeKind.isEmpty
        ? c.links
        : c.links.where((l) => l.kind == activeKind).toList();
    final pendingCount = c.links.where((l) => l.status == 'pending').length;
    return Padding(
      padding: const EdgeInsets.all(jidarPagePadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _PageHeader(
            title: 'Links',
            actions: [
              IconButton(
                key: const Key('links-view-toggle'),
                tooltip: c.viewMode == ItemViewMode.list ? 'Grid view' : 'List view',
                icon: Icon(c.viewMode == ItemViewMode.list ? Icons.grid_view : Icons.view_list),
                onPressed: () => c.setViewMode(
                  c.viewMode == ItemViewMode.list ? ItemViewMode.grid : ItemViewMode.list,
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                key: const Key('add-link-button'),
                onPressed: () => _addLink(context),
                icon: const Icon(Icons.add_link, size: 18),
                label: const Text('Add link'),
              ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                key: const Key('link-filter-all'),
                label: const Text('All'),
                selected: activeKind.isEmpty,
                onSelected: (_) => setState(() => _linkKindFilter = ''),
              ),
              for (final kind in linkKinds)
                ChoiceChip(
                  key: Key('link-filter-$kind'),
                  label: Text(linkKindLabel(kind)),
                  selected: activeKind == kind,
                  onSelected: (_) => setState(() => _linkKindFilter = kind),
                ),
            ],
          ),
          if (!c.fetchLinkMetadata || pendingCount > 0) ...[
            const SizedBox(height: 10),
            Text(
              !c.fetchLinkMetadata
                  ? 'Online metadata fetching is off in Settings. Links save locally as pending; '
                      'turn it on to refresh details.'
                  : '$pendingCount link${pendingCount == 1 ? '' : 's'} waiting for details. '
                      'Refresh from the link menu when you are online.',
              key: const Key('link-fetch-hint'),
              style: theme.textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: jidarSectionGap),
          Expanded(
            child: links.isEmpty
                ? _EmptyState(
                    icon: Icons.link_outlined,
                    title: activeKind.isEmpty
                        ? 'No links saved yet.'
                        : 'No ${_linkKindPlural(activeKind)} saved yet.',
                    hint: activeKind.isEmpty
                        ? 'Save a link with the button above. Jidar can fetch titles when online fetching is on.'
                        : 'Try another category or add a link with the button above.',
                  )
                : c.viewMode == ItemViewMode.grid
                    ? GridView.builder(
                        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 264,
                          mainAxisExtent: 232,
                          crossAxisSpacing: 14,
                          mainAxisSpacing: 14,
                        ),
                        itemCount: links.length,
                        itemBuilder: (context, i) => _linkCard(context, links[i]),
                      )
                    : ListView.separated(
                        itemCount: links.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (context, i) => _linkTile(context, links[i]),
                      ),
          ),
        ],
      ),
    );
  }

  Future<void> _addLink(BuildContext context) async {
    final urlCtrl = TextEditingController();
    final notesCtrl = TextEditingController();
    String? validationError;
    final submitted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) {
          void submit() {
            if (urlCtrl.text.trim().isEmpty) {
              setState(() => validationError = 'Enter a link to save.');
              return;
            }
            Navigator.pop(dialogContext, true);
          }

          return AlertDialog(
            title: const Text('Add link'),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    key: const Key('link-url'),
                    controller: urlCtrl,
                    autofocus: true,
                    onChanged: (_) {
                      if (validationError != null) setState(() => validationError = null);
                    },
                    onSubmitted: (_) => submit(),
                    decoration: const InputDecoration(
                      labelText: 'URL',
                      hintText: 'https://…',
                    ),
                  ),
                  if (validationError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        validationError!,
                        key: const Key('link-error'),
                        style: TextStyle(color: Theme.of(context).colorScheme.error),
                      ),
                    ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('link-notes-field'),
                    controller: notesCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(labelText: 'Note (optional)'),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
              FilledButton(
                key: const Key('link-save'),
                onPressed: submit,
                child: const Text('Save'),
              ),
            ],
          );
        },
      ),
    );
    final url = urlCtrl.text.trim();
    final notes = notesCtrl.text.trim();
    if (submitted != true) return;
    if (url.isEmpty) {
      if (context.mounted) _toast(context, 'Enter a link to save.');
      return;
    }
    if (mounted) setState(() => _linkKindFilter = '');
    final error = await c.addLink(url, notes: notes);
    if (error != null && context.mounted) _toast(context, error);
  }

  Future<void> _editLink(BuildContext context, VaultLink link) async {
    final titleCtrl = TextEditingController(text: link.title);
    final notesCtrl = TextEditingController(text: link.notes);
    var saving = false;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('Edit link'),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(link.url, style: Theme.of(context).textTheme.bodySmall),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('link-title-field'),
                    controller: titleCtrl,
                    decoration: const InputDecoration(labelText: 'Title'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('link-note-field'),
                    controller: notesCtrl,
                    maxLines: 3,
                    decoration: const InputDecoration(labelText: 'Note'),
                  ),
                  if (link.playlist.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text('Playlist (${link.playlist.length} items in snapshot)',
                        style: Theme.of(context).textTheme.titleSmall),
                    const SizedBox(height: 4),
                    for (final entry in link.playlist.take(8))
                      Text(entry.title.isEmpty ? entry.url : entry.title,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                  ],
                  const SizedBox(height: 12),
                  Text('Tags', style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 4),
                  if (c.tags.isEmpty)
                    const Text('No tags in this collection yet.')
                  else
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final tag in c.tags)
                          FilterChip(
                            key: Key('link-tag-${tag.name}'),
                            label: Text(tag.name),
                            selected: c.tagsForItem('link', link.id).contains(tag.id),
                            onSelected: (_) async {
                              try {
                                await c.toggleItemTag('link', link.id, tag.id);
                                if (context.mounted) setState(() {});
                              } catch (e) {
                                if (context.mounted) _toast(context, c.friendlyError(e));
                              }
                            },
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('link-update'),
              onPressed: saving
                  ? null
                  : () async {
                      if (saving) return;
                      saving = true;
                      setState(() {});
                      try {
                        await c.updateLink(
                          link.id,
                          folderId: link.folderId,
                          title: titleCtrl.text.trim(),
                          notes: notesCtrl.text.trim(),
                        );
                        if (dialogContext.mounted) Navigator.pop(dialogContext);
                      } catch (e) {
                        if (dialogContext.mounted) {
                          saving = false;
                          setState(() {});
                          _toast(dialogContext, c.friendlyError(e));
                        }
                      }
                    },
              child: Text(saving ? 'Saving…' : 'Save'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _remindersPage(BuildContext context) {
    final theme = Theme.of(context);
    final now = DateTime.now();
    final reminders = c.reminders;
    final overdue = reminders.where((r) => !r.done && r.remindAtDate.isBefore(now)).toList()
      ..sort((a, b) => b.remindAt.compareTo(a.remindAt));
    final upcoming = reminders.where((r) => !r.done && !r.remindAtDate.isBefore(now)).toList()
      ..sort((a, b) => a.remindAt.compareTo(b.remindAt));
    final done = reminders.where((r) => r.done).toList()
      ..sort((a, b) => b.remindAt.compareTo(a.remindAt));
    final items = c.expiringItems;

    Widget groupHeading(String label, int count) => Padding(
          padding: const EdgeInsets.only(top: 14, bottom: 2),
          child: Row(
            children: [
              Text(
                label,
                style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(width: 8),
              Text('$count', style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            ],
          ),
        );

    Widget group(List<VaultReminder> list) => Column(
          children: [
            for (var i = 0; i < list.length; i++) ...[
              if (i > 0) const Divider(height: 1),
              _reminderTile(context, list[i]),
            ],
          ],
        );

    return Padding(
      padding: const EdgeInsets.all(jidarPagePadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _PageHeader(
            title: 'Reminders',
            subtitle: 'A simple personal notebook for things to remember — saved securely in Default Storage.',
            actions: [
              FilledButton.icon(
                key: const Key('new-reminder-button'),
                onPressed: () => _editReminder(context, null),
                icon: const Icon(Icons.add_alarm, size: 18),
                label: const Text('New reminder'),
              ),
            ],
          ),
          Expanded(
            child: ListView(
              key: const Key('reminders-list'),
              padding: const EdgeInsets.only(bottom: 12),
              children: [
                if (reminders.isEmpty)
                  Container(
                    key: const Key('reminders-empty'),
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(jidarRadiusMd),
                      border: Border.all(color: theme.colorScheme.outlineVariant),
                    ),
                    child: Row(
                      children: [
                        const _IconBadge(icon: Icons.event_note_outlined),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('No reminders yet.', style: theme.textTheme.titleMedium),
                              const SizedBox(height: 2),
                              _mutedText(
                                theme,
                                'Tap New reminder to write down what you want to remember and when.',
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                if (overdue.isNotEmpty) ...[
                  groupHeading('Overdue', overdue.length),
                  group(overdue),
                ],
                if (upcoming.isNotEmpty) ...[
                  groupHeading('Upcoming', upcoming.length),
                  group(upcoming),
                ],
                if (done.isNotEmpty) ...[
                  groupHeading('Done', done.length),
                  group(done),
                ],
                const SizedBox(height: 24),
                const Divider(height: 1),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Icon(Icons.event_available_outlined, size: 18, color: theme.colorScheme.primary),
                    const SizedBox(width: 8),
                    Text(
                      'Expiring soon',
                      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                _mutedText(
                  theme,
                  'IDs, cards and secrets expiring or overdue within 30 days in Default Storage.',
                ),
                const SizedBox(height: 8),
                if (items.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: _mutedText(
                      theme,
                      'Nothing expiring in the next 30 days. Documents and secrets with an expiry date show up here.',
                    ),
                  )
                else
                  Column(
                    children: [
                      for (var i = 0; i < items.length; i++) ...[
                        if (i > 0) const Divider(height: 1),
                        _expiringItemTile(context, items[i]),
                      ],
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _expiringItemTile(BuildContext context, ExpiringItem item) {
    final theme = Theme.of(context);
    final overdue = item.daysLeft < 0;
    final label = overdue
        ? 'Overdue by ${-item.daysLeft} day${item.daysLeft == -1 ? '' : 's'}'
        : item.daysLeft == 0
            ? 'Expires today'
            : 'In ${item.daysLeft} day${item.daysLeft == 1 ? '' : 's'}';
    return ListTile(
      key: Key('expiring-${item.itemType}-${item.title}'),
      leading: _IconBadge(
        icon: item.itemType == 'document' ? Icons.badge_outlined : Icons.key_outlined,
      ),
      onTap: () => _openStoredItem(context, item.itemType, item.itemId),
      title: Text(item.title),
      subtitle: _mutedText(
        theme,
        '${item.itemType == 'document' ? 'Document' : 'Secret'} · expires ${_dateLabel(item.expiry)}',
        maxLines: 1,
      ),
      trailing: Chip(
        label: Text(label),
        backgroundColor: overdue
            ? theme.colorScheme.errorContainer
            : (item.daysLeft <= 7 ? theme.colorScheme.tertiaryContainer : null),
      ),
    );
  }

  Widget _reminderTile(BuildContext context, VaultReminder reminder) {
    final theme = Theme.of(context);
    final status = _reminderStatusLabel(reminder);
    final statusColour = reminder.done
        ? theme.colorScheme.surfaceContainerHighest
        : (reminder.remindAtDate.isBefore(DateTime.now())
            ? theme.colorScheme.errorContainer
            : theme.colorScheme.secondaryContainer);
    final linked = _reminderLinkLabel(reminder);
    return ListTile(
      key: Key('reminder-${reminder.id}'),
      leading: Checkbox(
        key: Key('reminder-done-${reminder.id}'),
        value: reminder.done,
        onChanged: (value) async {
          final done = value ?? false;
          final ok = await _guard(context, () => c.setReminderDone(reminder.id, done));
          if (ok && context.mounted) {
            _toast(context, done ? 'Reminder marked as done.' : 'Reminder reopened.');
          }
        },
      ),
      title: Text(
        reminder.title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: reminder.done
            ? TextStyle(
                decoration: TextDecoration.lineThrough,
                color: theme.colorScheme.onSurfaceVariant,
              )
            : null,
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 2),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(_reminderWhenLabel(reminder.remindAtDate), style: theme.textTheme.bodySmall),
              Container(
                key: Key('reminder-status-${reminder.id}'),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: statusColour,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(status, style: theme.textTheme.labelSmall),
              ),
              if (linked != null)
                Text(
                  'Linked: $linked',
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
            ],
          ),
          if (reminder.note.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: _mutedText(theme, reminder.note, maxLines: 2),
            ),
        ],
      ),
      onTap: () => _editReminder(context, reminder),
      trailing: PopupMenuButton<String>(
        key: Key('reminder-menu-${reminder.id}'),
        tooltip: 'Reminder actions',
        icon: Icon(Icons.more_horiz, size: 20, color: theme.colorScheme.onSurfaceVariant),
        onSelected: (action) async {
          switch (action) {
            case 'edit':
              await _editReminder(context, reminder);
            case 'done':
              await _guard(context, () => c.setReminderDone(reminder.id, !reminder.done));
            case 'link':
              if (reminder.hasLinkedItem) {
                await _openStoredItem(context, reminder.itemType, reminder.itemId);
              }
            case 'delete':
              final ok = await _guard(context, () => c.deleteReminder(reminder.id));
              if (ok && context.mounted) _toast(context, 'Reminder deleted.');
          }
        },
        itemBuilder: (_) => [
          const PopupMenuItem(value: 'edit', child: Text('Edit')),
          PopupMenuItem(
            value: 'done',
            child: Text(reminder.done ? 'Mark as not done' : 'Mark as done'),
          ),
          if (reminder.hasLinkedItem)
            const PopupMenuItem(value: 'link', child: Text('Open linked item')),
          const PopupMenuItem(value: 'delete', child: Text('Delete')),
        ],
      ),
    );
  }

  String _reminderStatusLabel(VaultReminder reminder) {
    if (reminder.done) return 'Done';
    final now = DateTime.now();
    final when = reminder.remindAtDate;
    final diff = when.difference(now);
    if (diff.isNegative) return 'Overdue';
    final minutes = diff.inMinutes;
    if (minutes < 60) return 'Due soon';
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(when.year, when.month, when.day);
    final days = day.difference(today).inDays;
    if (days == 0) return 'Today';
    if (days == 1) return 'Tomorrow';
    return 'In $days days';
  }

  String? _reminderLinkLabel(VaultReminder reminder) {
    if (!reminder.hasLinkedItem) return null;
    String? title;
    switch (reminder.itemType) {
      case 'file':
        title = c.files.where((f) => f.id == reminder.itemId).firstOrNull?.name;
      case 'note':
        final note = c.notes.where((n) => n.id == reminder.itemId).firstOrNull;
        title = note == null ? null : (note.title.trim().isEmpty ? 'Untitled note' : note.title);
      case 'document':
        final doc = c.documents.where((d) => d.id == reminder.itemId).firstOrNull;
        title = doc == null ? null : (doc.title.trim().isEmpty ? 'Untitled document' : doc.title);
      case 'secret':
        final secret = c.secrets.where((s) => s.id == reminder.itemId).firstOrNull;
        title = secret == null ? null : (secret.title.trim().isEmpty ? 'Untitled secret' : secret.title);
      case 'link':
        title = c.links.where((l) => l.id == reminder.itemId).firstOrNull?.displayTitle;
    }
    if (title == null) return 'Item no longer available';
    return '${itemTypeLabel(reminder.itemType)} · $title';
  }

  List<_ReminderLinkOption> _reminderLinkOptions() {
    final options = <_ReminderLinkOption>[];
    for (final f in c.files) {
      options.add(_ReminderLinkOption('file', f.id, f.name));
    }
    for (final n in c.notes) {
      options.add(_ReminderLinkOption(
        'note',
        n.id,
        'Note · ${n.title.trim().isEmpty ? 'Untitled note' : n.title}',
      ));
    }
    for (final d in c.documents) {
      options.add(_ReminderLinkOption(
        'document',
        d.id,
        'Document · ${d.title.trim().isEmpty ? 'Untitled document' : d.title}',
      ));
    }
    for (final s in c.secrets) {
      options.add(_ReminderLinkOption(
        'secret',
        s.id,
        'Secret · ${s.title.trim().isEmpty ? 'Untitled secret' : s.title}',
      ));
    }
    for (final l in c.links) {
      options.add(_ReminderLinkOption('link', l.id, 'Link · ${l.displayTitle}'));
    }
    return options;
  }

  Future<void> _editReminder(BuildContext context, VaultReminder? existing) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => _ReminderDialog(
        existing: existing,
        linkOptions: _reminderLinkOptions(),
        onSave: (draft) async {
          try {
            if (existing == null) {
              await c.createReminder(
                title: draft.title,
                note: draft.note,
                remindAt: draft.remindAt,
                itemType: draft.itemType,
                itemId: draft.itemId,
              );
            } else {
              await c.updateReminder(
                existing.id,
                title: draft.title,
                note: draft.note,
                remindAt: draft.remindAt,
                itemType: draft.itemType,
                itemId: draft.itemId,
                done: existing.done,
              );
            }
            return null;
          } catch (e) {
            return c.friendlyError(e);
          }
        },
      ),
    );
    if (saved == true && context.mounted) {
      _toast(context, existing == null ? 'Reminder saved.' : 'Reminder updated.');
    }
  }

  // -------------------------------------------------------------- secrets

  String _secretQuery = '';

  IconData _secretIcon(String kind) {
    switch (kind) {
      case 'password':
        return Icons.password_outlined;
      case 'api_key':
        return Icons.vpn_key_outlined;
      case 'access_token':
        return Icons.token_outlined;
      case 'env_var':
        return Icons.terminal_outlined;
      case 'ssh_key':
        return Icons.dns_outlined;
      case 'private_key':
        return Icons.security_outlined;
      case 'recovery_phrase':
      case 'recovery_code':
        return Icons.restore_outlined;
      default:
        return Icons.key_outlined;
    }
  }

  Widget _secretsPage(BuildContext context) {
    final query = _secretQuery.trim().toLowerCase();
    final secrets = c.secrets.where((s) {
      if (query.isEmpty) return true;
      return s.title.toLowerCase().contains(query) ||
          s.username.toLowerCase().contains(query) ||
          s.url.toLowerCase().contains(query) ||
          s.notes.toLowerCase().contains(query);
    }).toList();
    return Padding(
      padding: const EdgeInsets.all(jidarPagePadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _PageHeader(
            title: 'Secrets',
            actions: [
              FilledButton.icon(
                key: const Key('new-secret-button'),
                onPressed: () => _editSecret(context, null),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('New secret'),
              ),
            ],
          ),
          TextField(
            key: const Key('secret-search'),
            controller: _secretSearchCtrl,
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search, size: 20),
              hintText: 'Search titles, usernames, URLs and notes',
            ),
            onChanged: (v) => setState(() => _secretQuery = v),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: secrets.isEmpty
                ? const _EmptyState(
                    icon: Icons.key_outlined,
                    title: 'No secrets yet.',
                    hint: 'Add a password, key or code. Values stay masked until you reveal them.',
                  )
                : ListView.separated(
                    itemCount: secrets.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, i) => _secretTile(context, secrets[i]),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _secretTile(BuildContext context, VaultSecret secret) {
    final theme = Theme.of(context);
    final tagIds = c.tagsForItem('secret', secret.id);
    final tagNames = {for (final t in c.tags) t.id: t.name};
    final subtitle = <String>[
      secretKindLabel(secret.kind),
      if (secret.username.isNotEmpty) secret.username,
      if (secret.expiry > 0) 'expires ${_dateLabel(secret.expiry)}',
    ].join(' · ');
    return ListTile(
      key: Key('secret-${secret.title}'),
      leading: _IconBadge(icon: _secretIcon(secret.kind)),
      title: Text(secret.title.isEmpty ? 'Untitled secret' : secret.title),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _mutedText(theme, subtitle, maxLines: 1),
          if (tagIds.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Wrap(
                spacing: 6,
                children: [
                  for (final id in tagIds)
                    if (tagNames.containsKey(id))
                      Chip(
                        label: Text(tagNames[id]!),
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                ],
              ),
            ),
        ],
      ),
      onTap: () => _editSecret(context, secret),
      trailing: PopupMenuButton<String>(
        key: Key('secret-menu-${secret.title}'),
        tooltip: 'Secret actions',
        icon: Icon(Icons.more_horiz, size: 20, color: theme.colorScheme.onSurfaceVariant),
        onSelected: (action) => _secretAction(context, secret, action),
        itemBuilder: (_) => const [
          PopupMenuItem(value: 'reveal', child: Text('Reveal / copy value')),
          PopupMenuItem(value: 'copy-username', child: Text('Copy username')),
          PopupMenuItem(value: 'copy-url', child: Text('Copy URL')),
          PopupMenuItem(value: 'edit', child: Text('Edit')),
          PopupMenuItem(value: 'move', child: Text('Move to collection…')),
          PopupMenuItem(value: 'favourite', child: Text('Toggle favourite')),
          PopupMenuItem(value: 'delete', child: Text('Delete')),
        ],
      ),
    );
  }

  Future<void> _secretAction(BuildContext context, VaultSecret secret, String action) async {
    switch (action) {
      case 'reveal':
        await _revealSecret(context, secret);
        break;
      case 'copy-username':
        if (secret.username.isEmpty) {
          if (context.mounted) _toast(context, 'No username saved for this secret.');
          break;
        }
        if (await _guard(context, () => c.copyToClipboard(secret.username)) && context.mounted) {
          _toast(context, 'Username copied.');
        }
        break;
      case 'copy-url':
        if (secret.url.isEmpty) {
          if (context.mounted) _toast(context, 'No URL saved for this secret.');
          break;
        }
        if (await _guard(context, () => c.copyToClipboard(secret.url)) && context.mounted) {
          _toast(context, 'URL copied.');
        }
        break;
      case 'edit':
        await _editSecret(context, secret);
        break;
      case 'move':
        await _moveItemToCollection(
          context,
          'secret',
          secret.id,
          secret.title.isEmpty ? 'Untitled secret' : secret.title,
        );
        break;
      case 'favourite':
        await _guard(context, () => c.toggleFavourite('secret', secret.id));
        break;
      case 'delete':
        await _guard(context, () => c.deleteSecret(secret.id));
        break;
    }
  }

  Future<String?> _askPassphrase(BuildContext context, String title) async {
    final field = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          key: const Key('reauth-passphrase'),
          controller: field,
          obscureText: true,
          autofocus: true,
          autocorrect: false,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: false,
          spellCheckConfiguration: const SpellCheckConfiguration.disabled(),
          onSubmitted: (_) => Navigator.of(context).pop(field.text),
          decoration: const InputDecoration(labelText: 'Vault passphrase'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          FilledButton(
            key: const Key('reauth-submit'),
            onPressed: () => Navigator.of(context).pop(field.text),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    return value;
  }

  Future<void> _revealSecret(BuildContext context, VaultSecret secret) async {
    final passphrase = await _askPassphrase(context, 'Confirm passphrase to reveal');
    if (passphrase == null) return;
    String? value;
    String? error;
    try {
      value = await c.revealSecret(secret.id, passphrase);
    } catch (e) {
      error = c.friendlyError(e);
    }
    if (!context.mounted) return;
    if (value == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error ?? 'Could not reveal.')));
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(secret.title),
        content: SelectableText(value!, key: const Key('revealed-value')),
        actions: [
          TextButton(
            onPressed: () async {
              try {
                await c.copyToClipboard(value!);
                if (context.mounted) Navigator.of(context).pop();
              } catch (e) {
                if (context.mounted) _toast(context, c.friendlyError(e));
              }
            },
            child: const Text('Copy'),
          ),
          FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Close')),
        ],
      ),
    );
  }

  Future<void> _editSecret(BuildContext context, VaultSecret? existing) async {
    String value = '';
    if (existing != null) {
      final passphrase = await _askPassphrase(context, 'Confirm passphrase to edit');
      if (passphrase == null) return;
      try {
        value = await c.revealSecret(existing.id, passphrase);
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(c.friendlyError(e))),
          );
        }
        return;
      }
    }
    if (!context.mounted) return;

    final titleCtrl = TextEditingController(text: existing?.title ?? '');
    final userCtrl = TextEditingController(text: existing?.username ?? '');
    final valueCtrl = TextEditingController(text: value);
    final urlCtrl = TextEditingController(text: existing?.url ?? '');
    final notesCtrl = TextEditingController(text: existing?.notes ?? '');
    String kind = existing?.kind ?? 'password';
    String folderId = existing?.folderId ?? '';
    int expiry = existing?.expiry ?? 0;
    final selectedTags = existing == null ? <String>{} : c.tagsForItem('secret', existing.id);
    String? validationError;

    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text(existing == null ? 'New secret' : 'Edit secret'),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DropdownButtonFormField<String>(
                    key: const Key('secret-kind'),
                    initialValue: kind,
                    decoration: const InputDecoration(labelText: 'Type'),
                    items: [
                      for (final k in secretKinds)
                        DropdownMenuItem(value: k, child: Text(secretKindLabel(k))),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => kind = v);
                    },
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('secret-title'),
                    controller: titleCtrl,
                    onChanged: (_) {
                      if (validationError != null) setState(() => validationError = null);
                    },
                    decoration: const InputDecoration(labelText: 'Title'),
                  ),
                  if (validationError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        validationError!,
                        key: const Key('secret-error'),
                        style: TextStyle(color: Theme.of(context).colorScheme.error),
                      ),
                    ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('secret-username'),
                    controller: userCtrl,
                    decoration: const InputDecoration(labelText: 'Username / account'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('secret-value'),
                    controller: valueCtrl,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    enableIMEPersonalizedLearning: false,
                    spellCheckConfiguration: const SpellCheckConfiguration.disabled(),
                    decoration: const InputDecoration(labelText: 'Value (encrypted)'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('secret-url'),
                    controller: urlCtrl,
                    decoration: const InputDecoration(labelText: 'URL'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('secret-notes'),
                    controller: notesCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(labelText: 'Notes'),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          expiry > 0 ? 'Expires ${_dateLabel(expiry)}' : 'No expiry date',
                        ),
                      ),
                      TextButton(
                        onPressed: () async {
                          final picked = await showDatePicker(
                            context: context,
                            firstDate: DateTime(2000),
                            lastDate: DateTime(2100),
                            initialDate: expiry > 0
                                ? DateTime.fromMillisecondsSinceEpoch(expiry * 1000)
                                : DateTime.now(),
                          );
                          if (picked != null) {
                            setState(() => expiry = picked.millisecondsSinceEpoch ~/ 1000);
                          }
                        },
                        child: const Text('Pick date'),
                      ),
                      if (expiry > 0)
                        TextButton(
                          onPressed: () => setState(() => expiry = 0),
                          child: const Text('Clear'),
                        ),
                    ],
                  ),
                  if (c.folders.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    DropdownButtonFormField<String>(
                      initialValue: folderId,
                      decoration: const InputDecoration(labelText: 'Folder'),
                      items: [
                        const DropdownMenuItem(value: '', child: Text('No folder')),
                        for (final f in c.folders) DropdownMenuItem(value: f.id, child: Text(f.name)),
                      ],
                      onChanged: (v) => setState(() => folderId = v ?? ''),
                    ),
                  ],
                  if (c.tags.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final tag in c.tags)
                          FilterChip(
                            key: Key('secret-tag-${tag.name}'),
                            label: Text(tag.name),
                            selected: selectedTags.contains(tag.id),
                            onSelected: (_) => setState(() {
                              if (selectedTags.contains(tag.id)) {
                                selectedTags.remove(tag.id);
                              } else {
                                selectedTags.add(tag.id);
                              }
                            }),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
            FilledButton(
              key: const Key('secret-save'),
              onPressed: () {
                if (titleCtrl.text.trim().isEmpty) {
                  setState(() => validationError = 'A title is required.');
                  return;
                }
                Navigator.of(context).pop(true);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (saved != true) return;
    try {
      VaultSecret? result;
      if (existing == null) {
        result = await c.createSecret(
          kind: kind,
          title: titleCtrl.text.trim(),
          username: userCtrl.text,
          value: valueCtrl.text,
          url: urlCtrl.text.trim(),
          notes: notesCtrl.text,
          expiry: expiry,
          folderId: folderId,
        );
        _secretSearchCtrl.clear();
        if (mounted) setState(() => _secretQuery = '');
      } else {
        await c.updateSecret(
          existing.id,
          folderId: folderId,
          kind: kind,
          title: titleCtrl.text.trim(),
          username: userCtrl.text,
          value: valueCtrl.text,
          url: urlCtrl.text.trim(),
          notes: notesCtrl.text,
          expiry: expiry,
        );
        result = existing;
      }
      if (result != null) {
        final current = c.tagsForItem('secret', result.id);
        for (final tag in c.tags) {
          final want = selectedTags.contains(tag.id);
          final has = current.contains(tag.id);
          if (want != has) {
            await c.toggleItemTag('secret', result.id, tag.id);
          }
        }
      }
    } catch (e) {
      if (context.mounted) _toast(context, c.friendlyError(e));
    }
  }

  // ------------------------------------------------------ favourites/deleted

  Widget _favouritesPage(BuildContext context) {
    final theme = Theme.of(context);
    final titles = <String, String>{
      for (final f in c.files) 'file:${f.id}': f.name,
      for (final n in c.notes) 'note:${n.id}': n.title,
      for (final s in c.secrets) 'secret:${s.id}': s.title,
      for (final d in c.documents) 'document:${d.id}': d.title,
      for (final l in c.links) 'link:${l.id}': l.displayTitle,
    };
    final entries = c.favourites
        .where((f) => titles.containsKey('${f.itemType}:${f.itemId}'))
        .toList();
    return Padding(
      padding: const EdgeInsets.all(jidarPagePadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _PageHeader(title: 'Favourites'),
          Expanded(
            child: entries.isEmpty
                ? const _EmptyState(
                    icon: Icons.star_outline,
                    title: 'Nothing favourited yet.',
                    hint: 'Star a file, note, document, secret or link to pin it here.',
                  )
                : ListView(
                    children: [
                      for (final f in entries)
                        ListTile(
                          leading: _IconBadge(icon: _itemTypeIcon(f.itemType)),
                          title: Text(titles['${f.itemType}:${f.itemId}']!),
                          onTap: () => _openStoredItem(context, f.itemType, f.itemId),
                          trailing: IconButton(
                            key: Key('favourite-${f.itemType}-${f.itemId}'),
                            tooltip: 'Remove favourite',
                            icon: Icon(Icons.star, color: theme.colorScheme.primary),
                            onPressed: () =>
                                _guard(context, () => c.toggleFavourite(f.itemType, f.itemId)),
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _deletedPage(BuildContext context) {
    final theme = Theme.of(context);
    final isEmpty = c.deletedFiles.isEmpty &&
        c.deletedNotes.isEmpty &&
        c.deletedSecrets.isEmpty &&
        c.deletedDocuments.isEmpty &&
        c.deletedLinks.isEmpty;
    Widget deleteForever(Key key, IconData icon, VoidCallback onPressed) => IconButton(
          key: key,
          tooltip: 'Delete forever',
          icon: Icon(icon, size: 20, color: theme.colorScheme.error),
          onPressed: onPressed,
        );
    return Padding(
      padding: const EdgeInsets.all(jidarPagePadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _PageHeader(
            title: 'Trash',
            subtitle: 'Recently deleted items wait here until you restore or purge them.',
          ),
          Expanded(
            child: isEmpty
                ? const _EmptyState(
                    icon: Icons.delete_outline,
                    title: 'Trash is empty.',
                    hint: 'Deleted items wait here until you restore or purge them.',
                  )
                : ListView(
                    children: [
                      for (final file in c.deletedFiles)
                        ListTile(
                          leading: const _IconBadge(icon: Icons.insert_drive_file_outlined),
                          title: Text(file.name),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              TextButton(
                                key: Key('restore-file-${file.id}'),
                                onPressed: () => _guard(context, () => c.restoreFile(file.id)),
                                child: const Text('Restore'),
                              ),
                              deleteForever(
                                Key('purge-file-${file.id}'),
                                Icons.delete_forever_outlined,
                                () => _guard(context, () => c.purgeFile(file.id)),
                              ),
                            ],
                          ),
                        ),
                      for (final note in c.deletedNotes)
                        ListTile(
                          leading: const _IconBadge(icon: Icons.sticky_note_2_outlined),
                          title: Text(note.title),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              TextButton(
                                key: Key('restore-note-${note.id}'),
                                onPressed: () => _guard(context, () => c.restoreNote(note.id)),
                                child: const Text('Restore'),
                              ),
                              deleteForever(
                                Key('purge-note-${note.id}'),
                                Icons.delete_forever_outlined,
                                () => _guard(context, () => c.purgeNote(note.id)),
                              ),
                            ],
                          ),
                        ),
                      for (final doc in c.deletedDocuments)
                        ListTile(
                          leading: const _IconBadge(icon: Icons.description_outlined),
                          title: Text(doc.title),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              TextButton(
                                key: Key('restore-document-${doc.id}'),
                                onPressed: () => _guard(context, () => c.restoreDocument(doc.id)),
                                child: const Text('Restore'),
                              ),
                              deleteForever(
                                Key('purge-document-${doc.id}'),
                                Icons.delete_forever_outlined,
                                () => _guard(context, () => c.purgeDocument(doc.id)),
                              ),
                            ],
                          ),
                        ),
                      for (final secret in c.deletedSecrets)
                        ListTile(
                          leading: const _IconBadge(icon: Icons.key_outlined),
                          title: Text(secret.title),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              TextButton(
                                key: Key('restore-secret-${secret.id}'),
                                onPressed: () => _guard(context, () => c.restoreSecret(secret.id)),
                                child: const Text('Restore'),
                              ),
                              deleteForever(
                                Key('purge-secret-${secret.id}'),
                                Icons.delete_forever_outlined,
                                () => _guard(context, () => c.purgeSecret(secret.id)),
                              ),
                            ],
                          ),
                        ),
                      for (final link in c.deletedLinks)
                        ListTile(
                          leading: const _IconBadge(icon: Icons.link_outlined),
                          title: Text(link.displayTitle),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              TextButton(
                                key: Key('restore-link-${link.id}'),
                                onPressed: () => _guard(context, () => c.restoreLink(link.id)),
                                child: const Text('Restore'),
                              ),
                              deleteForever(
                                Key('purge-link-${link.id}'),
                                Icons.delete_forever_outlined,
                                () => _guard(context, () => c.purgeLink(link.id)),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------- search

  IconData _itemTypeIcon(String type) {
    switch (type) {
      case 'file':
        return Icons.insert_drive_file_outlined;
      case 'document':
        return Icons.description_outlined;
      case 'secret':
        return Icons.key_outlined;
      case 'link':
        return Icons.link_outlined;
      default:
        return Icons.sticky_note_2_outlined;
    }
  }

  Widget _hitTile(BuildContext context, GlobalSearchHit hit, {VoidCallback? onTap}) {
    final theme = Theme.of(context);
    return ListTile(
      key: Key('hit-${hit.itemType}-${hit.itemId}'),
      leading: _IconBadge(icon: _itemTypeIcon(hit.itemType)),
      title: Text(hit.displayTitle, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: _mutedText(
        theme,
        '${itemTypeLabel(hit.itemType)} · ${c.collectionLabel(hit.collectionId, hit.collectionName)}',
        maxLines: 1,
      ),
      onTap: onTap ?? () => _openHit(context, hit),
    );
  }

  Future<void> _openHit(BuildContext context, GlobalSearchHit hit) async {
    try {
      await c.focusHit(hit);
      if (!context.mounted) return;
      await _openStoredItem(context, hit.itemType, hit.itemId);
    } catch (e) {
      if (context.mounted) _toast(context, c.friendlyError(e));
    }
  }

  Future<void> _openStoredItem(
    BuildContext context,
    String itemType,
    String itemId,
  ) async {
    var found = false;
    switch (itemType) {
      case 'note':
        final note = c.notes.where((n) => n.id == itemId).firstOrNull;
        found = note != null;
        if (note != null) await _editNote(context, note);
      case 'file':
        final file = c.files.where((f) => f.id == itemId).firstOrNull;
        found = file != null;
        if (file != null) await _previewFile(context, file);
      case 'document':
        final doc = c.documents.where((d) => d.id == itemId).firstOrNull;
        found = doc != null;
        if (doc != null) await _editDocument(context, doc);
      case 'secret':
        final secret = c.secrets.where((s) => s.id == itemId).firstOrNull;
        found = secret != null;
        if (secret != null) await _editSecret(context, secret);
      case 'link':
        final link = c.links.where((l) => l.id == itemId).firstOrNull;
        found = link != null;
        if (link != null) await _editLink(context, link);
    }
    if (!found && context.mounted) {
      _toast(context, 'This item is no longer available in this collection.');
    }
  }

  Widget _searchPage(BuildContext context) {
    final theme = Theme.of(context);
    final daysLabel = switch (c.globalDays) {
      7 => 'Last 7 days',
      30 => 'Last 30 days',
      365 => 'Last year',
      _ => 'Any time',
    };
    final tokens = JidarTokens.of(context);
    final inputStyle = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurface,
      fontWeight: FontWeight.w500,
    );
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(
            jidarPagePadding,
            jidarPagePadding,
            jidarPagePadding,
            0,
          ),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
          _PageHeader(
            title: 'Search',
            actions: [
              IconButton(
                key: const Key('quick-open-button'),
                tooltip: 'Quick open (Ctrl+K)',
                onPressed: () => _quickOpen(context),
                icon: const Icon(Icons.bolt_outlined),
              ),
              const SizedBox(width: 4),
              FilledButton.tonalIcon(
                key: const Key('save-search-button'),
                onPressed: () => _saveSmartFolder(context),
                icon: const Icon(Icons.bookmark_add_outlined, size: 18),
                label: const Text('Save search'),
              ),
            ],
          ),
          TextField(
            key: const Key('search-field'),
            autofocus: true,
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search, size: 20),
              hintText: 'Search every collection — titles and content',
            ),
            onChanged: (v) => c.updateGlobalSearch(query: v),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _DropdownPill(
                child: DropdownButton<String>(
                  key: const Key('search-collection'),
                  value: c.globalCollection,
                  isDense: true,
                  underline: const SizedBox.shrink(),
                  dropdownColor: tokens.card,
                  borderRadius: BorderRadius.circular(jidarRadiusMd),
                  icon: Icon(Icons.expand_more, size: 18, color: theme.colorScheme.onSurfaceVariant),
                  style: inputStyle,
                  items: [
                    const DropdownMenuItem(value: '', child: Text('All collections')),
                    for (final col in c.collections)
                      DropdownMenuItem(value: col.id, child: Text(c.collectionDisplayName(col))),
                  ],
                  onChanged: (v) => c.updateGlobalSearch(collectionId: v ?? ''),
                ),
              ),
              _DropdownPill(
                child: DropdownButton<int>(
                  key: const Key('search-date'),
                  value: c.globalDays,
                  isDense: true,
                  underline: const SizedBox.shrink(),
                  dropdownColor: tokens.card,
                  borderRadius: BorderRadius.circular(jidarRadiusMd),
                  icon: Icon(Icons.expand_more, size: 18, color: theme.colorScheme.onSurfaceVariant),
                  style: inputStyle,
                  items: const [
                    DropdownMenuItem(value: 0, child: Text('Any time')),
                    DropdownMenuItem(value: 7, child: Text('Last 7 days')),
                    DropdownMenuItem(value: 30, child: Text('Last 30 days')),
                    DropdownMenuItem(value: 365, child: Text('Last year')),
                  ],
                  onChanged: (v) => c.updateGlobalSearch(days: v ?? 0),
                ),
              ),
              Text('· $daysLabel', style: theme.textTheme.bodySmall),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final type in const ['note', 'file', 'document', 'secret', 'link'])
                FilterChip(
                  key: Key('search-type-$type'),
                  label: Text(itemTypeLabel(type)),
                  selected: c.globalTypes.contains(type),
                  onSelected: (_) => c.toggleGlobalType(type),
                ),
              FilterChip(
                key: const Key('search-favourites'),
                avatar: const Icon(Icons.star_outline, size: 16),
                label: const Text('Favourites'),
                selected: c.globalFavouritesOnly,
                onSelected: (v) => c.updateGlobalSearch(favouritesOnly: v),
              ),
              for (final tag in c.tags)
                FilterChip(
                  key: Key('search-tag-${tag.name}'),
                  label: Text(tag.name),
                  selected: c.globalTagIds.contains(tag.id),
                  onSelected: (_) => c.toggleGlobalTag(tag.id),
                ),
              if (c.globalTypes.isNotEmpty || c.globalTagIds.isNotEmpty || c.globalCollection.isNotEmpty || c.globalDays != 0 || c.globalFavouritesOnly)
                ActionChip(
                  key: const Key('search-clear-filters'),
                  avatar: const Icon(Icons.clear, size: 16),
                  label: const Text('Clear filters'),
                  onPressed: () => c.clearGlobalFilters(),
                ),
            ],
          ),
          const SizedBox(height: jidarSectionGap),
              ],
            ),
          ),
        ),
        if (c.globalHits.isEmpty)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: _EmptyState(
              icon: Icons.manage_search_outlined,
              title: 'Start searching',
              hint: 'Search across every collection, or choose filters to browse.',
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              jidarPagePadding,
              0,
              jidarPagePadding,
              jidarPagePadding,
            ),
            sliver: SliverList.separated(
              itemCount: c.globalHits.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, i) => _hitTile(context, c.globalHits[i]),
            ),
          ),
      ],
    );
  }

  Future<void> _saveSmartFolder(BuildContext context) async {
    final name = await _promptText(
      context,
      title: 'Save as smart folder',
      label: 'Name',
      initial: c.globalQuery.trim().isEmpty ? 'Saved search' : c.globalQuery.trim(),
    );
    if (name == null || name.trim().isEmpty) return;
    final error = await c.saveSmartFolder(name.trim());
    if (error != null && context.mounted) {
      _toast(context, error);
    } else if (context.mounted) {
      _toast(context, 'Smart folder saved.');
    }
  }

  Widget _smartPage(BuildContext context) {
    final theme = Theme.of(context);
    final active = c.smartFolders.where((f) => f.id == c.activeSmartFolderId).firstOrNull;
    final tagNames = {for (final t in c.tags) t.id: t.name};
    return Padding(
      padding: const EdgeInsets.all(jidarPagePadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _PageHeader(
            title: 'Smart folders',
            subtitle: 'Saved searches that stay up to date as you add items.',
            actions: [
              TextButton.icon(
                key: const Key('new-smart-folder-button'),
                onPressed: () => c.selectSection(VaultSection.search),
                icon: const Icon(Icons.search, size: 18),
                label: const Text('Run a search to save'),
              ),
            ],
          ),
          if (c.smartFolders.isEmpty)
            Expanded(
              child: const _EmptyState(
                icon: Icons.bookmark_border,
                title: 'No smart folders yet.',
                hint: 'Search, then choose “Save as smart folder” to keep it here.',
              ),
            )
          else
            Expanded(
              child: ListView(
                children: [
                  for (final folder in c.smartFolders)
                    ListTile(
                      key: Key('smart-folder-${folder.name}'),
                      leading: const _IconBadge(icon: Icons.filter_alt_outlined),
                      title: Text(folder.name),
                      subtitle: _mutedText(
                        theme,
                        [
                          if (folder.query.isNotEmpty) '“${folder.query}”',
                          if (folder.types.isNotEmpty) folder.types.map(itemTypeLabel).join(', '),
                          if (folder.tagIds.isNotEmpty)
                            folder.tagIds.map((id) => tagNames[id] ?? '').where((n) => n.isNotEmpty).join(', '),
                          if (folder.days > 0) 'last ${folder.days} days',
                          if (folder.favouritesOnly) 'favourites',
                        ].join(' · '),
                        maxLines: 2,
                      ),
                      onTap: () async {
                        final error = await c.openSmartFolder(folder.id);
                        if (error != null && context.mounted) _toast(context, error);
                      },
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (c.activeSmartFolderId == folder.id)
                            Icon(Icons.check_circle_outline, size: 18, color: theme.colorScheme.primary),
                          TextButton(
                            key: Key('run-smart-folder-${folder.name}'),
                            onPressed: () async {
                              final error = await c.openSmartFolder(folder.id);
                              if (error != null && context.mounted) _toast(context, error);
                            },
                            child: const Text('Open'),
                          ),
                          IconButton(
                            key: Key('delete-smart-folder-${folder.name}'),
                            tooltip: 'Delete smart folder',
                            icon: const Icon(Icons.delete_outline, size: 20),
                            onPressed: () => _guard(context, () => c.deleteSmartFolder(folder.id)),
                          ),
                        ],
                      ),
                    ),
                  if (active != null && c.smartHits.isNotEmpty) ...[
                    const Divider(height: 24),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text('${c.smartHits.length} result${c.smartHits.length == 1 ? '' : 's'} in “${active.name}”',
                          style: theme.textTheme.titleSmall),
                    ),
                  ],
                  if (active != null)
                    for (final hit in c.smartHits) _hitTile(context, hit),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _recentPage(BuildContext context) {
    final collectionId = c.currentCollection?.id;
    final items = c.recentItems.where((h) => h.collectionId == collectionId).toList();
    return Padding(
      padding: const EdgeInsets.all(jidarPagePadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _PageHeader(
            title: 'Recent',
            subtitle: 'Recently added in Default Storage.',
            actions: [
              IconButton(
                key: const Key('recent-refresh'),
                tooltip: 'Refresh',
                onPressed: () => _guard(context, c.loadRecent),
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          Expanded(
            child: items.isEmpty
                ? const _EmptyState(
                    icon: Icons.history,
                    title: 'Nothing added yet.',
                    hint: 'New files, notes, IDs, secrets and links appear here first.',
                  )
                : ListView.separated(
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, i) => _hitTile(context, items[i]),
                  ),
          ),
        ],
      ),
    );
  }

  Future<void> _quickOpen(BuildContext context) async {
    final field = TextEditingController();
    List<GlobalSearchHit> hits = [];
    int seq = 0;
    String lastQuery = '';
    final selected = await showDialog<GlobalSearchHit>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) {
          final theme = Theme.of(context);
          Future<void> search(String value) async {
            final query = value.trim();
            final mine = ++seq;
            if (query.isEmpty) {
              if (dialogContext.mounted) {
                setState(() {
                  hits = [];
                  lastQuery = '';
                });
              }
              return;
            }
            List<GlobalSearchHit> found;
            try {
              found = await c.quickSearch(query);
            } catch (_) {
              found = [];
            }
            if (mine != seq || !dialogContext.mounted) return;
            setState(() {
              hits = found;
              lastQuery = query;
            });
          }

          Future<void> submit() async {
            final query = field.text.trim();
            if (query.isEmpty) return;
            var found = hits;
            if (found.isEmpty || lastQuery != query) {
              try {
                found = await c.quickSearch(query);
              } catch (_) {
                found = [];
              }
            }
            if (found.isNotEmpty && dialogContext.mounted) {
              Navigator.of(dialogContext).pop(found.first);
            }
          }

          return Dialog(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 580, maxHeight: 500),
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      key: const Key('quick-open-field'),
                      controller: field,
                      autofocus: true,
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.bolt_outlined, size: 20),
                        hintText: 'Jump to any item in any collection…',
                      ),
                      onChanged: search,
                      onSubmitted: (_) => submit(),
                    ),
                    const SizedBox(height: 10),
                    Flexible(
                      child: hits.isEmpty
                          ? Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                'Type to find notes, files, documents, secrets and links.',
                                textAlign: TextAlign.center,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            )
                          : ListView(
                              shrinkWrap: true,
                              children: [
                                for (final hit in hits.take(12))
                                  _hitTile(
                                    context,
                                    hit,
                                    onTap: () => Navigator.of(dialogContext).pop(hit),
                                  ),
                              ],
                            ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    if (selected == null || !context.mounted) return;
    await _openHit(context, selected);
  }


  // -------------------------------------------------------------- settings

  Widget _settingsPage(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = JidarTokens.of(context);
    final usage = c.usage;
    final dropdownStyle = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurface,
      fontWeight: FontWeight.w600,
    );
    return ListView(
      padding: const EdgeInsets.all(jidarPagePadding),
      children: [
        Text('Settings', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 4),
        Text(
          'Manage your vault, privacy and appearance.',
          style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 20),
        if (usage != null) ...[
          Card(
            child: ListTile(
              leading: const _IconBadge(icon: Icons.cloud_outlined),
              title: Text(
                '${formatBytes(usage.usedBytes)} stored in ${c.currentCollection == null ? 'this collection' : c.collectionDisplayName(c.currentCollection!)}',
              ),
              subtitle: _mutedText(
                theme,
                '${usage.fileCount} files · ${usage.noteCount} notes',
                maxLines: 1,
              ),
            ),
          ),
          const SizedBox(height: jidarSectionGap),
        ],
        _SettingsGroup(
          title: 'Vault',
          children: [
            ListTile(
              leading: const _IconBadge(icon: Icons.lock_outline),
              title: const Text('Lock now'),
              onTap: () => c.lock(),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const _IconBadge(icon: Icons.password_outlined),
              title: const Text('Change passphrase'),
              onTap: () => _changePassphrase(context),
            ),
            const Divider(height: 1),
            ListTile(
              key: const Key('rotate-recovery'),
              leading: const _IconBadge(icon: Icons.autorenew),
              title: const Text('Replace recovery phrase'),
              subtitle: _mutedText(
                theme,
                'Issues a new 24-word phrase. The old phrase stops working.',
              ),
              onTap: () => _rotateRecovery(context),
            ),
          ],
        ),
        _SettingsGroup(
          title: 'Links',
          children: [
            ListTile(
              key: const Key('fetch-link-metadata'),
              leading: const _IconBadge(icon: Icons.travel_explore_outlined),
              title: const Text('Fetch link metadata online'),
              subtitle: _mutedText(
                theme,
                'Looks up titles, descriptions and thumbnails for saved links. '
                    'Off means links stay local and pending.',
              ),
              trailing: Switch(
                value: c.fetchLinkMetadata,
                onChanged: (v) => _guard(context, () => c.setFetchLinkMetadata(v)),
              ),
              onTap: () =>
                  _guard(context, () => c.setFetchLinkMetadata(!c.fetchLinkMetadata)),
            ),
          ],
        ),
        _SettingsGroup(
          title: Platform.isAndroid ? 'Protection on this device' : 'Protection on this PC',
          children: [
            ListTile(
              key: const Key('hello-tile'),
              leading: const _IconBadge(icon: Icons.fingerprint),
              title: Text('Unlock with ${c.biometricLabel}'),
              subtitle: _mutedText(
                theme,
                !c.biometricSupported
                    ? 'Available on Windows and Android only.'
                    : c.helloEnrolled
                        ? 'Enrolled. Your passphrase and recovery phrase still work.'
                        : Platform.isAndroid
                            ? 'Use your fingerprint or face, backed by the Android Keystore, to unlock this vault.'
                            : 'Use Windows Hello (PIN, fingerprint or face) to unlock this vault on this PC.',
              ),
              trailing: !c.biometricSupported
                  ? null
                  : TextButton(
                      key: Key(c.helloEnrolled ? 'hello-disable' : 'hello-enable'),
                      onPressed: _helloBusy
                          ? null
                          : () async {
                              setState(() => _helloBusy = true);
                              try {
                                if (c.helloEnrolled) {
                                  await c.disableHello();
                                  if (context.mounted) _toast(context, '${c.biometricLabel} removed.');
                                } else {
                                  final error = await c.enrollHello();
                                  if (context.mounted) {
                                    _toast(context, error ?? '${c.biometricLabel} enabled.');
                                  }
                                }
                              } catch (e) {
                                if (context.mounted) _toast(context, c.friendlyError(e));
                              } finally {
                                if (mounted) setState(() => _helloBusy = false);
                              }
                            },
                      child: Text(_helloBusy ? 'Working…' : (c.helloEnrolled ? 'Disable' : 'Enable')),
                    ),
            ),
            const Divider(height: 1),
            ListTile(
              key: const Key('clipboard-clear-tile'),
              leading: const _IconBadge(icon: Icons.content_paste_off_outlined),
              title: const Text('Clear clipboard after copy'),
              subtitle: _mutedText(
                theme,
                'Clears only if the clipboard still holds what Jidar copied.',
              ),
              trailing: DropdownButton<int>(
                key: const Key('clipboard-clear-seconds'),
                value: c.clipboardClearSeconds,
                underline: const SizedBox.shrink(),
                dropdownColor: tokens.card,
                borderRadius: BorderRadius.circular(jidarRadiusMd),
                icon: Icon(Icons.expand_more, size: 18, color: theme.colorScheme.onSurfaceVariant),
                style: dropdownStyle,
                items: const [
                  DropdownMenuItem(value: 0, child: Text('Never')),
                  DropdownMenuItem(value: 30, child: Text('30 s')),
                  DropdownMenuItem(value: 60, child: Text('60 s')),
                  DropdownMenuItem(value: 120, child: Text('2 min')),
                ],
                onChanged: (v) {
                  if (v != null) _guard(context, () => c.setClipboardClearSeconds(v));
                },
              ),
            ),
            const Divider(height: 1),
            ListTile(
              key: const Key('capture-protection-tile'),
              leading: const _IconBadge(icon: Icons.visibility_off_outlined),
              title: const Text('Hide window from screen capture'),
              subtitle: _mutedText(
                theme,
                'Blocks most screenshots and screen shares on Windows 10 2004+.',
              ),
              trailing: Switch(
                value: c.hideFromCapture,
                onChanged: (v) => _guard(context, () => c.setHideFromCapture(v)),
              ),
              onTap: () => _guard(context, () => c.setHideFromCapture(!c.hideFromCapture)),
            ),
            const Divider(height: 1),
            ListTile(
              key: const Key('expiry-reminders-tile'),
              leading: const _IconBadge(icon: Icons.notifications_active_outlined),
              title: const Text('Expiry reminders'),
              subtitle: _mutedText(
                theme,
                'Local Windows notifications when documents or secrets are due soon.',
              ),
              trailing: Switch(
                value: c.expiryReminders,
                onChanged: (v) => _guard(context, () => c.setExpiryReminders(v)),
              ),
              onTap: () => _guard(context, () => c.setExpiryReminders(!c.expiryReminders)),
            ),
            if (c.expiryReminders) ...[
              const Divider(height: 1),
              ListTile(
                key: const Key('notification-titles-tile'),
                leading: const _IconBadge(icon: Icons.title),
                title: const Text('Show item titles in reminders'),
                subtitle: _mutedText(theme, 'Off: reminders only say how many items are due soon.'),
                trailing: Switch(
                  value: c.notificationTitles,
                  onChanged: (v) => _guard(context, () => c.setNotificationTitles(v)),
                ),
                onTap: () =>
                    _guard(context, () => c.setNotificationTitles(!c.notificationTitles)),
              ),
            ],
            const Divider(height: 1),
            ListTile(
              key: const Key('tray-tile'),
              leading: const _IconBadge(icon: Icons.minimize_outlined),
              title: const Text('Keep running in the tray'),
              subtitle: _mutedText(
                theme,
                'Closing the window hides Jidar in the notification area and locks the vault.',
              ),
              trailing: Switch(
                value: c.trayEnabled,
                onChanged: (v) => _guard(context, () => c.setTrayEnabled(v)),
              ),
              onTap: () => _guard(context, () => c.setTrayEnabled(!c.trayEnabled)),
            ),
          ],
        ),
        _SettingsGroup(
          title: 'Backup',
          children: [
            ListTile(
              key: const Key('backup-now'),
              leading: const _IconBadge(icon: Icons.archive_outlined),
              title: const Text('Backup now'),
              subtitle: _mutedText(theme, 'Write one encrypted backup file to any location'),
              onTap: () => _backupNow(context),
            ),
            const Divider(height: 1),
            ListTile(
              key: const Key('verify-backup'),
              leading: const _IconBadge(icon: Icons.verified_outlined),
              title: const Text('Verify backup'),
              subtitle: _mutedText(theme, 'Check every hash without restoring'),
              onTap: () => _verifyBackup(context),
            ),
            const Divider(height: 1),
            ListTile(
              key: const Key('restore-backup'),
              leading: const _IconBadge(icon: Icons.settings_backup_restore),
              title: const Text('Restore from backup'),
              subtitle: _mutedText(theme, 'Replace this vault with a backup, safe copy kept'),
              onTap: () => _restoreBackup(context),
            ),
          ],
        ),
        _SettingsGroup(
          title: 'Appearance',
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Theme', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 10),
                  SegmentedButton<ThemeMode>(
                    key: const Key('appearance-control'),
                    segments: const [
                      ButtonSegment(value: ThemeMode.system, label: Text('System'), icon: Icon(Icons.brightness_auto)),
                      ButtonSegment(value: ThemeMode.light, label: Text('Light'), icon: Icon(Icons.light_mode)),
                      ButtonSegment(value: ThemeMode.dark, label: Text('Dark'), icon: Icon(Icons.dark_mode)),
                    ],
                    selected: {c.appearance},
                    onSelectionChanged: (set) => c.setAppearance(set.first),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Auto-lock after inactivity', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<int>(
                    key: const Key('autolock-dropdown'),
                    initialValue: c.autoLockSeconds,
                    items: const [
                      DropdownMenuItem(value: 60, child: Text('1 minute')),
                      DropdownMenuItem(value: 300, child: Text('5 minutes')),
                      DropdownMenuItem(value: 900, child: Text('15 minutes')),
                      DropdownMenuItem(value: 1800, child: Text('30 minutes')),
                      DropdownMenuItem(value: 0, child: Text('Never')),
                    ],
                    onChanged: (v) {
                      if (v != null) _guard(context, () => c.setAutoLockSeconds(v));
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
        _SettingsGroup(
          title: 'About',
          children: [
            ListTile(
              key: const Key('about-tile'),
              leading: const _IconBadge(icon: Icons.info_outline),
              title: const Text('About Jidar'),
              subtitle: _mutedText(theme, 'Version $kJidarVersion — offline-first personal security vault'),
              onTap: () => _showAbout(context),
            ),
            const Divider(height: 1),
            ListTile(
              key: const Key('shortcuts-tile'),
              leading: const _IconBadge(icon: Icons.keyboard_outlined),
              title: const Text('Keyboard shortcuts'),
              subtitle: _mutedText(theme, 'Ctrl+K quick open · Ctrl+L lock the vault'),
              onTap: () => _showShortcuts(context),
            ),
          ],
        ),
        const SizedBox(height: 8),
      ],
    );
  }


  Future<void> _showAbout(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Jidar'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Version $kJidarVersion', style: Theme.of(dialogContext).textTheme.titleSmall),
            const SizedBox(height: 8),
            const Text(
              'An offline-first personal security vault. Your files, documents, secrets, notes and '
              'links are encrypted on this device with keys that never leave it.',
            ),
            const SizedBox(height: 8),
            const Text(
              'There is no account, no telemetry and no sync. Link metadata fetching is the only '
              'network feature, and it is limited to public http(s) addresses.',
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(dialogContext).pop();
              showLicensePage(
                context: context,
                applicationName: 'Jidar',
                applicationVersion: kJidarVersion,
              );
            },
            child: const Text('Licences'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _showShortcuts(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Keyboard shortcuts'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: const [
            _ShortcutRow(keys: 'Ctrl+K', action: 'Quick open'),
            _ShortcutRow(keys: 'Ctrl+L', action: 'Lock the vault'),
            _ShortcutRow(keys: 'Enter', action: 'Confirm the open dialog'),
            _ShortcutRow(keys: 'Esc', action: 'Close the open dialog'),
          ],
        ),
        actions: [
          FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Done')),
        ],
      ),
    );
  }

  Future<void> _backupNow(BuildContext context) async {
    if (c.activity != null) return;
    final now = DateTime.now();
    final stamp = '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
    FileSaveLocation? location;
    try {
      location = await _withPicker(() => getSaveLocation(
            suggestedName: 'jidar-backup-$stamp.jbkp',
            acceptedTypeGroups: const [
              XTypeGroup(label: 'Jidar backup', extensions: ['jbkp']),
            ],
          ));
    } catch (e) {
      if (context.mounted) _toast(context, 'Could not open the save dialog: ${c.friendlyError(e)}');
      return;
    }
    if (location == null) return;
    try {
      final info = await c.createBackup(location.path);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Backup written: ${info.entryCount} entries (${formatBytes(info.bytes)}) → ${info.destination}',
            ),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Backup failed: ${c.friendlyError(e)}')));
      }
    }
  }

  Future<String?> _promptSecret(
    BuildContext context, {
    required String title,
    String label = 'Vault passphrase',
  }) async {
    final field = TextEditingController();
    bool recovery = false;
    final value = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text(title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const Key('secret-field'),
                controller: field,
                obscureText: !recovery,
                autofocus: true,
                maxLines: recovery ? 3 : 1,
                autocorrect: false,
                enableSuggestions: false,
                enableIMEPersonalizedLearning: false,
                spellCheckConfiguration: const SpellCheckConfiguration.disabled(),
                decoration: InputDecoration(
                  labelText: recovery ? '24-word recovery phrase' : label,
                ),
              ),
              CheckboxListTile(
                key: const Key('use-recovery-checkbox'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: recovery,
                onChanged: (v) => setState(() => recovery = v ?? false),
                title: const Text('Use recovery phrase instead'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
            FilledButton(
              key: const Key('secret-submit'),
              onPressed: () => Navigator.of(context).pop('${recovery ? 'r:' : 'p:'}${field.text}'),
              child: const Text('Continue'),
            ),
          ],
        ),
      ),
    );
    return value;
  }

  Future<XFile?> _pickBackup(BuildContext context) async {
    final injected = widget.backupPicker;
    if (injected != null) return injected();
    return _withPicker(() => openFile(
      confirmButtonText: 'Select backup',
      acceptedTypeGroups: const [
        XTypeGroup(label: 'Jidar backup', extensions: ['jbkp']),
      ],
    ));
  }

  Future<void> _verifyBackup(BuildContext context) async {
    if (c.activity != null) return;
    XFile? file;
    try {
      file = await _pickBackup(context);
    } catch (e) {
      if (context.mounted) _toast(context, 'Could not open the backup picker: ${c.friendlyError(e)}');
      return;
    }
    if (file == null || !context.mounted) return;
    final secret = await _promptSecret(context, title: 'Verify backup');
    if (secret == null) return;
    try {
      final summary = (secret.startsWith('r:'))
          ? await c.verifyBackupWithRecovery(file.path, secret.substring(2).trim())
          : await c.verifyBackup(file.path, secret.substring(2));
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Backup verified: ${summary.entryCount} entries, ${formatBytes(summary.backupBytes)}.',
            ),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Backup verification failed: ${c.friendlyError(e)}')),
        );
      }
    }
  }

  Future<void> _restoreBackup(BuildContext context) async {
    if (c.activity != null || !c.unlocked) return;
    XFile? file;
    try {
      file = await _pickBackup(context);
    } catch (e) {
      if (context.mounted) _toast(context, 'Could not open the restore picker: ${c.friendlyError(e)}');
      return;
    }
    if (file == null || !context.mounted) return;
    final secret = await _promptSecret(
      context,
      title: 'Restore backup',
      label: 'Passphrase from the backup',
    );
    if (secret == null || !context.mounted) return;
    final isRecovery = secret.startsWith('r:');
    final credential = isRecovery ? secret.substring(2).trim() : secret.substring(2);
    BackupSummary summary;
    try {
      summary = isRecovery
          ? await c.verifyBackupWithRecovery(file.path, credential)
          : await c.verifyBackup(file.path, credential);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Backup verification failed: ${c.friendlyError(e)}')),
        );
      }
      return;
    }
    if (!context.mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Replace the current vault?'),
        content: Text(
          'The verified backup (${summary.entryCount} entries) will replace your current vault. '
          'A safety copy of the current vault is kept first and stays encrypted; it can still be '
          'opened with your current passphrase.',
        ),
        actions: [
          TextButton(
            key: const Key('cancel-restore-backup'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('confirm-restore-backup'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Replace vault'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    try {
      if (isRecovery) {
        await c.restoreBackupInPlaceWithRecovery(file.path, credential);
      } else {
        await c.restoreBackupInPlace(file.path, credential);
      }
    } catch (e) {
      if (context.mounted && c.unlocked) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Restore failed: ${c.friendlyError(e)}')),
        );
      }
    }
  }

  Future<void> _changePassphrase(BuildContext context) async {
    final recovery = c.unlockedWithRecovery;
    final current = TextEditingController();
    final next = TextEditingController();
    final confirm = TextEditingController();
    String? validationError;
    var saving = false;
    await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) {
          void clearError() {
            if (validationError != null) setState(() => validationError = null);
          }

          Future<void> submit() async {
            if (saving) return;
            if (current.text.trim().isEmpty) {
              setState(() => validationError =
                  recovery ? 'Enter your recovery phrase.' : 'Enter your current passphrase.');
              return;
            }
            if (next.text.length < 8) {
              setState(() =>
                  validationError = 'New passphrase must be at least 8 characters.');
              return;
            }
            if (next.text != confirm.text) {
              setState(() => validationError = 'New passphrases must match.');
              return;
            }
            setState(() {
              saving = true;
              validationError = null;
            });
            final done = recovery
                ? await c.resetPassphraseWithRecovery(current.text, next.text)
                : await c.changePassphrase(current.text, next.text);
            if (!dialogContext.mounted) return;
            if (done) {
              Navigator.of(dialogContext).pop(true);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Passphrase changed.')),
                );
              }
            } else {
              setState(() {
                saving = false;
                validationError = c.error ?? 'Could not change passphrase.';
              });
            }
          }

          return AlertDialog(
            title: Text(recovery ? 'Set a new passphrase' : 'Change passphrase'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (recovery)
                  TextField(
                    controller: current,
                    maxLines: 3,
                    autocorrect: false,
                    enableSuggestions: false,
                    enableIMEPersonalizedLearning: false,
                    spellCheckConfiguration: const SpellCheckConfiguration.disabled(),
                    onChanged: (_) => clearError(),
                    decoration: const InputDecoration(labelText: 'Recovery phrase'),
                  )
                else
                  TextField(
                    controller: current,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    enableIMEPersonalizedLearning: false,
                    spellCheckConfiguration: const SpellCheckConfiguration.disabled(),
                    onChanged: (_) => clearError(),
                    decoration: const InputDecoration(labelText: 'Current passphrase'),
                  ),
                const SizedBox(height: 8),
                TextField(
                  controller: next,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  enableIMEPersonalizedLearning: false,
                  spellCheckConfiguration: const SpellCheckConfiguration.disabled(),
                  onChanged: (_) => clearError(),
                  decoration: const InputDecoration(labelText: 'New passphrase'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: confirm,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  enableIMEPersonalizedLearning: false,
                  spellCheckConfiguration: const SpellCheckConfiguration.disabled(),
                  onChanged: (_) => clearError(),
                  onSubmitted: (_) => submit(),
                  decoration: const InputDecoration(labelText: 'Confirm new passphrase'),
                ),
                if (validationError != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      validationError!,
                      key: const Key('passphrase-error'),
                      style: TextStyle(color: Theme.of(context).colorScheme.error),
                    ),
                  ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.of(dialogContext).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                key: const Key('passphrase-change-submit'),
                onPressed: saving ? null : submit,
                child: Text(saving ? 'Changing…' : 'Change'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _rotateRecovery(BuildContext context) async {
    final passphrase = TextEditingController();
    String? validationError;
    var saving = false;
    final phrase = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) {
          Future<void> submit() async {
            if (saving) return;
            if (passphrase.text.isEmpty) {
              setState(() => validationError = 'Enter your current passphrase.');
              return;
            }
            setState(() {
              saving = true;
              validationError = null;
            });
            final result = await c.rotateRecoveryPhrase(passphrase.text);
            if (!dialogContext.mounted) return;
            if (result != null) {
              Navigator.of(dialogContext).pop(result);
            } else {
              setState(() {
                saving = false;
                validationError = c.error ?? 'Could not replace the recovery phrase.';
              });
            }
          }

          return AlertDialog(
            title: const Text('Replace recovery phrase?'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'A new 24-word phrase replaces the current one. The old phrase stops working '
                  'immediately, so anything that only knows the old phrase will be locked out.',
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('rotate-passphrase-field'),
                  controller: passphrase,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  enableIMEPersonalizedLearning: false,
                  spellCheckConfiguration: const SpellCheckConfiguration.disabled(),
                  onChanged: (_) {
                    if (validationError != null) setState(() => validationError = null);
                  },
                  onSubmitted: (_) => submit(),
                  decoration: const InputDecoration(labelText: 'Current passphrase'),
                ),
                if (validationError != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      validationError!,
                      key: const Key('rotate-error'),
                      style: TextStyle(color: Theme.of(context).colorScheme.error),
                    ),
                  ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.of(dialogContext).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                key: const Key('rotate-confirm'),
                onPressed: saving ? null : submit,
                child: Text(saving ? 'Replacing…' : 'Replace phrase'),
              ),
            ],
          );
        },
      ),
    );
    if (phrase == null || !context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('New recovery phrase'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Write this down now. It is shown once and the previous phrase no longer works.',
            ),
            const SizedBox(height: 12),
            SelectableText(phrase),
          ],
        ),
        actions: [
          FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Done')),
        ],
      ),
    );
  }

  Future<String?> _promptText(
    BuildContext context, {
    required String title,
    String label = 'Name',
    String initial = '',
  }) async {
    final field = TextEditingController(text: initial);
    String? validationError;
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) {
          void submit() {
            if (field.text.trim().isEmpty) {
              setState(() => validationError = 'Enter a name.');
              return;
            }
            Navigator.of(dialogContext).pop(field.text);
          }

          return AlertDialog(
            title: Text(title),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  key: const Key('prompt-text-field'),
                  controller: field,
                  autofocus: true,
                  onChanged: (_) {
                    if (validationError != null) setState(() => validationError = null);
                  },
                  onSubmitted: (_) => submit(),
                  decoration: InputDecoration(labelText: label),
                ),
                if (validationError != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      validationError!,
                      key: const Key('prompt-error'),
                      style: TextStyle(color: Theme.of(context).colorScheme.error),
                    ),
                  ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(onPressed: submit, child: const Text('Save')),
            ],
          );
        },
      ),
    );
    return result;
  }
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({required this.controller, required this.onLock});

  final VaultController controller;
  final VoidCallback onLock;

  TextStyle? _headingStyle(ThemeData theme) => theme.textTheme.labelSmall?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: 0.8,
        color: theme.colorScheme.onSurfaceVariant,
      );

  Widget _sectionHeading(BuildContext context, String label) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
      child: Text(label, style: _headingStyle(theme)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = JidarTokens.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final c = controller;
    return Material(
      color: tokens.sidebar,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(right: BorderSide(color: tokens.sidebarBorder)),
        ),
        child: SizedBox(
          width: 268,
          child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  children: [
                    const JidarBrandMark(size: 34),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Jidar',
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.4,
                          fontSize: 18,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Lock vault',
                      icon: const Icon(Icons.lock_outline, size: 20),
                      onPressed: onLock,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Expanded(
                child: SingleChildScrollView(
                  padding: EdgeInsets.zero,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        key: const Key('default-storage-heading'),
                        padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
                        child: Row(
                          children: [
                            Icon(Icons.storage_outlined, size: 15, color: theme.colorScheme.primary),
                            const SizedBox(width: 6),
                            Text(
                              'Default Storage',
                              style: theme.textTheme.labelMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: theme.colorScheme.onSurface,
                              ),
                            ),
                          ],
                        ),
                      ),
                      _sectionHeading(context, 'GENERAL'),
                      _navItem(context, VaultSection.everything, Icons.inventory_2_outlined, 'Everything'),
                      _navItem(context, VaultSection.favourites, Icons.star_outline, 'Favourites'),
                      _sectionHeading(context, 'FILES'),
                      _navItem(context, VaultSection.files, Icons.folder_outlined, 'All files'),
                      _navItem(context, VaultSection.documentFiles, Icons.description_outlined, 'Documents'),
                      _navItem(context, VaultSection.photos, Icons.photo_library_outlined, 'Photos'),
                      _navItem(context, VaultSection.videos, Icons.video_library_outlined, 'Videos'),
                      _navItem(context, VaultSection.recent, Icons.history, 'Recent'),
                      _sectionHeading(context, 'VAULT DATA'),
                      _navItem(context, VaultSection.documents, Icons.badge_outlined, 'IDs & Cards'),
                      _navItem(context, VaultSection.secrets, Icons.key_outlined, 'Secrets'),
                      _navItem(context, VaultSection.notes, Icons.sticky_note_2_outlined, 'Notes'),
                      _navItem(context, VaultSection.links, Icons.link_outlined, 'Links'),
                      _sectionHeading(context, 'KEEP AN EYE ON'),
                      _navItem(context, VaultSection.expiring, Icons.event_outlined, 'Reminders'),
                      _navItem(context, VaultSection.deleted, Icons.delete_outline, 'Trash'),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(0, 8, 0, 2),
                        child: InkWell(
                          key: const Key('section-smart'),
                          onTap: () => c.selectSection(VaultSection.smart),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                            child: Row(
                              children: [
                                Expanded(child: Text('SMART FOLDERS', style: _headingStyle(theme))),
                                Icon(
                                  Icons.tune,
                                  size: 15,
                                  color: c.section == VaultSection.smart
                                      ? theme.colorScheme.primary
                                      : theme.colorScheme.onSurfaceVariant,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (c.smartFolders.isEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
                          child: Text(
                            'No smart folders yet',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        )
                      else
                        for (final folder in c.smartFolders)
                          ListTile(
                            key: Key('sidebar-smart-folder-${folder.name}'),
                            dense: true,
                            selected: c.section == VaultSection.smart &&
                                c.activeSmartFolderId == folder.id,
                            leading: const Icon(Icons.filter_alt_outlined, size: 19),
                            title: Text(folder.name, overflow: TextOverflow.ellipsis),
                            onTap: () async {
                              await c.selectSection(VaultSection.smart);
                              await c.openSmartFolder(folder.id);
                            },
                          ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 8, 0),
                        child: Row(
                          children: [
                            Expanded(child: Text('CUSTOM COLLECTIONS', style: _headingStyle(theme))),
                            IconButton(
                              key: const Key('new-collection-button'),
                              tooltip: 'New collection',
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(Icons.add, size: 18),
                              onPressed: () => _createCollection(context),
                            ),
                          ],
                        ),
                      ),
                      if (c.customCollections.isEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
                          child: Text(
                            'Create one to keep a group of items separate from Default Storage.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        )
                      else
                        Column(
                          key: const Key('collection-list'),
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final collection in c.customCollections)
                              ListTile(
                                key: Key('collection-${collection.name}'),
                                dense: true,
                                selected: c.section == VaultSection.collection &&
                                    c.currentCollection?.id == collection.id,
                                leading: CircleAvatar(
                                  radius: 14,
                                  backgroundColor: jidarColour(collection.colour),
                                  child: Icon(
                                    jidarIcon(collection.icon),
                                    size: 15,
                                    color: onJidarColour(jidarColour(collection.colour)),
                                  ),
                                ),
                                title: Text(collection.name, overflow: TextOverflow.ellipsis),
                                onTap: () => c.selectCollection(collection.id),
                                trailing: PopupMenuButton<String>(
                                  key: Key('collection-menu-${collection.name}'),
                                  tooltip: 'Collection actions',
                                  onSelected: (action) => _collectionAction(context, collection, action),
                                  itemBuilder: (_) => const [
                                    PopupMenuItem(value: 'rename', child: Text('Rename')),
                                    PopupMenuItem(value: 'recolour', child: Text('Recolour')),
                                    PopupMenuItem(value: 'move-up', child: Text('Move up')),
                                    PopupMenuItem(value: 'move-down', child: Text('Move down')),
                                    PopupMenuItem(value: 'delete', child: Text('Delete')),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      const SizedBox(height: 6),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: JidarCredit(
                            key: const Key('sidebar-credit'),
                            fontSize: 10.5,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Divider(height: 20, color: tokens.sidebarBorder),
              ),
              _navItem(context, VaultSection.search, Icons.search, 'Search'),
              _navItem(context, VaultSection.settings, Icons.settings_outlined, 'Settings'),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 1),
                child: ListTile(
                  key: const Key('quick-theme-toggle'),
                  dense: true,
                  visualDensity: VisualDensity.compact,
                  leading: Icon(isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined, size: 19),
                  title: Text(isDark ? 'Switch to light mode' : 'Switch to dark mode'),
                  onTap: () => controller.toggleAppearance(theme.brightness),
                ),
              ),
            ],
          ),
          ),
        ),
      ),
    );
  }

  Widget _navItem(BuildContext context, VaultSection section, IconData icon, String label) {
    final selected = controller.section == section;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: ListTile(
        key: Key('section-${section.name}'),
        dense: true,
        visualDensity: VisualDensity.compact,
        selected: selected,
        leading: Icon(icon, size: 19),
        title: Text(label),
        onTap: () => controller.selectSection(section),
      ),
    );
  }

  Future<void> _collectionAction(
    BuildContext context,
    VaultCollection collection,
    String action,
  ) async {
    switch (action) {
      case 'rename':
        await _renameCollection(context, collection);
        break;
      case 'recolour':
        await _recolourCollection(context, collection);
        break;
      case 'move-up':
        await controller.moveCollection(collection.id, -1);
        break;
      case 'move-down':
        await controller.moveCollection(collection.id, 1);
        break;
      case 'delete':
        await _deleteCollection(context, collection);
        break;
    }
  }

  Future<void> _createCollection(BuildContext context) async {
    final nameController = TextEditingController();
    String icon = 'shield';
    String colour = jidarColours.first;
    String? validationError;
    final created = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) {
          void submit() {
            if (nameController.text.trim().isEmpty) {
              setState(() => validationError = 'Enter a collection name.');
              return;
            }
            Navigator.of(dialogContext).pop(true);
          }

          return AlertDialog(
            title: const Text('New collection'),
            content: SizedBox(
              width: 360,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    key: const Key('collection-name-field'),
                    controller: nameController,
                    autofocus: true,
                    onChanged: (_) {
                      if (validationError != null) setState(() => validationError = null);
                    },
                    onSubmitted: (_) => submit(),
                    decoration: const InputDecoration(labelText: 'Name'),
                  ),
                  if (validationError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        validationError!,
                        key: const Key('collection-error'),
                        style: TextStyle(color: Theme.of(context).colorScheme.error),
                      ),
                    ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final n in jidarIconNames)
                        ChoiceChip(
                          key: Key('create-icon-$n'),
                          label: Icon(jidarIcon(n), size: 18),
                          selected: icon == n,
                          showCheckmark: false,
                          onSelected: (_) => setState(() => icon = n),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final palette in jidarColours)
                        GestureDetector(
                          key: Key('create-colour-$palette'),
                          onTap: () => setState(() => colour = palette),
                          child: CircleAvatar(
                            radius: 14,
                            backgroundColor: jidarColour(palette),
                            child: colour == palette
                                ? Icon(Icons.check, size: 14, color: onJidarColour(jidarColour(palette)))
                                : null,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                key: const Key('collection-save'),
                onPressed: submit,
                child: const Text('Create'),
              ),
            ],
          );
        },
      ),
    );
    if (created != true || nameController.text.trim().isEmpty) return;
    try {
      await controller.createCollection(nameController.text.trim(), icon, colour);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(controller.friendlyError(e))),
        );
      }
    }
  }

  Future<void> _renameCollection(BuildContext context, VaultCollection collection) async {
    final field = TextEditingController(text: collection.name);
    String? validationError;
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) {
          void submit() {
            if (field.text.trim().isEmpty) {
              setState(() => validationError = 'Enter a collection name.');
              return;
            }
            Navigator.of(dialogContext).pop(field.text);
          }

          return AlertDialog(
            title: const Text('Rename collection'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  key: const Key('rename-collection-field'),
                  controller: field,
                  autofocus: true,
                  onChanged: (_) {
                    if (validationError != null) setState(() => validationError = null);
                  },
                  onSubmitted: (_) => submit(),
                  decoration: const InputDecoration(labelText: 'Name'),
                ),
                if (validationError != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      validationError!,
                      key: const Key('rename-collection-error'),
                      style: TextStyle(color: Theme.of(context).colorScheme.error),
                    ),
                  ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                key: const Key('rename-collection-save'),
                onPressed: submit,
                child: const Text('Save'),
              ),
            ],
          );
        },
      ),
    );
    if (name == null || name.trim().isEmpty) return;
    try {
      await controller.renameCollection(collection.id, name.trim());
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(controller.friendlyError(e))),
        );
      }
    }
  }

  Future<void> _recolourCollection(BuildContext context, VaultCollection collection) async {
    String icon = collection.icon;
    String colour = collection.colour;
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text('Recolour ${collection.name}'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final n in jidarIconNames)
                      ChoiceChip(
                        key: Key('recolour-icon-$n'),
                        label: Icon(jidarIcon(n), size: 18),
                        selected: icon == n,
                        showCheckmark: false,
                        onSelected: (_) => setState(() => icon = n),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final c in jidarColours)
                      GestureDetector(
                        key: Key('recolour-colour-$c'),
                        onTap: () => setState(() => colour = c),
                        child: CircleAvatar(
                          radius: 14,
                          backgroundColor: jidarColour(c),
                          child: colour == c
                              ? Icon(Icons.check, size: 14, color: onJidarColour(jidarColour(c)))
                              : null,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
            FilledButton(
              key: const Key('recolour-save'),
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (saved == true) {
      await controller.recolourCollection(collection.id, icon, colour);
    }
  }

  Future<void> _deleteCollection(BuildContext context, VaultCollection collection) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('delete-collection-dialog'),
        title: Text('Delete “${collection.name}”?'),
        content: Text(
          'This permanently deletes “${collection.name}” and every item inside it. '
          'Items in Default Storage are not affected. This cannot be undone.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
          FilledButton(
            key: const Key('collection-delete-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await controller.deleteCollection(collection.id);
    }
  }
}

class _NoteEditor extends StatefulWidget {
  const _NoteEditor({required this.controller, required this.note});

  final VaultController controller;
  final VaultNote note;

  @override
  State<_NoteEditor> createState() => _NoteEditorState();
}

class _NoteEditorState extends State<_NoteEditor> {
  late final TextEditingController _title;
  late final TextEditingController _body;
  Timer? _debounce;
  Future<bool>? _saveFuture;
  bool _dirty = false;
  bool _saveAgain = false;
  String? _saveError;
  bool _preview = false;
  late Set<String> _attached;

  @override
  void initState() {
    super.initState();
    _title = TextEditingController(text: widget.note.title);
    _body = TextEditingController(text: widget.note.body);
    _attached = widget.controller.tagsForNote(widget.note.id);
    _title.addListener(_scheduleSave);
    _body.addListener(_scheduleSave);
  }

  void _reportError(Object e) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(widget.controller.friendlyError(e))),
    );
  }

  Future<void> _toggleTag(String tagId) async {
    try {
      await widget.controller.toggleNoteTag(widget.note.id, tagId);
      if (mounted) setState(() => _attached = widget.controller.tagsForNote(widget.note.id));
    } catch (e) {
      _reportError(e);
    }
  }

  Future<void> _newTag() async {
    final field = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('New tag'),
        content: TextField(
          key: const Key('note-new-tag-field'),
          controller: field,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Tag name'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(field.text),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    if (name == null || name.trim().isEmpty) return;
    final controller = widget.controller;
    final colour = jidarColours[controller.tags.length % jidarColours.length];
    try {
      await controller.createTag(name.trim(), colour);
      final created = controller.tags.where((t) => t.name == name.trim()).lastOrNull;
      if (created != null) await _toggleTag(created.id);
    } catch (e) {
      _reportError(e);
    }
  }

  void _scheduleSave() {
    _dirty = true;
    _saveError = null;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 700), () {
      _debounce = null;
      _save();
    });
  }

  void _wrapSelection(String before, String after) {
    final text = _body.text;
    final selection = _body.selection;
    if (!selection.isValid) {
      _body.value = TextEditingValue(
        text: text + before + after,
        selection: TextSelection.collapsed(offset: text.length + before.length),
      );
      return;
    }
    final selected = text.substring(selection.start, selection.end);
    final updated = text.replaceRange(selection.start, selection.end, '$before$selected$after');
    _body.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(
        offset: selection.start + before.length + selected.length + after.length,
      ),
    );
  }

  void _prefixLine(String prefix) {
    final text = _body.text;
    final selection = _body.selection;
    final pos = selection.isValid ? selection.start : text.length;
    final lineStart = text.lastIndexOf('\n', pos > 0 ? pos - 1 : 0) + 1;
    final updated = text.replaceRange(lineStart, lineStart, prefix);
    _body.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(offset: pos + prefix.length),
    );
  }

  Future<bool> _save() {
    _debounce?.cancel();
    _debounce = null;
    final inFlight = _saveFuture;
    if (inFlight != null) {
      _saveAgain = true;
      return inFlight;
    }
    if (!_dirty) return Future.value(true);
    final future = _performSave();
    _saveFuture = future;
    future.whenComplete(() {
      if (identical(_saveFuture, future)) _saveFuture = null;
    });
    return future;
  }

  Future<bool> _performSave() async {
    var ok = true;
    do {
      _saveAgain = false;
      if (!_dirty) continue;
      _dirty = false;
      final title = _title.text;
      final body = _body.text;
      try {
        await widget.controller.updateNote(widget.note.id, title, body);
        _saveError = null;
      } catch (e) {
        _dirty = true;
        _saveError = widget.controller.friendlyError(e);
        ok = false;
        break;
      }
    } while (_dirty || _saveAgain);
    if (mounted) setState(() {});
    return ok;
  }

  @override
  void dispose() {
    _debounce?.cancel();
    if (_dirty && _saveFuture == null) {
      final title = _title.text;
      final body = _body.text;
      _dirty = false;
      unawaited(
        widget.controller.updateNote(widget.note.id, title, body).catchError((Object _) {}),
      );
    }
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640, maxHeight: 560),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              TextField(
                key: const Key('note-title'),
                controller: _title,
                decoration: const InputDecoration(hintText: 'Title'),
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final tag in widget.controller.tags)
                      FilterChip(
                        key: Key('note-tag-${tag.name}'),
                        label: Text(tag.name),
                        selected: _attached.contains(tag.id),
                        onSelected: (_) => _toggleTag(tag.id),
                      ),
                    ActionChip(
                      key: const Key('note-new-tag'),
                      avatar: const Icon(Icons.add, size: 16),
                      label: const Text('Tag'),
                      onPressed: _newTag,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  IconButton(
                    key: const Key('note-format-bold'),
                    tooltip: 'Bold',
                    icon: const Icon(Icons.format_bold),
                    onPressed: () => _wrapSelection('**', '**'),
                  ),
                  IconButton(
                    key: const Key('note-format-italic'),
                    tooltip: 'Italic',
                    icon: const Icon(Icons.format_italic),
                    onPressed: () => _wrapSelection('_', '_'),
                  ),
                  IconButton(
                    key: const Key('note-format-heading'),
                    tooltip: 'Heading',
                    icon: const Icon(Icons.title),
                    onPressed: () => _prefixLine('## '),
                  ),
                  IconButton(
                    key: const Key('note-format-bullet'),
                    tooltip: 'Bullet list',
                    icon: const Icon(Icons.format_list_bulleted),
                    onPressed: () => _prefixLine('- '),
                  ),
                  IconButton(
                    key: const Key('note-format-code'),
                    tooltip: 'Inline code',
                    icon: const Icon(Icons.code),
                    onPressed: () => _wrapSelection('`', '`'),
                  ),
                  const Spacer(),
                  TextButton.icon(
                    key: const Key('note-preview-toggle'),
                    onPressed: () => setState(() => _preview = !_preview),
                    icon: Icon(_preview ? Icons.edit_outlined : Icons.visibility_outlined),
                    label: Text(_preview ? 'Edit' : 'Preview'),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Expanded(
                child: _preview
                    ? Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.surfaceContainerLow,
                          border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
                          borderRadius: BorderRadius.circular(jidarRadiusMd),
                        ),
                        child: SingleChildScrollView(child: buildMarkdown(context, _body.text)),
                      )
                    : TextField(
                        key: const Key('note-body'),
                        controller: _body,
                        maxLines: null,
                        expands: true,
                        textAlignVertical: TextAlignVertical.top,
                        decoration: const InputDecoration(hintText: 'Write your note… Markdown is supported.'),
                      ),
              ),
              const SizedBox(height: 12),
              if (_saveError != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      _saveError!,
                      key: const Key('note-save-error'),
                      style: TextStyle(color: Theme.of(context).colorScheme.error),
                    ),
                  ),
                ),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () async {
                      final saved = await _save();
                      if (mounted && saved && context.mounted) {
                        Navigator.of(context).pop();
                      }
                    },
                    child: const Text('Close'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReminderLinkOption {
  const _ReminderLinkOption(this.type, this.id, this.label);

  final String type;
  final String id;
  final String label;

  String get value => '$type:$id';
}

class _ReminderDraft {
  const _ReminderDraft({
    required this.title,
    required this.note,
    required this.remindAt,
    required this.itemType,
    required this.itemId,
  });

  final String title;
  final String note;
  final int remindAt;
  final String itemType;
  final String itemId;
}

const _reminderMonths = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String _reminderDateText(DateTime when) =>
    '${when.day} ${_reminderMonths[when.month - 1]} ${when.year}';

String _reminderTimeText(DateTime when) =>
    '${when.hour.toString().padLeft(2, '0')}:${when.minute.toString().padLeft(2, '0')}';

String _reminderWhenLabel(DateTime when) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(when.year, when.month, when.day);
  final delta = day.difference(today).inDays;
  final time = _reminderTimeText(when);
  if (delta == 0) return 'Today · $time';
  if (delta == 1) return 'Tomorrow · $time';
  if (delta == -1) return 'Yesterday · $time';
  return '${_reminderDateText(when)} · $time';
}

class _ReminderDialog extends StatefulWidget {
  const _ReminderDialog({
    required this.existing,
    required this.linkOptions,
    required this.onSave,
  });

  final VaultReminder? existing;
  final List<_ReminderLinkOption> linkOptions;
  final Future<String?> Function(_ReminderDraft draft) onSave;

  @override
  State<_ReminderDialog> createState() => _ReminderDialogState();
}

class _ReminderDialogState extends State<_ReminderDialog> {
  late final TextEditingController _title;
  late final TextEditingController _note;
  late DateTime _when;
  late String _linkValue;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _title = TextEditingController(text: existing?.title ?? '');
    _note = TextEditingController(text: existing?.note ?? '');
    if (existing != null) {
      _when = existing.remindAtDate;
    } else {
      final rounded = DateTime.now().add(const Duration(minutes: 5));
      _when = DateTime(
        rounded.year,
        rounded.month,
        rounded.day,
        rounded.hour,
        rounded.minute - (rounded.minute % 5),
      );
    }
    _linkValue = existing != null && existing.hasLinkedItem
        ? '${existing.itemType}:${existing.itemId}'
        : '';
  }

  @override
  void dispose() {
    _title.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _when,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      helpText: 'Remind me on',
    );
    if (picked == null || !mounted) return;
    setState(() {
      _when = DateTime(picked.year, picked.month, picked.day, _when.hour, _when.minute);
    });
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_when),
      helpText: 'Remind me at',
    );
    if (picked == null || !mounted) return;
    setState(() {
      _when = DateTime(_when.year, _when.month, _when.day, picked.hour, picked.minute);
    });
  }

  Future<void> _submit() async {
    if (_saving) return;
    final title = _title.text.trim();
    if (title.isEmpty) {
      setState(() => _error = 'Give the reminder a title.');
      return;
    }
    final value = _linkValue;
    var itemType = '';
    var itemId = '';
    if (value.isNotEmpty) {
      final index = value.indexOf(':');
      if (index > 0) {
        itemType = value.substring(0, index);
        itemId = value.substring(index + 1);
      }
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final error = await widget.onSave(_ReminderDraft(
      title: title,
      note: _note.text.trim(),
      remindAt: _when.millisecondsSinceEpoch ~/ 1000,
      itemType: itemType,
      itemId: itemId,
    ));
    if (!mounted) return;
    if (error != null) {
      setState(() {
        _saving = false;
        _error = error;
      });
      return;
    }
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final options = List<_ReminderLinkOption>.from(widget.linkOptions);
    if (_linkValue.isNotEmpty && !options.any((option) => option.value == _linkValue)) {
      final index = _linkValue.indexOf(':');
      final type = index > 0 ? _linkValue.substring(0, index) : '';
      final id = index > 0 ? _linkValue.substring(index + 1) : '';
      options.insert(
        0,
        _ReminderLinkOption(type, id, '${itemTypeLabel(type)} · linked item unavailable'),
      );
    }
    return AlertDialog(
      title: Text(widget.existing == null ? 'New reminder' : 'Edit reminder'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                key: const Key('reminder-title'),
                controller: _title,
                autofocus: widget.existing == null,
                textCapitalization: TextCapitalization.sentences,
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
                onSubmitted: (_) {
                  _submit();
                },
                decoration: const InputDecoration(
                  labelText: 'What is it about?',
                  hintText: 'e.g. Renew passport',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                key: const Key('reminder-note'),
                controller: _note,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Note (optional)',
                  hintText: 'Anything you want to remember',
                ),
              ),
              const SizedBox(height: 16),
              Text('When should Jidar remind you?', style: theme.textTheme.titleSmall),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    key: const Key('reminder-date'),
                    onPressed: _pickDate,
                    icon: const Icon(Icons.calendar_today_outlined, size: 17),
                    label: Text(_reminderDateText(_when)),
                  ),
                  OutlinedButton.icon(
                    key: const Key('reminder-time'),
                    onPressed: _pickTime,
                    icon: const Icon(Icons.schedule_outlined, size: 17),
                    label: Text(_reminderTimeText(_when)),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                key: const Key('reminder-item-link'),
                initialValue: _linkValue,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Link to an item (optional)'),
                items: [
                  const DropdownMenuItem(value: '', child: Text('No linked item')),
                  for (final option in options)
                    DropdownMenuItem(
                      value: option.value,
                      child: Text(option.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (value) => setState(() => _linkValue = value ?? ''),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    _error!,
                    key: const Key('reminder-error'),
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('reminder-save'),
          onPressed: _saving ? null : _submit,
          child: Text(
            _saving
                ? 'Saving…'
                : (widget.existing == null ? 'Save reminder' : 'Save changes'),
          ),
        ),
      ],
    );
  }
}

class _PageHeader extends StatelessWidget {
  const _PageHeader({required this.title, this.subtitle, this.actions = const []});

  final String title;
  final String? subtitle;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.textTheme.headlineSmall),
        if (subtitle != null) ...[
          const SizedBox(height: 4),
          Text(
            subtitle!,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (actions.isEmpty) return heading;
          if (constraints.maxWidth < 560) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                heading,
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: actions,
                ),
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(child: heading),
              for (final action in actions) action,
            ],
          );
        },
      ),
    );
  }
}

class _IconBadge extends StatelessWidget {
  const _IconBadge({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final tokens = JidarTokens.of(context);
    const size = 38.0;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: tokens.badgeBackground,
        borderRadius: BorderRadius.circular(jidarRadiusMd - 2),
        border: Border.all(color: tokens.cardBorder),
      ),
      alignment: Alignment.center,
      child: Icon(icon, size: size * 0.52, color: tokens.badgeForeground),
    );
  }
}

class _HoverCard extends StatefulWidget {
  const _HoverCard({super.key, required this.child, this.onTap});

  final Widget child;
  final VoidCallback? onTap;

  @override
  State<_HoverCard> createState() => _HoverCardState();
}

class _HoverCardState extends State<_HoverCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = JidarTokens.of(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Card(
        margin: EdgeInsets.zero,
        elevation: _hovered ? 4 : 1,
        shadowColor: tokens.cardShadow,
        surfaceTintColor: jidarTransparent,
        color: _hovered ? tokens.hoverSurface : tokens.card,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(jidarRadiusLg),
          side: BorderSide(color: _hovered ? tokens.cardHoverBorder : tokens.cardBorder),
        ),
        child: InkWell(
          onTap: widget.onTap,
          child: widget.child,
        ),
      ),
    );
  }
}

class _DropdownPill extends StatelessWidget {
  const _DropdownPill({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = JidarTokens.of(context);
    return Container(
      height: 38,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: tokens.card,
        borderRadius: BorderRadius.circular(jidarRadiusMd),
        border: Border.all(color: tokens.cardBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [child],
      ),
    );
  }
}

class _SettingsGroup extends StatelessWidget {
  const _SettingsGroup({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = JidarTokens.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text(
              title,
              style: theme.textTheme.labelLarge?.copyWith(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.8,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Material(
            color: tokens.card,
            elevation: 1,
            shadowColor: tokens.cardShadow,
            surfaceTintColor: jidarTransparent,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(jidarRadiusLg),
              side: BorderSide(color: tokens.cardBorder),
            ),
            child: Column(children: children),
          ),
        ],
      ),
    );
  }
}

Widget _mutedText(ThemeData theme, String text, {int? maxLines}) {
  return Text(
    text,
    maxLines: maxLines,
    overflow: maxLines == null ? null : TextOverflow.ellipsis,
    style: theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    ),
  );
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.icon, required this.title, required this.hint});

  final IconData icon;
  final String title;
  final String hint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = JidarTokens.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final content = Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: tokens.badgeBackground,
                shape: BoxShape.circle,
                border: Border.all(color: tokens.cardBorder),
              ),
              alignment: Alignment.center,
              child: Icon(icon, size: 28, color: tokens.badgeForeground),
            ),
            const SizedBox(height: 14),
            Text(title, style: theme.textTheme.titleMedium, textAlign: TextAlign.center),
            if (hint.isNotEmpty) ...[
              const SizedBox(height: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Text(
                  hint,
                  style: theme.textTheme.bodyMedium?.copyWith(color: muted),
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          ],
        ),
      ),
    );
    if (CoffeeAmbientBackdrop.isProvided(context)) return content;
    return CoffeeAmbientBackdrop(
      richness: CoffeeAmbientRichness.subtle,
      child: content,
    );
  }
}

class _ActivityBanner extends StatelessWidget {
  const _ActivityBanner({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = JidarTokens.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.secondaryContainer,
        border: Border(bottom: BorderSide(color: tokens.sidebarBorder)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        child: Row(
          children: [
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSecondaryContainer,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ShortcutRow extends StatelessWidget {
  const _ShortcutRow({required this.keys, required this.action});

  final String keys;
  final String action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = JidarTokens.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
            decoration: BoxDecoration(
              color: tokens.keycapBackground,
              borderRadius: BorderRadius.circular(jidarRadiusSm),
              border: Border.all(color: tokens.keycapBorder),
            ),
            child: Text(
              keys,
              style: theme.textTheme.labelMedium?.copyWith(
                fontFamily: 'monospace',
                fontWeight: FontWeight.w600,
                color: theme.colorScheme.onSurface,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(action, style: theme.textTheme.bodyMedium)),
        ],
      ),
    );
  }
}


