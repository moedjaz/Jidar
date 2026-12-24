import 'dart:async';
import 'dart:typed_data';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../state/vault_controller.dart';
import '../theme.dart';

class VaultShell extends StatefulWidget {
  const VaultShell({super.key, required this.controller});

  final VaultController controller;

  @override
  State<VaultShell> createState() => _VaultShellState();
}

class _VaultShellState extends State<VaultShell> {
  String _folderFilter = '';
  bool _dragging = false;

  VaultController get c => widget.controller;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        return Scaffold(
          body: Row(
            children: [
              _Sidebar(controller: c, onLock: () => c.lock()),
              const VerticalDivider(width: 1),
              Expanded(
                child: _dragging
                    ? Container(
                        color: Theme.of(context).colorScheme.primaryContainer,
                        alignment: Alignment.center,
                        child: const Text('Drop files to import them into this collection'),
                      )
                    : _sectionContent(context),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _sectionContent(BuildContext context) {
    switch (c.section) {
      case VaultSection.files:
        return _filesPage(context);
      case VaultSection.notes:
        return _notesPage(context);
      case VaultSection.favourites:
        return _favouritesPage(context);
      case VaultSection.deleted:
        return _deletedPage(context);
      case VaultSection.search:
        return _searchPage(context);
      case VaultSection.settings:
        return _settingsPage(context);
    }
  }

  // ---------------------------------------------------------------- files

  Widget _filesPage(BuildContext context) {
    final theme = Theme.of(context);
    final collection = c.currentCollection;
    if (collection == null) {
      return const Center(child: Text('Create a collection to start adding files.'));
    }
    final files = _folderFilter.isEmpty
        ? c.files
        : c.files.where((f) => f.folderId == _folderFilter).toList();

    return DropTarget(
      onDragEntered: (_) => setState(() => _dragging = true),
      onDragExited: (_) => setState(() => _dragging = false),
      onDragDone: (detail) async {
        setState(() => _dragging = false);
        for (final file in detail.files) {
          final bytes = await file.readAsBytes();
          await c.importFile(file.name, _mimeFor(file.name), bytes);
        }
      },
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(collection.name, style: theme.textTheme.headlineSmall)),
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
                  onPressed: () => _importFiles(context),
                  icon: const Icon(Icons.upload_file),
                  label: const Text('Import'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('All'),
                  selected: _folderFilter.isEmpty,
                  onSelected: (_) => setState(() => _folderFilter = ''),
                ),
                for (final folder in c.folders)
                  ChoiceChip(
                    label: Text(folder.name),
                    selected: _folderFilter == folder.id,
                    onSelected: (_) => setState(() => _folderFilter = folder.id),
                  ),
                ActionChip(
                  avatar: const Icon(Icons.create_new_folder_outlined, size: 18),
                  label: const Text('New folder'),
                  onPressed: () => _createFolder(context),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Expanded(
              child: files.isEmpty
                  ? Center(
                      child: Text(
                        'No files yet — import or drag and drop files onto this window.',
                        style: theme.textTheme.bodyMedium,
                      ),
                    )
                  : c.viewMode == ItemViewMode.list
                      ? ListView.separated(
                          itemCount: files.length,
                          separatorBuilder: (_, _) => const Divider(height: 1),
                          itemBuilder: (context, i) => _fileTile(context, files[i]),
                        )
                      : GridView.builder(
                          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 220,
                            mainAxisExtent: 150,
                            crossAxisSpacing: 12,
                            mainAxisSpacing: 12,
                          ),
                          itemCount: files.length,
                          itemBuilder: (context, i) => _fileCard(context, files[i]),
                        ),
            ),
          ],
        ),
      ),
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
      default:
        return 'application/octet-stream';
    }
  }

  Future<void> _importFiles(BuildContext context) async {
    final picked = await openFiles(acceptedTypeGroups: const [
      XTypeGroup(label: 'All files'),
    ]);
    for (final file in picked) {
      final bytes = await file.readAsBytes();
      await c.importFile(file.name, _mimeFor(file.name), bytes);
    }
  }

  Future<void> _createFolder(BuildContext context) async {
    final name = await _promptText(context, title: 'New folder', label: 'Folder name');
    if (name == null || name.trim().isEmpty) return;
    await c.createFolder(name.trim());
  }

  Widget _fileTile(BuildContext context, VaultFile file) {
    return ListTile(
      leading: Icon(_iconFor(file)),
      title: Text(file.name),
      subtitle: Text('${formatBytes(file.sizeBytes)} · ${_dateLabel(file.updatedAt)}'),
      onTap: () => _previewFile(context, file),
      trailing: PopupMenuButton<String>(
        onSelected: (action) => _fileAction(context, file, action),
        itemBuilder: (_) => const [
          PopupMenuItem(value: 'preview', child: Text('Preview')),
          PopupMenuItem(value: 'rename', child: Text('Rename')),
          PopupMenuItem(value: 'export', child: Text('Export')),
          PopupMenuItem(value: 'favourite', child: Text('Toggle favourite')),
          PopupMenuItem(value: 'delete', child: Text('Delete')),
        ],
      ),
    );
  }

  Widget _fileCard(BuildContext context, VaultFile file) {
    return Card(
      child: InkWell(
        onTap: () => _previewFile(context, file),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(_iconFor(file), size: 32),
              const Spacer(),
              Text(file.name, maxLines: 2, overflow: TextOverflow.ellipsis),
              Text(formatBytes(file.sizeBytes), style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
      ),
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
        if (name != null && name.trim().isNotEmpty) await c.renameFile(file.id, name.trim());
        break;
      case 'export':
        final location = await getSaveLocation(suggestedName: file.name);
        if (location != null) await c.exportFile(file.id, location.path);
        break;
      case 'favourite':
        await c.toggleFavourite('file', file.id);
        break;
      case 'delete':
        await c.deleteFile(file.id);
        break;
    }
  }

  Future<void> _previewFile(BuildContext context, VaultFile file) async {
    try {
      final bytes = await c.readFile(file.id);
      if (!context.mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => Dialog(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720, maxHeight: 640),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: Text(file.name, style: Theme.of(context).textTheme.titleMedium)),
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Expanded(child: _previewBody(context, file, bytes)),
                ],
              ),
            ),
          ),
        ),
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Preview failed: $e')));
      }
    }
  }

  Widget _previewBody(BuildContext context, VaultFile file, Uint8List bytes) {
    if (file.mimeType.startsWith('image/')) {
      return Center(child: Image.memory(bytes, fit: BoxFit.contain));
    }
    if (file.mimeType.startsWith('text/')) {
      final text = String.fromCharCodes(bytes);
      return SingleChildScrollView(child: SelectableText(text));
    }
    if (file.mimeType == 'application/pdf') {
      return const Center(
        child: Text('PDF preview is not available in this build. Export the file to view it.'),
      );
    }
    return Center(child: Text('No preview available (${formatBytes(bytes.length)}).'));
  }

  // ---------------------------------------------------------------- notes

  Widget _notesPage(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text('Notes', style: theme.textTheme.headlineSmall)),
              FilledButton.icon(
                key: const Key('new-note-button'),
                onPressed: () => c.createNote(),
                icon: const Icon(Icons.add),
                label: const Text('New note'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: c.notes.isEmpty
                ? Center(child: Text('No notes yet.', style: theme.textTheme.bodyMedium))
                : ListView.separated(
                    itemCount: c.notes.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      final note = c.notes[i];
                      return ListTile(
                        leading: const Icon(Icons.sticky_note_2_outlined),
                        title: Text(note.title.isEmpty ? 'Untitled note' : note.title),
                        subtitle: Text(
                          note.body,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: () => _editNote(context, note),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: 'Toggle favourite',
                              icon: const Icon(Icons.star_outline),
                              onPressed: () => c.toggleFavourite('note', note.id),
                            ),
                            IconButton(
                              tooltip: 'Delete',
                              icon: const Icon(Icons.delete_outline),
                              onPressed: () => c.deleteNote(note.id),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Future<void> _editNote(BuildContext context, VaultNote note) async {
    await showDialog<void>(
      context: context,
      builder: (context) => _NoteEditor(controller: c, note: note),
    );
  }

  // ------------------------------------------------------ favourites/deleted

  Widget _favouritesPage(BuildContext context) {
    final theme = Theme.of(context);
    final titles = <String, String>{
      for (final f in c.files) 'file:${f.id}': f.name,
      for (final n in c.notes) 'note:${n.id}': n.title,
    };
    final entries = c.favourites
        .where((f) => titles.containsKey('${f.itemType}:${f.itemId}'))
        .toList();
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Favourites', style: theme.textTheme.headlineSmall),
          const SizedBox(height: 12),
          Expanded(
            child: entries.isEmpty
                ? Center(child: Text('Nothing favourited yet.', style: theme.textTheme.bodyMedium))
                : ListView(
                    children: [
                      for (final f in entries)
                        ListTile(
                          leading: Icon(f.itemType == 'file'
                              ? Icons.insert_drive_file_outlined
                              : Icons.sticky_note_2_outlined),
                          title: Text(titles['${f.itemType}:${f.itemId}']!),
                          trailing: IconButton(
                            icon: const Icon(Icons.star),
                            onPressed: () => c.toggleFavourite(f.itemType, f.itemId),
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
    final isEmpty = c.deletedFiles.isEmpty && c.deletedNotes.isEmpty;
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Recently deleted', style: theme.textTheme.headlineSmall),
          const SizedBox(height: 12),
          Expanded(
            child: isEmpty
                ? Center(child: Text('Recently deleted is empty.', style: theme.textTheme.bodyMedium))
                : ListView(
                    children: [
                      for (final file in c.deletedFiles)
                        ListTile(
                          leading: const Icon(Icons.insert_drive_file_outlined),
                          title: Text(file.name),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              TextButton(
                                onPressed: () => c.restoreFile(file.id),
                                child: const Text('Restore'),
                              ),
                              IconButton(
                                tooltip: 'Delete forever',
                                icon: const Icon(Icons.delete_forever_outlined),
                                onPressed: () => c.purgeFile(file.id),
                              ),
                            ],
                          ),
                        ),
                      for (final note in c.deletedNotes)
                        ListTile(
                          leading: const Icon(Icons.sticky_note_2_outlined),
                          title: Text(note.title),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              TextButton(
                                onPressed: () => c.restoreNote(note.id),
                                child: const Text('Restore'),
                              ),
                              IconButton(
                                tooltip: 'Delete forever',
                                icon: const Icon(Icons.delete_forever_outlined),
                                onPressed: () => c.purgeNote(note.id),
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

  Widget _searchPage(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Search', style: theme.textTheme.headlineSmall),
          const SizedBox(height: 12),
          TextField(
            key: const Key('search-field'),
            autofocus: true,
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search this collection'),
            onChanged: c.runSearch,
          ),
          const SizedBox(height: 16),
          Expanded(
            child: c.searchHits.isEmpty
                ? Center(child: Text('Type to search notes and file names.', style: theme.textTheme.bodyMedium))
                : ListView(
                    children: [
                      for (final hit in c.searchHits)
                        ListTile(
                          leading: Icon(
                            hit.itemType == 'file'
                                ? Icons.insert_drive_file_outlined
                                : Icons.sticky_note_2_outlined,
                          ),
                          title: Text(hit.title),
                          subtitle: Text(hit.itemType),
                          onTap: () {
                            if (hit.itemType == 'file') {
                              final file = c.files.where((f) => f.id == hit.itemId).firstOrNull;
                              if (file != null) _previewFile(context, file);
                            } else {
                              final note = c.notes.where((n) => n.id == hit.itemId).firstOrNull;
                              if (note != null) _editNote(context, note);
                            }
                          },
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  // -------------------------------------------------------------- settings

  Widget _settingsPage(BuildContext context) {
    final theme = Theme.of(context);
    final usage = c.usage;
    return Padding(
      padding: const EdgeInsets.all(24),
      child: ListView(
        children: [
          Text('Settings', style: theme.textTheme.headlineSmall),
          const SizedBox(height: 16),
          if (usage != null)
            Card(
              child: ListTile(
                leading: const Icon(Icons.cloud_outlined),
                title: Text('${formatBytes(usage.usedBytes)} stored in this collection'),
                subtitle: Text('${usage.fileCount} files · ${usage.noteCount} notes'),
              ),
            ),
          const SizedBox(height: 8),
          ListTile(
            leading: const Icon(Icons.lock_outline),
            title: const Text('Lock now'),
            onTap: () => c.lock(),
          ),
          ListTile(
            leading: const Icon(Icons.password_outlined),
            title: const Text('Change passphrase'),
            onTap: () => _changePassphrase(context),
          ),
          const SizedBox(height: 12),
          Text('Appearance', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          SegmentedButton<ThemeMode>(
            segments: const [
              ButtonSegment(value: ThemeMode.system, label: Text('System'), icon: Icon(Icons.brightness_auto)),
              ButtonSegment(value: ThemeMode.light, label: Text('Light'), icon: Icon(Icons.light_mode)),
              ButtonSegment(value: ThemeMode.dark, label: Text('Dark'), icon: Icon(Icons.dark_mode)),
            ],
            selected: {c.appearance},
            onSelectionChanged: (set) => c.setAppearance(set.first),
          ),
          const SizedBox(height: 16),
          Text('Auto-lock after inactivity', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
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
              if (v != null) c.setAutoLockSeconds(v);
            },
          ),
        ],
      ),
    );
  }

  Future<void> _changePassphrase(BuildContext context) async {
    final current = TextEditingController();
    final next = TextEditingController();
    final confirm = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Change passphrase'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: current,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Current passphrase'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: next,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'New passphrase'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: confirm,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Confirm new passphrase'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Change')),
        ],
      ),
    );
    if (ok != true) return;
    if (next.text.length < 8 || next.text != confirm.text) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('New passphrases must match and be at least 8 characters.')),
        );
      }
      return;
    }
    final done = await c.changePassphrase(next.text);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(done ? 'Passphrase changed.' : (c.error ?? 'Could not change passphrase.'))),
      );
    }
  }

  Future<String?> _promptText(
    BuildContext context, {
    required String title,
    String label = 'Name',
    String initial = '',
  }) async {
    final field = TextEditingController(text: initial);
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          key: const Key('prompt-text-field'),
          controller: field,
          autofocus: true,
          decoration: InputDecoration(labelText: label),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(field.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    return result;
  }
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({required this.controller, required this.onLock});

  final VaultController controller;
  final VoidCallback onLock;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = controller;
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      child: SizedBox(
        width: 264,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Icon(Icons.shield_outlined, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(child: Text('Jidar', style: theme.textTheme.titleMedium)),
                IconButton(
                  tooltip: 'Lock vault',
                  icon: const Icon(Icons.lock_outline),
                  onPressed: onLock,
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(child: Text('Collections', style: theme.textTheme.labelLarge)),
                IconButton(
                  key: const Key('new-collection-button'),
                  tooltip: 'New collection',
                  icon: const Icon(Icons.add),
                  onPressed: () => _createCollection(context),
                ),
              ],
            ),
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 200),
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final collection in c.collections)
                  ListTile(
                    key: Key('collection-${collection.name}'),
                    dense: true,
                    selected: c.currentCollection?.id == collection.id,
                    leading: CircleAvatar(
                      radius: 14,
                      backgroundColor: jidarColour(collection.colour),
                      child: Icon(jidarIcon(collection.icon), size: 15, color: Colors.white),
                    ),
                    title: Text(collection.name, overflow: TextOverflow.ellipsis),
                    onTap: () => c.selectCollection(collection.id),
                    trailing: PopupMenuButton<String>(
                      onSelected: (action) {
                        if (action == 'rename') _renameCollection(context, collection);
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'rename', child: Text('Rename')),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const Divider(height: 24),
          _navItem(context, VaultSection.files, Icons.folder_outlined, 'Files'),
          _navItem(context, VaultSection.notes, Icons.sticky_note_2_outlined, 'Notes'),
          _navItem(context, VaultSection.favourites, Icons.star_outline, 'Favourites'),
          _navItem(context, VaultSection.deleted, Icons.delete_outline, 'Recently deleted'),
          _navItem(context, VaultSection.search, Icons.search, 'Search'),
          const Spacer(),
          _navItem(context, VaultSection.settings, Icons.settings_outlined, 'Settings'),
        ],
          ),
        ),
      ),
    );
  }

  Widget _navItem(BuildContext context, VaultSection section, IconData icon, String label) {
    final selected = controller.section == section;
    return ListTile(
      key: Key('section-${section.name}'),
      dense: true,
      selected: selected,
      leading: Icon(icon, size: 20),
      title: Text(label),
      onTap: () => controller.selectSection(section),
    );
  }

  Future<void> _createCollection(BuildContext context) async {
    final nameController = TextEditingController();
    String icon = 'shield';
    String colour = jidarColours.first;
    final created = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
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
                  decoration: const InputDecoration(labelText: 'Name'),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final n in jidarIconNames)
                      ChoiceChip(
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
                        onTap: () => setState(() => colour = c),
                        child: CircleAvatar(
                          radius: 14,
                          backgroundColor: jidarColour(c),
                          child: colour == c
                              ? const Icon(Icons.check, size: 14, color: Colors.white)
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
              key: const Key('collection-save'),
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Create'),
            ),
          ],
        ),
      ),
    );
    if (created == true && nameController.text.trim().isNotEmpty) {
      await controller.createCollection(nameController.text.trim(), icon, colour);
    }
  }

  Future<void> _renameCollection(BuildContext context, VaultCollection collection) async {
    final field = TextEditingController(text: collection.name);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Rename collection'),
        content: TextField(
          key: const Key('rename-collection-field'),
          controller: field,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Name'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(field.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (name != null && name.trim().isNotEmpty) {
      await controller.renameCollection(collection.id, name.trim());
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
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _title = TextEditingController(text: widget.note.title);
    _body = TextEditingController(text: widget.note.body);
    _title.addListener(_scheduleSave);
    _body.addListener(_scheduleSave);
  }

  void _scheduleSave() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 700), _save);
  }

  Future<void> _save() async {
    if (_saving) return;
    _saving = true;
    try {
      await widget.controller.updateNote(widget.note.id, _title.text, _body.text);
    } finally {
      _saving = false;
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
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
              const SizedBox(height: 12),
              Expanded(
                child: TextField(
                  key: const Key('note-body'),
                  controller: _body,
                  maxLines: null,
                  expands: true,
                  textAlignVertical: TextAlignVertical.top,
                  decoration: const InputDecoration(hintText: 'Write your note…'),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () async {
                      await _save();
                      if (context.mounted) Navigator.of(context).pop();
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
