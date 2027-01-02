import 'dart:typed_data';

import 'backend.dart';
import 'models.dart';

/// In-memory backend used by widget tests and desktop previews without native code.
class FakeVaultBackend implements VaultBackend {
  final Map<String, String> _passphrases = {};
  final Map<String, String> _recoveryPhrases = {};
  final Set<int> _recoverySessions = {};

  bool _matchesRecovery(String path, String phrase) {
    final expected = _recoveryPhrases[path];
    if (expected == null) return false;
    String norm(String s) => s.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).join(' ');
    return norm(expected) == norm(phrase);
  }
  final Map<String, List<VaultCollection>> _collections = {};
  final Map<int, String> _sessionVault = {};
  final Map<String, List<VaultFile>> _files = {};
  final Map<String, List<VaultNote>> _notes = {};
  final Map<String, List<VaultFolder>> _folders = {};
  final Map<String, Uint8List> _blobs = {};
  final Map<String, Uint8List> _fileThumbnails = {};
  final Map<String, List<Favourite>> _favourites = {};
  int _nextId = 1;

  String _id() => 'id${_nextId++}';
  int _now() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  @override
  Future<bool> vaultExists(String path) async => _passphrases.containsKey(path);

  @override
  Future<String> createVault(String path, String passphrase) async {
    _passphrases[path] = passphrase;
    _collections[path] = [];
    _files[path] = [];
    _notes[path] = [];
    _folders[path] = [];
    _favourites[path] = [];
    _fileThumbnails.clear();
    _settings[path] = {};
    _tags.remove(path);
    _noteTags.remove(path);
    _secrets.remove(path);
    _itemTags.remove(path);
    _documents.remove(path);
    _documentFiles.remove(path);
    _links.remove(path);
    _reminders.remove(path);
    _smartFolders.remove(path);
    _biometricSecrets.remove(path);
    final phrase = 'abandon ability able about above absent absorb abstract absurd academy access accident '
        'account accuse achieve acid acoustic acquire across act action actor actress adapt';
    _recoveryPhrases[path] = phrase;
    return phrase;
  }

  @override
  Future<int> unlock(String path, String passphrase) async {
    if (_passphrases[path] != passphrase) {
      throw StateError('invalid credentials');
    }
    final handle = _nextId++;
    _sessionVault[handle] = path;
    return handle;
  }

  @override
  Future<int> unlockWithRecovery(String path, String phrase) async {
    if (!_passphrases.containsKey(path) || phrase.split(' ').length != 24) {
      throw StateError('invalid recovery phrase');
    }
    final handle = _nextId++;
    _sessionVault[handle] = path;
    _recoverySessions.add(handle);
    return handle;
  }

  @override
  Future<void> lock(int handle) async {
    _sessionVault.remove(handle);
  }

  @override
  Future<void> changePassphrase(int handle, String currentPassphrase, String newPassphrase) async {
    final path = _sessionVault[handle];
    if (path == null) throw StateError('vault is locked');
    if (_passphrases[path] != currentPassphrase) throw StateError('invalid credentials');
    if (newPassphrase.length < 8) throw StateError('passphrase must be at least 8 characters');
    _passphrases[path] = newPassphrase;
  }

  @override
  Future<void> resetPassphraseWithRecovery(int handle, String phrase, String newPassphrase) async {
    final path = _sessionVault[handle];
    if (path == null) throw StateError('vault is locked');
    if (!_matchesRecovery(path, phrase)) throw StateError('invalid recovery phrase');
    if (newPassphrase.length < 8) throw StateError('passphrase must be at least 8 characters');
    _passphrases[path] = newPassphrase;
  }

  @override
  Future<String> rotateRecoveryPhrase(int handle, String currentPassphrase) async {
    final path = _sessionVault[handle];
    if (path == null) throw StateError('vault is locked');
    if (_passphrases[path] != currentPassphrase) throw StateError('invalid credentials');
    final next = '${_recoveryPhrases[path] ?? ''} zone';
    _recoveryPhrases[path] = next;
    return next;
  }

  @override
  Future<bool> sessionUnlockedWithRecovery(int handle) async =>
      _recoverySessions.contains(handle);

  String _vault(int handle) {
    final path = _sessionVault[handle];
    if (path == null) throw StateError('vault is locked');
    return path;
  }

  String? _collectionOfItem(String vault, String itemType, String itemId) {
    switch (itemType) {
      case 'file':
        return (_files[vault] ?? []).where((f) => f.id == itemId).firstOrNull?.collectionId;
      case 'note':
        return (_notes[vault] ?? []).where((n) => n.id == itemId).firstOrNull?.collectionId;
      case 'document':
        return (_documents[vault] ?? []).where((d) => d.id == itemId).firstOrNull?.collectionId;
      case 'secret':
        return (_secrets[vault] ?? []).where((s) => s.id == itemId).firstOrNull?.collectionId;
      case 'link':
        return (_links[vault] ?? []).where((l) => l.id == itemId).firstOrNull?.collectionId;
      default:
        return null;
    }
  }

  @override
  Future<List<VaultCollection>> listCollections(int handle) async {
    final list = List<VaultCollection>.from(_collections[_vault(handle)] ?? []);
    list.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    return list;
  }

  @override
  Future<VaultCollection> createCollection(
    int handle,
    String name,
    String icon,
    String colour,
    int sortOrder,
  ) async {
    final c = VaultCollection(
      id: _id(),
      name: name,
      icon: icon,
      colour: colour,
      sortOrder: sortOrder,
    );
    _collections[_vault(handle)]!.add(c);
    return c;
  }

  @override
  Future<void> updateCollection(
    int handle,
    String id,
    String name,
    String icon,
    String colour,
    int sortOrder,
  ) async {
    final list = _collections[_vault(handle)]!;
    final i = list.indexWhere((c) => c.id == id);
    if (i < 0) throw StateError('not found');
    list[i] = VaultCollection(
      id: id,
      name: name,
      icon: icon,
      colour: colour,
      sortOrder: sortOrder,
    );
  }

  @override
  Future<void> renameCollection(int handle, String id, String name) async {
    final list = _collections[_vault(handle)]!;
    final i = list.indexWhere((c) => c.id == id);
    if (i < 0) throw StateError('not found');
    list[i] = list[i].copyWith(name: name);
  }

  @override
  Future<void> deleteCollection(int handle, String id) async {
    final vault = _vault(handle);
    _collections[vault]!.removeWhere((c) => c.id == id);
    final fileIds = (_files[vault] ?? [])
        .where((f) => f.collectionId == id)
        .map((f) => f.id)
        .toList();
    _files[vault]?.removeWhere((f) => f.collectionId == id);
    for (final fileId in fileIds) {
      _blobs.remove(fileId);
    }
    _notes[vault]?.removeWhere((n) => n.collectionId == id);
    _folders[vault]?.removeWhere((f) => f.collectionId == id);
    _favourites[vault]?.removeWhere((f) => _collectionOfItem(vault, f.itemType, f.itemId) == null);
    _tags[vault]?.removeWhere((t) => t.collectionId == id);
    _secrets[vault]?.removeWhere((s) => s.collectionId == id);
    _documents[vault]?.removeWhere((d) => d.collectionId == id);
    _links[vault]?.removeWhere((l) => l.collectionId == id);
    _reminders[vault]?.removeWhere((r) => r.collectionId == id);
    _smartFolders[vault]?.removeWhere((f) => f.collectionId == id);
  }

  @override
  Future<void> moveItem(
    int handle,
    String itemType,
    String itemId,
    String targetCollectionId,
  ) async {
    final vault = _vault(handle);
    if (!(_collections[vault] ?? []).any((c) => c.id == targetCollectionId)) {
      throw StateError('not found');
    }
    switch (itemType) {
      case 'file':
        final list = _files[vault]!;
        final i = list.indexWhere((f) => f.id == itemId);
        if (i < 0) throw StateError('not found');
        final f = list[i];
        list[i] = VaultFile(
          id: f.id,
          collectionId: targetCollectionId,
          folderId: '',
          name: f.name,
          mimeType: f.mimeType,
          sizeBytes: f.sizeBytes,
          chunkCount: f.chunkCount,
          deletedAt: f.deletedAt,
          createdAt: f.createdAt,
          updatedAt: _now(),
        );
      case 'note':
        final list = _notes[vault]!;
        final i = list.indexWhere((n) => n.id == itemId);
        if (i < 0) throw StateError('not found');
        final n = list[i];
        list[i] = VaultNote(
          id: n.id,
          collectionId: targetCollectionId,
          title: n.title,
          body: n.body,
          deletedAt: n.deletedAt,
          createdAt: n.createdAt,
          updatedAt: _now(),
        );
      case 'document':
        final list = _documents[vault]!;
        final i = list.indexWhere((d) => d.id == itemId);
        if (i < 0) throw StateError('not found');
        final d = list[i];
        list[i] = VaultDocument(
          id: d.id,
          collectionId: targetCollectionId,
          folderId: '',
          category: d.category,
          title: d.title,
          number: d.number,
          issueDate: d.issueDate,
          expiry: d.expiry,
          notes: d.notes,
          customFields: d.customFields,
          fileIds: d.fileIds,
          attachments: d.attachments,
          deletedAt: d.deletedAt,
          createdAt: d.createdAt,
          updatedAt: _now(),
        );
        final linked = _documentFiles[d.id] ?? const <String>[];
        final vaultFiles = _files[vault] ?? <VaultFile>[];
        for (var j = 0; j < vaultFiles.length; j++) {
          final f = vaultFiles[j];
          if (linked.contains(f.id) && f.collectionId != targetCollectionId) {
            vaultFiles[j] = VaultFile(
              id: f.id,
              collectionId: targetCollectionId,
              folderId: '',
              name: f.name,
              mimeType: f.mimeType,
              sizeBytes: f.sizeBytes,
              chunkCount: f.chunkCount,
              deletedAt: f.deletedAt,
              createdAt: f.createdAt,
              updatedAt: _now(),
            );
          }
        }
      case 'secret':
        final list = _secrets[vault]!;
        final i = list.indexWhere((s) => s.id == itemId);
        if (i < 0) throw StateError('not found');
        final s = list[i];
        list[i] = VaultSecret(
          id: s.id,
          collectionId: targetCollectionId,
          folderId: '',
          kind: s.kind,
          title: s.title,
          username: s.username,
          url: s.url,
          notes: s.notes,
          expiry: s.expiry,
          deletedAt: s.deletedAt,
          createdAt: s.createdAt,
          updatedAt: _now(),
        );
      case 'link':
        final list = _links[vault]!;
        final i = list.indexWhere((l) => l.id == itemId);
        if (i < 0) throw StateError('not found');
        final l = list[i];
        final duplicate = list.any(
          (other) =>
              other.id != itemId &&
              other.collectionId == targetCollectionId &&
              other.url == l.url &&
              !other.isDeleted,
        );
        if (duplicate) throw StateError('already saved');
        list[i] = VaultLink(
          id: l.id,
          collectionId: targetCollectionId,
          folderId: '',
          kind: l.kind,
          url: l.url,
          title: l.title,
          description: l.description,
          site: l.site,
          durationSecs: l.durationSecs,
          publishedAt: l.publishedAt,
          playlist: l.playlist,
          notes: l.notes,
          status: l.status,
          hasThumbnail: l.hasThumbnail,
          deletedAt: l.deletedAt,
          createdAt: l.createdAt,
          updatedAt: _now(),
        );
      default:
        throw StateError('not found');
    }
  }

  bool _isLinkedToDocument(String fileId) =>
      _documentFiles.values.any((ids) => ids.contains(fileId));

  List<String> _linkedDocumentIds(String fileId) => _documentFiles.entries
      .where((e) => e.value.contains(fileId))
      .map((e) => e.key)
      .toList();

  @override
  Future<List<VaultFile>> listFiles(int handle, String collectionId, {bool includeDeleted = false}) async {
    final list = _files[_vault(handle)]!
        .where((f) {
          if (f.collectionId != collectionId) return false;
          final linked = _isLinkedToDocument(f.id);
          if (!includeDeleted) return !f.isDeleted && !linked;
          return f.isDeleted || !linked;
        })
        .toList();
    return list;
  }

  @override
  Future<VaultFile> importFile(
    int handle,
    String collectionId,
    String name,
    String mimeType,
    Uint8List data,
  ) async {
    final vault = _vault(handle);
    final id = _id();
    final now = _now();
    _blobs[id] = Uint8List.fromList(data);
    final f = VaultFile(
      id: id,
      collectionId: collectionId,
      folderId: '',
      name: name,
      mimeType: mimeType,
      sizeBytes: data.length,
      chunkCount: data.isEmpty ? 1 : (data.length + (1024 * 1024) - 1) ~/ (1024 * 1024),
      deletedAt: 0,
      createdAt: now,
      updatedAt: now,
    );
    _files[vault]!.add(f);
    return f;
  }

  @override
  Future<Uint8List> readFile(int handle, String fileId) async {
    _vault(handle);
    return _blobs[fileId] ?? Uint8List(0);
  }

  @override
  Future<Uint8List> readFileRange(int handle, String fileId, int offset, int len) async {
    final data = await readFile(handle, fileId);
    final end = (offset + len).clamp(0, data.length);
    if (offset >= data.length) return Uint8List(0);
    return Uint8List.sublistView(data, offset, end);
  }

  final List<String> startedStreamIds = [];
  final List<String> stoppedStreamIds = [];
  VaultVideoStream? lastStartedStream;

  @override
  Future<VaultVideoStream> startVideoStream(int handle, String fileId) async {
    final vault = _vault(handle);
    final file = _files[vault]!.where((f) => f.id == fileId).firstOrNull;
    if (file == null) throw StateError('file not found');
    final id = 'stream-${startedStreamIds.length + 1}';
    final ext = file.name.contains('.') ? file.name.split('.').last : 'bin';
    final stream = VaultVideoStream(
      id: id,
      url: 'http://127.0.0.1:9/cap-$id/stream.$ext',
      mimeType: file.mimeType.isEmpty ? 'video/mp4' : file.mimeType,
      sizeBytes: file.sizeBytes,
    );
    startedStreamIds.add(id);
    lastStartedStream = stream;
    return stream;
  }

  @override
  Future<void> stopVideoStream(String streamId) async {
    stoppedStreamIds.add(streamId);
  }

  @override
  Future<void> renameFile(int handle, String fileId, String name) async {
    final list = _files[_vault(handle)]!;
    final i = list.indexWhere((f) => f.id == fileId);
    if (i < 0) return;
    final f = list[i];
    list[i] = VaultFile(
      id: f.id,
      collectionId: f.collectionId,
      folderId: f.folderId,
      name: name,
      mimeType: f.mimeType,
      sizeBytes: f.sizeBytes,
      chunkCount: f.chunkCount,
      deletedAt: f.deletedAt,
      createdAt: f.createdAt,
      updatedAt: _now(),
    );
  }

  @override
  Future<void> moveFile(int handle, String fileId, String folderId) async {
    final list = _files[_vault(handle)]!;
    final i = list.indexWhere((f) => f.id == fileId);
    if (i < 0) return;
    final f = list[i];
    list[i] = VaultFile(
      id: f.id,
      collectionId: f.collectionId,
      folderId: folderId,
      name: f.name,
      mimeType: f.mimeType,
      sizeBytes: f.sizeBytes,
      chunkCount: f.chunkCount,
      deletedAt: f.deletedAt,
      createdAt: f.createdAt,
      updatedAt: _now(),
    );
  }

  final Map<String, Uint8List> exportedFiles = {};

  @override
  Future<void> exportFile(int handle, String fileId, String destination) async {
    final data = await readFile(handle, fileId);
    exportedFiles[destination] = Uint8List.fromList(data);
  }

  @override
  Future<void> deleteFile(int handle, String fileId) async {
    final list = _files[_vault(handle)]!;
    final i = list.indexWhere((f) => f.id == fileId);
    if (i < 0) return;
    final f = list[i];
    list[i] = VaultFile(
      id: f.id,
      collectionId: f.collectionId,
      folderId: f.folderId,
      name: f.name,
      mimeType: f.mimeType,
      sizeBytes: f.sizeBytes,
      chunkCount: f.chunkCount,
      deletedAt: _now(),
      createdAt: f.createdAt,
      updatedAt: _now(),
    );
  }

  @override
  Future<void> restoreFile(int handle, String fileId) async {
    final list = _files[_vault(handle)]!;
    final i = list.indexWhere((f) => f.id == fileId);
    if (i < 0) return;
    final f = list[i];
    list[i] = VaultFile(
      id: f.id,
      collectionId: f.collectionId,
      folderId: f.folderId,
      name: f.name,
      mimeType: f.mimeType,
      sizeBytes: f.sizeBytes,
      chunkCount: f.chunkCount,
      deletedAt: 0,
      createdAt: f.createdAt,
      updatedAt: _now(),
    );
  }

  @override
  Future<void> purgeFile(int handle, String fileId) async {
    _files[_vault(handle)]!.removeWhere((f) => f.id == fileId);
    _blobs.remove(fileId);
    _fileThumbnails.remove(fileId);
    for (final ids in _documentFiles.values) {
      ids.remove(fileId);
    }
    final favs = _favourites[_vault(handle)];
    favs?.removeWhere((f) => f.itemType == 'file' && f.itemId == fileId);
  }

  @override
  Future<Uint8List?> readFileThumbnail(int handle, String fileId) async {
    _vault(handle);
    final bytes = _fileThumbnails[fileId];
    return bytes == null ? null : Uint8List.fromList(bytes);
  }

  @override
  Future<void> setFileThumbnail(int handle, String fileId, Uint8List data) async {
    final vault = _vault(handle);
    final exists = (_files[vault] ?? const <VaultFile>[]).any((f) => f.id == fileId);
    if (!exists) throw StateError('not found');
    _fileThumbnails[fileId] = Uint8List.fromList(data);
  }

  @override
  Future<List<VaultFolder>> listFolders(int handle, String collectionId) async {
    return _folders[_vault(handle)]!.where((f) => f.collectionId == collectionId).toList();
  }

  @override
  Future<VaultFolder> createFolder(int handle, String collectionId, String parentId, String name) async {
    final folder = VaultFolder(id: _id(), collectionId: collectionId, parentId: parentId, name: name);
    _folders[_vault(handle)]!.add(folder);
    return folder;
  }

  @override
  Future<void> renameFolder(int handle, String folderId, String name) async {
    final list = _folders[_vault(handle)]!;
    final i = list.indexWhere((f) => f.id == folderId);
    if (i < 0) return;
    list[i] = VaultFolder(
      id: list[i].id,
      collectionId: list[i].collectionId,
      parentId: list[i].parentId,
      name: name,
    );
  }

  @override
  Future<void> deleteFolder(int handle, String folderId) async {
    _folders[_vault(handle)]!.removeWhere((f) => f.id == folderId);
  }

  @override
  Future<List<VaultNote>> listNotes(int handle, String collectionId, {bool includeDeleted = false}) async {
    return _notes[_vault(handle)]!
        .where((n) => n.collectionId == collectionId && (includeDeleted || !n.isDeleted))
        .toList();
  }

  @override
  Future<VaultNote> createNote(int handle, String collectionId, String title, String body) async {
    final now = _now();
    final note = VaultNote(
      id: _id(),
      collectionId: collectionId,
      title: title,
      body: body,
      deletedAt: 0,
      createdAt: now,
      updatedAt: now,
    );
    _notes[_vault(handle)]!.add(note);
    return note;
  }

  @override
  Future<VaultNote> updateNote(int handle, String noteId, String title, String body) async {
    final list = _notes[_vault(handle)]!;
    final i = list.indexWhere((n) => n.id == noteId);
    if (i < 0) throw StateError('not found');
    final n = list[i];
    final updated = VaultNote(
      id: n.id,
      collectionId: n.collectionId,
      title: title,
      body: body,
      deletedAt: n.deletedAt,
      createdAt: n.createdAt,
      updatedAt: _now(),
    );
    list[i] = updated;
    return updated;
  }

  @override
  Future<void> deleteNote(int handle, String noteId) async {
    final list = _notes[_vault(handle)]!;
    final i = list.indexWhere((n) => n.id == noteId);
    if (i < 0) return;
    final n = list[i];
    list[i] = VaultNote(
      id: n.id,
      collectionId: n.collectionId,
      title: n.title,
      body: n.body,
      deletedAt: _now(),
      createdAt: n.createdAt,
      updatedAt: _now(),
    );
  }

  @override
  Future<void> restoreNote(int handle, String noteId) async {
    final list = _notes[_vault(handle)]!;
    final i = list.indexWhere((n) => n.id == noteId);
    if (i < 0) return;
    final n = list[i];
    list[i] = VaultNote(
      id: n.id,
      collectionId: n.collectionId,
      title: n.title,
      body: n.body,
      deletedAt: 0,
      createdAt: n.createdAt,
      updatedAt: _now(),
    );
  }

  @override
  Future<void> purgeNote(int handle, String noteId) async {
    _notes[_vault(handle)]!.removeWhere((n) => n.id == noteId);
  }

  @override
  Future<StorageUsage> storageUsage(int handle, String collectionId) async {
    final files = await listFiles(handle, collectionId);
    final notes = await listNotes(handle, collectionId);
    return StorageUsage(
      usedBytes: files.fold(0, (sum, f) => sum + f.sizeBytes),
      fileCount: files.length,
      noteCount: notes.length,
    );
  }

  @override
  Future<List<SearchResult>> search(int handle, String collectionId, String query) async {
    final q = query.toLowerCase();
    final files = await listFiles(handle, collectionId);
    final notes = await listNotes(handle, collectionId);
    return [
      for (final f in files.where((f) => f.name.toLowerCase().contains(q)))
        SearchResult(itemType: 'file', itemId: f.id, title: f.name),
      for (final n in notes.where((n) => n.title.toLowerCase().contains(q) || n.body.toLowerCase().contains(q)))
        SearchResult(itemType: 'note', itemId: n.id, title: n.title),
    ];
  }

  @override
  Future<void> addFavourite(int handle, String collectionId, String itemType, String itemId) async {
    final list = _favourites[_vault(handle)]!;
    if (!list.any((f) => f.itemType == itemType && f.itemId == itemId)) {
      list.add(Favourite(itemType: itemType, itemId: itemId));
    }
  }

  @override
  Future<void> removeFavourite(int handle, String itemType, String itemId) async {
    _favourites[_vault(handle)]!.removeWhere((f) => f.itemType == itemType && f.itemId == itemId);
  }

  @override
  Future<List<Favourite>> listFavourites(int handle, String collectionId) async {
    final vault = _vault(handle);
    return (_favourites[vault] ?? [])
        .where((f) => _collectionOfItem(vault, f.itemType, f.itemId) == collectionId)
        .toList();
  }

  static final Map<String, List<VaultTag>> _tags = {};
  static final Map<String, List<NoteTag>> _noteTags = {};
  static final Map<String, String> _backupPassphrases = {};
  static final Map<String, String> _backupRecoveryPhrases = {};
  static final Map<String, Map<String, List<String>>> _backupDocumentFiles = {};
  static final Map<String, Map<int, String>> _backupSecretValues = {};
  static int _seq = 1;

  String _tagId() => 'extra${_seq++}';

  @override
  Future<List<VaultTag>> listTags(int handle, String collectionId) async {
    final vault = _vault(handle);
    return (_tags[vault] ?? []).where((t) => t.collectionId == collectionId).toList();
  }

  @override
  Future<VaultTag> createTag(int handle, String collectionId, String name, String colour) async {
    final vault = _vault(handle);
    final tag = VaultTag(id: _tagId(), collectionId: collectionId, name: name, colour: colour);
    _tags.putIfAbsent(vault, () => []).add(tag);
    return tag;
  }

  @override
  Future<void> deleteTag(int handle, String tagId) async {
    final vault = _vault(handle);
    _tags[vault]?.removeWhere((t) => t.id == tagId);
    _noteTags[vault]?.removeWhere((nt) => nt.tagId == tagId);
    _itemTags[vault]?.removeWhere((t) => t.tagId == tagId);
  }

  @override
  Future<void> addNoteTag(int handle, String noteId, String tagId) async {
    final vault = _vault(handle);
    final list = _noteTags.putIfAbsent(vault, () => []);
    if (!list.any((nt) => nt.noteId == noteId && nt.tagId == tagId)) {
      list.add(NoteTag(noteId: noteId, tagId: tagId));
    }
  }

  @override
  Future<void> removeNoteTag(int handle, String noteId, String tagId) async {
    final vault = _vault(handle);
    _noteTags[vault]?.removeWhere((nt) => nt.noteId == noteId && nt.tagId == tagId);
  }

  @override
  Future<List<NoteTag>> listNoteTags(int handle, String collectionId) async {
    final vault = _vault(handle);
    return List<NoteTag>.from(_noteTags[vault] ?? []);
  }

  String _backupSnapshotKey(String backupPath) => '__backup__$backupPath';

  void _copyVaultState(String from, String to) {
    void copyList<T>(Map<String, List<T>> map) {
      final source = map[from];
      if (source == null) {
        map.remove(to);
      } else {
        map[to] = List<T>.from(source);
      }
    }

    copyList(_collections);
    copyList(_files);
    copyList(_notes);
    copyList(_folders);
    copyList(_favourites);
    copyList(_tags);
    copyList(_noteTags);
    copyList(_secrets);
    copyList(_itemTags);
    copyList(_documents);
    copyList(_links);
    copyList(_smartFolders);
    _settings[to] = Map<String, String>.from(_settings[from] ?? {});
    _passphrases[to] = _passphrases[from] ?? '';
    _recoveryPhrases[to] = _recoveryPhrases[from] ?? '';
  }

  static final Map<String, Map<String, Uint8List>> _backupBlobs = {};
  static final Map<String, Map<String, Uint8List>> _backupThumbnails = {};

  void _restoreBackupMedia(String backupPath) {
    _blobs.addAll(_backupBlobs[backupPath] ?? const {});
    _fileThumbnails.addAll(_backupThumbnails[backupPath] ?? const {});
    _secretValues.addAll(_backupSecretValues[backupPath] ?? const {});
    final docs = _backupDocumentFiles[backupPath] ?? const {};
    for (final entry in docs.entries) {
      _documentFiles[entry.key] = List<String>.from(entry.value);
    }
  }

  @override
  Future<BackupInfo> createBackup(int handle, String destination) async {
    final vault = _vault(handle);
    _backupPassphrases[destination] = _passphrases[vault] ?? '';
    _backupRecoveryPhrases[destination] = _recoveryPhrases[vault] ?? '';
    _copyVaultState(vault, _backupSnapshotKey(destination));
    _backupBlobs[destination] = Map<String, Uint8List>.from(_blobs);
    _backupThumbnails[destination] = Map<String, Uint8List>.from(_fileThumbnails);
    _backupSecretValues[destination] = Map<int, String>.from(_secretValues);
    _backupDocumentFiles[destination] = {
      for (final entry in _documentFiles.entries)
        entry.key: List<String>.from(entry.value),
    };
    return BackupInfo(destination: destination, bytes: 1024, entryCount: 3);
  }

  @override
  Future<BackupSummary> verifyBackup(String path, String passphrase) async {
    if (_backupPassphrases[path] == null) throw StateError('backup not found');
    if (_backupPassphrases[path] != passphrase) throw StateError('invalid credentials');
    return const BackupSummary(vaultId: 'vault', createdAt: 0, entryCount: 3, backupBytes: 1024);
  }

  String _normalizePhrase(String phrase) => phrase
      .toLowerCase()
      .split(RegExp(r'\s+'))
      .where((word) => word.isNotEmpty)
      .join(' ');

  bool _matchesBackupRecovery(String path, String phrase) {
    final expected = _backupRecoveryPhrases[path];
    if (expected == null) return false;
    if (_normalizePhrase(phrase).split(' ').length != 24) return false;
    return _normalizePhrase(expected) == _normalizePhrase(phrase);
  }

  @override
  Future<BackupSummary> verifyBackupWithRecovery(String path, String phrase) async {
    if (!_matchesBackupRecovery(path, phrase)) {
      throw StateError('invalid recovery phrase');
    }
    return verifyBackup(path, _backupPassphrases[path] ?? '');
  }

  Future<RestoreResult> _restoreBackupInPlace(int handle, String vaultPath, String path) async {
    final vault = _vault(handle);
    if (vault != vaultPath) throw StateError('restore path does not match the open vault');
    if (_backupPassphrases[path] == null) throw StateError('backup not found');
    final summary = await verifyBackup(path, _backupPassphrases[path] ?? '');
    final snapshotKey = _backupSnapshotKey(path);
    if (!_passphrases.containsKey(snapshotKey)) throw StateError('backup not found');

    final stamp = DateTime.now().millisecondsSinceEpoch;
    var safety = '$vaultPath.pre-restore-$stamp';
    var suffix = 1;
    while (_passphrases.containsKey(safety)) {
      safety = '$vaultPath.pre-restore-$stamp-${suffix++}';
    }

    _copyVaultState(vaultPath, safety);
    _copyVaultState(snapshotKey, vaultPath);
    _passphrases[vaultPath] = _backupPassphrases[path] ?? '';
    _recoveryPhrases[vaultPath] = _backupRecoveryPhrases[path] ?? '';
    _restoreBackupMedia(path);
    _sessionVault.remove(handle);
    _recoverySessions.remove(handle);
    _biometricSecrets.remove(vaultPath);

    return RestoreResult(
      vaultId: summary.vaultId,
      createdAt: summary.createdAt,
      entryCount: summary.entryCount,
      backupBytes: summary.backupBytes,
      safetyCopy: safety,
    );
  }

  @override
  Future<RestoreResult> restoreBackupInPlace(
    int handle,
    String vaultPath,
    String path,
    String passphrase,
  ) async {
    final vault = _vault(handle);
    if (vault != vaultPath) throw StateError('restore path does not match the open vault');
    if (_backupPassphrases[path] == null) throw StateError('backup not found');
    if (_backupPassphrases[path] != passphrase) throw StateError('invalid credentials');
    return _restoreBackupInPlace(handle, vaultPath, path);
  }

  @override
  Future<RestoreResult> restoreBackupInPlaceWithRecovery(
    int handle,
    String vaultPath,
    String path,
    String phrase,
  ) async {
    if (!_matchesBackupRecovery(path, phrase)) {
      throw StateError('invalid recovery phrase');
    }
    return _restoreBackupInPlace(handle, vaultPath, path);
  }

  static final Map<String, List<VaultSecret>> _secrets = {};
  static final Map<int, String> _secretValues = {};
  static final Map<String, List<ItemTag>> _itemTags = {};
  static int _secretSeq = 1;

  String _secretId() => 'secret${_secretSeq++}';

  @override
  Future<List<VaultSecret>> listSecrets(
    int handle,
    String collectionId, {
    bool includeDeleted = false,
  }) async {
    final vault = _vault(handle);
    return (_secrets[vault] ?? [])
        .where((s) => s.collectionId == collectionId && (includeDeleted || !s.isDeleted))
        .toList();
  }

  @override
  Future<VaultSecret> createSecret(
    int handle,
    String collectionId, {
    required String folderId,
    required String kind,
    required String title,
    required String username,
    required String value,
    required String url,
    required String notes,
    required int expiry,
  }) async {
    final vault = _vault(handle);
    final now = _now();
    final secret = VaultSecret(
      id: _secretId(),
      collectionId: collectionId,
      folderId: folderId,
      kind: kind,
      title: title,
      username: username,
      url: url,
      notes: notes,
      expiry: expiry,
      deletedAt: 0,
      createdAt: now,
      updatedAt: now,
    );
    _secrets.putIfAbsent(vault, () => []).add(secret);
    _secretValues[secret.id.hashCode] = value;
    return secret;
  }

  @override
  Future<VaultSecret> updateSecret(
    int handle,
    String secretId, {
    required String folderId,
    required String kind,
    required String title,
    required String username,
    required String value,
    required String url,
    required String notes,
    required int expiry,
  }) async {
    final vault = _vault(handle);
    final list = _secrets[vault]!;
    final i = list.indexWhere((s) => s.id == secretId);
    if (i < 0) throw StateError('not found');
    final old = list[i];
    final updated = VaultSecret(
      id: old.id,
      collectionId: old.collectionId,
      folderId: folderId,
      kind: kind,
      title: title,
      username: username,
      url: url,
      notes: notes,
      expiry: expiry,
      deletedAt: old.deletedAt,
      createdAt: old.createdAt,
      updatedAt: _now(),
    );
    list[i] = updated;
    _secretValues[secretId.hashCode] = value;
    return updated;
  }

  @override
  Future<String> revealSecret(int handle, String secretId, String passphrase) async {
    final vault = _vault(handle);
    if (_passphrases[vault] != passphrase) throw StateError('invalid credentials');
    return _secretValues[secretId.hashCode] ?? '';
  }

  @override
  Future<void> deleteSecret(int handle, String secretId) async {
    final vault = _vault(handle);
    final list = _secrets[vault]!;
    final i = list.indexWhere((s) => s.id == secretId);
    if (i < 0) return;
    final s = list[i];
    list[i] = VaultSecret(
      id: s.id,
      collectionId: s.collectionId,
      folderId: s.folderId,
      kind: s.kind,
      title: s.title,
      username: s.username,
      url: s.url,
      notes: s.notes,
      expiry: s.expiry,
      deletedAt: _now(),
      createdAt: s.createdAt,
      updatedAt: _now(),
    );
  }

  @override
  Future<void> restoreSecret(int handle, String secretId) async {
    final vault = _vault(handle);
    final list = _secrets[vault]!;
    final i = list.indexWhere((s) => s.id == secretId);
    if (i < 0) return;
    final s = list[i];
    list[i] = VaultSecret(
      id: s.id,
      collectionId: s.collectionId,
      folderId: s.folderId,
      kind: s.kind,
      title: s.title,
      username: s.username,
      url: s.url,
      notes: s.notes,
      expiry: s.expiry,
      deletedAt: 0,
      createdAt: s.createdAt,
      updatedAt: _now(),
    );
  }

  @override
  Future<void> purgeSecret(int handle, String secretId) async {
    final vault = _vault(handle);
    _secrets[vault]?.removeWhere((s) => s.id == secretId);
  }

  @override
  Future<void> addItemTag(int handle, String itemType, String itemId, String tagId) async {
    final vault = _vault(handle);
    final list = _itemTags.putIfAbsent(vault, () => []);
    if (!list.any((t) => t.itemType == itemType && t.itemId == itemId && t.tagId == tagId)) {
      list.add(ItemTag(itemType: itemType, itemId: itemId, tagId: tagId));
    }
  }

  @override
  Future<void> removeItemTag(int handle, String itemType, String itemId, String tagId) async {
    final vault = _vault(handle);
    _itemTags[vault]?.removeWhere(
      (t) => t.itemType == itemType && t.itemId == itemId && t.tagId == tagId,
    );
  }

  @override
  Future<List<ItemTag>> listItemTags(int handle, String collectionId) async {
    final vault = _vault(handle);
    return List<ItemTag>.from(_itemTags[vault] ?? []);
  }

  static final Map<String, List<VaultDocument>> _documents = {};
  static final Map<String, List<String>> _documentFiles = {};
  static int _docSeq = 1;

  String _docId() => 'doc${_docSeq++}';

  List<VaultFile> _documentAttachments(String vault, String documentId) {
    final files = _files[vault] ?? const <VaultFile>[];
    final ids = _documentFiles[documentId] ?? const <String>[];
    final byId = {for (final f in files) f.id: f};
    return [
      for (final id in ids)
        if (byId[id] != null && !byId[id]!.isDeleted) byId[id]!,
    ];
  }

  @override
  Future<List<VaultDocument>> listDocuments(
    int handle,
    String collectionId, {
    bool includeDeleted = false,
  }) async {
    final vault = _vault(handle);
    return (_documents[vault] ?? [])
        .where((d) => d.collectionId == collectionId && (includeDeleted || !d.isDeleted))
        .map((d) => VaultDocument(
              id: d.id,
              collectionId: d.collectionId,
              folderId: d.folderId,
              category: d.category,
              title: d.title,
              number: d.number,
              issueDate: d.issueDate,
              expiry: d.expiry,
              notes: d.notes,
              customFields: d.customFields,
              fileIds: List<String>.from(_documentFiles[d.id] ?? const []),
              attachments: _documentAttachments(vault, d.id),
              deletedAt: d.deletedAt,
              createdAt: d.createdAt,
              updatedAt: d.updatedAt,
            ))
        .toList();
  }

  @override
  Future<VaultDocument> createDocument(
    int handle,
    String collectionId, {
    required String folderId,
    required String category,
    required String title,
    required String number,
    required int issueDate,
    required int expiry,
    required String notes,
    required List<DocumentField> customFields,
  }) async {
    final vault = _vault(handle);
    final now = _now();
    final doc = VaultDocument(
      id: _docId(),
      collectionId: collectionId,
      folderId: folderId,
      category: category,
      title: title,
      number: number,
      issueDate: issueDate,
      expiry: expiry,
      notes: notes,
      customFields: customFields,
      fileIds: const [],
      attachments: const [],
      deletedAt: 0,
      createdAt: now,
      updatedAt: now,
    );
    _documents.putIfAbsent(vault, () => []).add(doc);
    return doc;
  }

  @override
  Future<VaultDocument> updateDocument(
    int handle,
    String documentId, {
    required String folderId,
    required String category,
    required String title,
    required String number,
    required int issueDate,
    required int expiry,
    required String notes,
    required List<DocumentField> customFields,
  }) async {
    final vault = _vault(handle);
    final list = _documents[vault]!;
    final i = list.indexWhere((d) => d.id == documentId);
    if (i < 0) throw StateError('not found');
    final old = list[i];
    final updated = VaultDocument(
      id: old.id,
      collectionId: old.collectionId,
      folderId: folderId,
      category: category,
      title: title,
      number: number,
      issueDate: issueDate,
      expiry: expiry,
      notes: notes,
      customFields: customFields,
      fileIds: _documentFiles[old.id] ?? const [],
      attachments: _documentAttachments(vault, old.id),
      deletedAt: old.deletedAt,
      createdAt: old.createdAt,
      updatedAt: _now(),
    );
    list[i] = updated;
    return updated;
  }

  @override
  Future<void> deleteDocument(int handle, String documentId) async {
    final vault = _vault(handle);
    final list = _documents[vault]!;
    final i = list.indexWhere((d) => d.id == documentId);
    if (i < 0) return;
    final d = list[i];
    list[i] = VaultDocument(
      id: d.id,
      collectionId: d.collectionId,
      folderId: d.folderId,
      category: d.category,
      title: d.title,
      number: d.number,
      issueDate: d.issueDate,
      expiry: d.expiry,
      notes: d.notes,
      customFields: d.customFields,
      fileIds: d.fileIds,
      attachments: d.attachments,
      deletedAt: _now(),
      createdAt: d.createdAt,
      updatedAt: _now(),
    );
  }

  @override
  Future<void> restoreDocument(int handle, String documentId) async {
    final vault = _vault(handle);
    final list = _documents[vault]!;
    final i = list.indexWhere((d) => d.id == documentId);
    if (i < 0) return;
    final d = list[i];
    list[i] = VaultDocument(
      id: d.id,
      collectionId: d.collectionId,
      folderId: d.folderId,
      category: d.category,
      title: d.title,
      number: d.number,
      issueDate: d.issueDate,
      expiry: d.expiry,
      notes: d.notes,
      customFields: d.customFields,
      fileIds: d.fileIds,
      attachments: _documentAttachments(vault, d.id),
      deletedAt: 0,
      createdAt: d.createdAt,
      updatedAt: _now(),
    );
  }

  @override
  Future<void> purgeDocument(int handle, String documentId) async {
    final vault = _vault(handle);
    final linked = List<String>.from(_documentFiles[documentId] ?? const []);
    _documents[vault]?.removeWhere((d) => d.id == documentId);
    _documentFiles.remove(documentId);
    for (final fileId in linked) {
      if (_linkedDocumentIds(fileId).isEmpty) {
        _files[vault]?.removeWhere((f) => f.id == fileId);
        _blobs.remove(fileId);
        _fileThumbnails.remove(fileId);
      }
    }
    final favs = _favourites[vault];
    favs?.removeWhere((f) => f.itemType == 'document' && f.itemId == documentId);
  }

  @override
  Future<void> attachDocumentFile(int handle, String documentId, String fileId) async {
    final vault = _vault(handle);
    final doc = _documents[vault]?.where((d) => d.id == documentId).firstOrNull;
    if (doc == null) throw StateError('not found');
    final file = _files[vault]?.where((f) => f.id == fileId && !f.isDeleted).firstOrNull;
    if (file == null) throw StateError('not found');
    if (file.collectionId != doc.collectionId) {
      throw StateError('file and document are in different collections');
    }
    final list = _documentFiles.putIfAbsent(documentId, () => []);
    if (!list.contains(fileId)) list.add(fileId);
  }

  @override
  Future<void> detachDocumentFile(int handle, String documentId, String fileId) async {
    _documentFiles[documentId]?.remove(fileId);
  }

  @override
  Future<VaultFile> importDocumentImage(
    int handle,
    String documentId,
    String name,
    String mimeType,
    Uint8List data,
  ) async {
    final vault = _vault(handle);
    final doc = _documents[vault]?.where((d) => d.id == documentId && !d.isDeleted).firstOrNull;
    if (doc == null) throw StateError('not found');
    final file = await importFile(handle, doc.collectionId, name, mimeType, data);
    await attachDocumentFile(handle, documentId, file.id);
    return file;
  }

  @override
  Future<List<ExpiringItem>> expiringItems(int handle, String collectionId, int withinDays) async {
    final now = _now();
    final cutoff = now + withinDays * 86400;
    final items = <ExpiringItem>[];
    for (final d in await listDocuments(handle, collectionId)) {
      if (d.expiry > 0 && d.expiry <= cutoff) {
        items.add(ExpiringItem(
          itemType: 'document',
          itemId: d.id,
          title: d.title,
          expiry: d.expiry,
          daysLeft: (d.expiry - now) ~/ 86400,
        ));
      }
    }
    for (final s in await listSecrets(handle, collectionId)) {
      if (s.expiry > 0 && s.expiry <= cutoff) {
        items.add(ExpiringItem(
          itemType: 'secret',
          itemId: s.id,
          title: s.title,
          expiry: s.expiry,
          daysLeft: (s.expiry - now) ~/ 86400,
        ));
      }
    }
    items.sort((a, b) => a.expiry.compareTo(b.expiry));
    return items;
  }

  static final Map<String, List<VaultLink>> _links = {};
  static final Map<String, Map<String, String>> _settings = {};
  static int _linkSeq = 1;

  String _linkId() => 'link${_linkSeq++}';

  (String, String) _normaliseLink(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) throw StateError('Invalid URL');
    final candidate = trimmed.contains('://') ? trimmed : 'https://$trimmed';
    var uri = Uri.tryParse(candidate);
    if (uri == null || uri.host.isEmpty) throw StateError('Invalid URL');
    if (uri.scheme != 'http' && uri.scheme != 'https') {
      throw StateError('Only http and https links are allowed');
    }
    final host = uri.host.toLowerCase();
    bool isYt(String h) =>
        h == 'youtube.com' || h == 'www.youtube.com' || h == 'm.youtube.com' || h == 'music.youtube.com' || h == 'youtu.be';
    String? videoId;
    if (host == 'youtu.be') {
      final segs = uri.pathSegments.where((s) => s.isNotEmpty).toList();
      if (segs.isNotEmpty && segs.first.length == 11) videoId = segs.first;
    } else if (host.endsWith('youtube.com')) {
      final segs = uri.pathSegments.where((s) => s.isNotEmpty).toList();
      if (segs.length >= 2 && ['shorts', 'embed', 'live'].contains(segs.first) && segs[1].length == 11) {
        videoId = segs[1];
      }
    }
    if (videoId != null) {
      return ('youtube_video', 'https://www.youtube.com/watch?v=$videoId');
    }
    if (isYt(host)) {
      if (uri.path == '/watch' && uri.queryParameters['v'] != null) {
        final v = uri.queryParameters['v']!;
        final t = uri.queryParameters['t'] ?? uri.queryParameters['start'];
        return ('youtube_video', 'https://www.youtube.com/watch?v=$v${t == null || t.isEmpty ? '' : '&t=$t'}');
      }
      if (uri.path == '/playlist' && uri.queryParameters['list'] != null) {
        return ('youtube_playlist', 'https://www.youtube.com/playlist?list=${uri.queryParameters['list']}');
      }
      final path = uri.path;
      if (path.startsWith('/@') || path.startsWith('/channel/') || path.startsWith('/c/') || path.startsWith('/user/')) {
        return ('youtube_channel', 'https://www.youtube.com${path.replaceAll(RegExp(r'/+$'), '')}/');
      }
      uri = uri.replace(scheme: 'https', host: 'www.youtube.com');
    }
    final params = Map<String, String>.from(uri.queryParameters)
      ..removeWhere((k, _) => k.toLowerCase().startsWith('utm_') || const ['fbclid', 'gclid', 'mc_cid', 'mc_eid', 'igshid', 'ref', 'ref_src'].contains(k.toLowerCase()));
    final keys = params.keys.toList()..sort();
    var path = uri.path.replaceAll(RegExp(r'/+$'), '');
    if (path.isEmpty) path = '/';
    final query = keys.isEmpty ? '' : '?${keys.map((k) => '$k=${Uri.encodeQueryComponent(params[k]!)}').join('&')}';
    return ('web_page', 'https://$host$path$query');
  }

  @override
  Future<List<VaultLink>> listLinks(int handle, String collectionId, {bool includeDeleted = false}) async {
    final vault = _vault(handle);
    return (_links[vault] ?? [])
        .where((l) => l.collectionId == collectionId && (includeDeleted || !l.isDeleted))
        .toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  }

  @override
  Future<VaultLink> addLink(
    int handle,
    String collectionId, {
    required String folderId,
    required String url,
    required String notes,
  }) async {
    final vault = _vault(handle);
    final (kind, normalised) = _normaliseLink(url);
    final list = _links.putIfAbsent(vault, () => []);
    if (list.any((l) => l.collectionId == collectionId && !l.isDeleted && l.url == normalised)) {
      throw StateError('This link is already saved');
    }
    final now = _now();
    final link = VaultLink(
      id: _linkId(),
      collectionId: collectionId,
      folderId: folderId,
      kind: kind,
      url: normalised,
      title: '',
      description: '',
      site: '',
      durationSecs: 0,
      publishedAt: '',
      playlist: const [],
      notes: notes,
      status: 'pending',
      hasThumbnail: false,
      deletedAt: 0,
      createdAt: now,
      updatedAt: now,
    );
    list.add(link);
    return link;
  }

  @override
  Future<VaultLink> updateLink(
    int handle,
    String linkId, {
    required String folderId,
    required String title,
    required String notes,
  }) async {
    final vault = _vault(handle);
    final list = _links[vault]!;
    final i = list.indexWhere((l) => l.id == linkId);
    if (i < 0) throw StateError('Link not found');
    final l = list[i];
    final updated = VaultLink(
      id: l.id,
      collectionId: l.collectionId,
      folderId: folderId,
      kind: l.kind,
      url: l.url,
      title: title,
      description: l.description,
      site: l.site,
      durationSecs: l.durationSecs,
      publishedAt: l.publishedAt,
      playlist: l.playlist,
      notes: notes,
      status: l.status,
      hasThumbnail: l.hasThumbnail,
      deletedAt: l.deletedAt,
      createdAt: l.createdAt,
      updatedAt: _now(),
    );
    list[i] = updated;
    return updated;
  }

  @override
  Future<VaultLink> enrichLink(int handle, String linkId) async {
    final vault = _vault(handle);
    if ((_settings[vault]?['fetch_link_metadata'] ?? 'true') == 'false') {
      throw StateError('metadata fetching is disabled');
    }
    final list = _links[vault]!;
    final i = list.indexWhere((l) => l.id == linkId);
    if (i < 0) throw StateError('Link not found');
    final l = list[i];
    final host = Uri.parse(l.url).host;
    final updated = VaultLink(
      id: l.id,
      collectionId: l.collectionId,
      folderId: l.folderId,
      kind: l.kind,
      url: l.url,
      title: l.title.isEmpty ? (l.kind.startsWith('youtube') ? 'YouTube ${linkKindLabel(l.kind).toLowerCase()}' : host) : l.title,
      description: l.description,
      site: l.site.isEmpty ? (l.kind.startsWith('youtube') ? 'YouTube' : host) : l.site,
      durationSecs: l.durationSecs,
      publishedAt: l.publishedAt,
      playlist: l.playlist,
      notes: l.notes,
      status: 'enriched',
      hasThumbnail: false,
      deletedAt: l.deletedAt,
      createdAt: l.createdAt,
      updatedAt: _now(),
    );
    list[i] = updated;
    return updated;
  }

  @override
  Future<void> deleteLink(int handle, String linkId) async {
    final list = _links[_vault(handle)]!;
    final i = list.indexWhere((l) => l.id == linkId);
    if (i < 0) throw StateError('Link not found');
    list[i] = _copyLink(list[i], deletedAt: _now());
  }

  @override
  Future<void> restoreLink(int handle, String linkId) async {
    final list = _links[_vault(handle)]!;
    final i = list.indexWhere((l) => l.id == linkId);
    if (i < 0) throw StateError('Link not found');
    list[i] = _copyLink(list[i], deletedAt: 0);
  }

  @override
  Future<void> purgeLink(int handle, String linkId) async {
    _links[_vault(handle)]?.removeWhere((l) => l.id == linkId);
  }

  VaultLink _copyLink(VaultLink l, {int? deletedAt}) => VaultLink(
        id: l.id,
        collectionId: l.collectionId,
        folderId: l.folderId,
        kind: l.kind,
        url: l.url,
        title: l.title,
        description: l.description,
        site: l.site,
        durationSecs: l.durationSecs,
        publishedAt: l.publishedAt,
        playlist: l.playlist,
        notes: l.notes,
        status: l.status,
        hasThumbnail: l.hasThumbnail,
        deletedAt: deletedAt ?? l.deletedAt,
        createdAt: l.createdAt,
        updatedAt: _now(),
      );

  @override
  Future<Uint8List> linkThumbnail(int handle, String linkId) async {
    throw StateError('No thumbnail stored');
  }

  @override
  Future<String> getSetting(int handle, String key, String defaultValue) async =>
      _settings[_vault(handle)]?[key] ?? defaultValue;

  @override
  Future<void> setSetting(int handle, String key, String value) async {
    _settings.putIfAbsent(_vault(handle), () => {})[key] = value;
  }

  static final Map<String, List<SmartFolder>> _smartFolders = {};
  static int _smartSeq = 1;

  List<GlobalSearchHit> _allItems(int handle) {
    final vault = _vault(handle);
    final names = {for (final c in _collections[vault] ?? []) c.id: c.name};
    final out = <GlobalSearchHit>[];
    for (final n in _notes[vault] ?? <VaultNote>[]) {
      if (n.isDeleted) continue;
      out.add(GlobalSearchHit(
        itemType: 'note',
        itemId: n.id,
        title: n.title,
        collectionId: n.collectionId,
        collectionName: names[n.collectionId] ?? '',
        createdAt: n.createdAt,
        updatedAt: n.updatedAt,
      ));
    }
    for (final f in _files[vault] ?? <VaultFile>[]) {
      if (f.isDeleted) continue;
      if (_isLinkedToDocument(f.id)) continue;
      out.add(GlobalSearchHit(
        itemType: 'file',
        itemId: f.id,
        title: f.name,
        collectionId: f.collectionId,
        collectionName: names[f.collectionId] ?? '',
        createdAt: f.createdAt,
        updatedAt: f.updatedAt,
      ));
    }
    for (final d in _documents[vault] ?? <VaultDocument>[]) {
      if (d.isDeleted) continue;
      out.add(GlobalSearchHit(
        itemType: 'document',
        itemId: d.id,
        title: d.title,
        collectionId: d.collectionId,
        collectionName: names[d.collectionId] ?? '',
        createdAt: d.createdAt,
        updatedAt: d.updatedAt,
      ));
    }
    for (final s in _secrets[vault] ?? <VaultSecret>[]) {
      if (s.isDeleted) continue;
      out.add(GlobalSearchHit(
        itemType: 'secret',
        itemId: s.id,
        title: s.title,
        collectionId: s.collectionId,
        collectionName: names[s.collectionId] ?? '',
        createdAt: s.createdAt,
        updatedAt: s.updatedAt,
      ));
    }
    for (final l in _links[vault] ?? <VaultLink>[]) {
      if (l.isDeleted) continue;
      out.add(GlobalSearchHit(
        itemType: 'link',
        itemId: l.id,
        title: l.displayTitle,
        collectionId: l.collectionId,
        collectionName: names[l.collectionId] ?? '',
        createdAt: l.createdAt,
        updatedAt: l.updatedAt,
      ));
    }
    return out;
  }

  List<GlobalSearchHit> _filterItems(
    List<GlobalSearchHit> items, {
    required String query,
    List<String> itemTypes = const [],
    List<String> collectionIds = const [],
    List<String> tagIds = const [],
    int updatedAfter = 0,
    int updatedBefore = 0,
    bool favouritesOnly = false,
    int handle = 0,
  }) {
    final q = query.trim().toLowerCase();
    final favs = _favourites[_vault(handle)] ?? [];
    final tags = _itemTags[_vault(handle)] ?? [];
    return items.where((h) {
      if (q.isNotEmpty && !h.title.toLowerCase().contains(q)) return false;
      if (itemTypes.isNotEmpty && !itemTypes.contains(h.itemType)) return false;
      if (collectionIds.isNotEmpty && !collectionIds.contains(h.collectionId)) return false;
      if (updatedAfter > 0 && h.updatedAt < updatedAfter) return false;
      if (updatedBefore > 0 && h.updatedAt > updatedBefore) return false;
      if (favouritesOnly && !favs.any((f) => f.itemType == h.itemType && f.itemId == h.itemId)) return false;
      if (tagIds.isNotEmpty &&
          !tags.any((t) => t.itemType == h.itemType && t.itemId == h.itemId && tagIds.contains(t.tagId))) {
        return false;
      }
      return true;
    }).toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  }

  @override
  Future<List<GlobalSearchHit>> searchGlobal(
    int handle, {
    required String query,
    List<String> itemTypes = const [],
    List<String> collectionIds = const [],
    List<String> tagIds = const [],
    int updatedAfter = 0,
    int updatedBefore = 0,
    bool favouritesOnly = false,
  }) async =>
      _filterItems(
        _allItems(handle),
        query: query,
        itemTypes: itemTypes,
        collectionIds: collectionIds,
        tagIds: tagIds,
        updatedAfter: updatedAfter,
        updatedBefore: updatedBefore,
        favouritesOnly: favouritesOnly,
        handle: handle,
      );

  @override
  Future<List<GlobalSearchHit>> recentItems(int handle, int limit) async {
    final items = _allItems(handle)..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return items.take(limit).toList();
  }

  @override
  Future<List<SmartFolder>> listSmartFolders(int handle, String collectionId) async =>
      List<SmartFolder>.from(
        (_smartFolders[_vault(handle)] ?? []).where((f) => f.collectionId == collectionId),
      );

  @override
  Future<SmartFolder> createSmartFolder(
    int handle,
    String collectionId, {
    required String name,
    required String query,
    required List<String> types,
    required List<String> tagIds,
    required int days,
    required bool favouritesOnly,
  }) async {
    final folder = SmartFolder(
      id: 'smart${_smartSeq++}',
      collectionId: collectionId,
      name: name,
      query: query,
      types: types,
      tagIds: tagIds,
      days: days,
      favouritesOnly: favouritesOnly,
      createdAt: _now(),
    );
    _smartFolders.putIfAbsent(_vault(handle), () => []).add(folder);
    return folder;
  }

  @override
  Future<void> deleteSmartFolder(int handle, String smartFolderId) async {
    _smartFolders[_vault(handle)]?.removeWhere((f) => f.id == smartFolderId);
  }

  @override
  Future<List<GlobalSearchHit>> runSmartFolder(int handle, String smartFolderId) async {
    final folder = (_smartFolders[_vault(handle)] ?? []).firstWhere(
      (f) => f.id == smartFolderId,
      orElse: () => throw StateError('Smart folder not found'),
    );
    final cutoff = folder.days > 0 ? _now() - folder.days * 86400 : 0;
    return _filterItems(
      _allItems(handle),
      query: folder.query,
      itemTypes: folder.types,
      collectionIds: [folder.collectionId],
      tagIds: folder.tagIds,
      updatedAfter: cutoff,
      favouritesOnly: folder.favouritesOnly,
      handle: handle,
    );
  }

  static final Map<String, List<VaultReminder>> _reminders = {};
  static int _reminderSeq = 1;

  (String, String) _normaliseReminderText(
    String vault,
    String collectionId,
    String title,
    String note,
    int remindAt,
    String itemType,
    String itemId,
  ) {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty) throw StateError('reminder title is required');
    if (cleanTitle.length > 200) throw StateError('reminder title is too long');
    final cleanNote = note.trim();
    if (cleanNote.length > 5000) throw StateError('reminder note is too long');
    if (remindAt <= 0) throw StateError('reminder time is required');
    if (itemType.isNotEmpty) {
      if (!const ['file', 'note', 'document', 'secret', 'link'].contains(itemType)) {
        throw StateError('reminder link item type is not supported');
      }
      if (itemId.isEmpty) throw StateError('reminder link item is missing');
      if (_collectionOfItem(vault, itemType, itemId) != collectionId) {
        throw StateError('reminder link item is not in this collection');
      }
    }
    return (cleanTitle, cleanNote);
  }

  List<VaultReminder> _sortedReminders(String vault, String collectionId) {
    final list = (_reminders[vault] ?? const <VaultReminder>[])
        .where((r) => r.collectionId == collectionId)
        .toList();
    list.sort((a, b) {
      if (a.done != b.done) return a.done ? 1 : -1;
      final byTime = a.remindAt.compareTo(b.remindAt);
      if (byTime != 0) return byTime;
      return a.createdAt.compareTo(b.createdAt);
    });
    return list;
  }

  @override
  Future<List<VaultReminder>> listReminders(int handle, String collectionId) async {
    final vault = _vault(handle);
    return List<VaultReminder>.from(_sortedReminders(vault, collectionId));
  }

  @override
  Future<VaultReminder> createReminder(
    int handle,
    String collectionId, {
    required String title,
    required String note,
    required int remindAt,
    required String itemType,
    required String itemId,
  }) async {
    final vault = _vault(handle);
    final clean = _normaliseReminderText(vault, collectionId, title, note, remindAt, itemType, itemId);
    final now = _now();
    final reminder = VaultReminder(
      id: 'rem${_reminderSeq++}',
      collectionId: collectionId,
      title: clean.$1,
      note: clean.$2,
      remindAt: remindAt,
      itemType: itemType,
      itemId: itemId,
      done: false,
      createdAt: now,
      updatedAt: now,
    );
    _reminders.putIfAbsent(vault, () => []).add(reminder);
    return reminder;
  }

  @override
  Future<VaultReminder> updateReminder(
    int handle,
    String reminderId, {
    required String title,
    required String note,
    required int remindAt,
    required String itemType,
    required String itemId,
    required bool done,
  }) async {
    final vault = _vault(handle);
    final list = _reminders[vault] ?? <VaultReminder>[];
    final i = list.indexWhere((r) => r.id == reminderId);
    if (i < 0) throw StateError('not found');
    final existing = list[i];
    final clean = _normaliseReminderText(
      vault,
      existing.collectionId,
      title,
      note,
      remindAt,
      itemType,
      itemId,
    );
    final updated = VaultReminder(
      id: existing.id,
      collectionId: existing.collectionId,
      title: clean.$1,
      note: clean.$2,
      remindAt: remindAt,
      itemType: itemType,
      itemId: itemId,
      done: done,
      createdAt: existing.createdAt,
      updatedAt: _now(),
    );
    list[i] = updated;
    return updated;
  }

  @override
  Future<VaultReminder> setReminderDone(int handle, String reminderId, bool done) async {
    final vault = _vault(handle);
    final list = _reminders[vault] ?? <VaultReminder>[];
    final i = list.indexWhere((r) => r.id == reminderId);
    if (i < 0) throw StateError('not found');
    final existing = list[i];
    final updated = VaultReminder(
      id: existing.id,
      collectionId: existing.collectionId,
      title: existing.title,
      note: existing.note,
      remindAt: existing.remindAt,
      itemType: existing.itemType,
      itemId: existing.itemId,
      done: done,
      createdAt: existing.createdAt,
      updatedAt: _now(),
    );
    list[i] = updated;
    return updated;
  }

  @override
  Future<void> deleteReminder(int handle, String reminderId) async {
    final vault = _vault(handle);
    _reminders[vault]?.removeWhere((r) => r.id == reminderId);
  }

  static final Map<String, List<int>> _biometricSecrets = {};

  @override
  Future<Uint8List> biometricEnroll(int handle) async {
    final vault = _sessionVault[handle]!;
    final secret = Uint8List.fromList(
      List.generate(32, (i) => (i * 7 + DateTime.now().microsecond) % 256),
    );
    _biometricSecrets[vault] = secret;
    return Uint8List.fromList(secret);
  }

  @override
  Future<bool> biometricEnrolled(String path) async => _biometricSecrets.containsKey(path);

  @override
  Future<void> biometricDisable(int handle) async {
    final path = _sessionVault[handle];
    if (path == null) throw StateError('vault is locked');
    _biometricSecrets.remove(path);
  }

  @override
  Future<int> unlockWithBiometric(String path, Uint8List secret) async {
    final stored = _biometricSecrets[path];
    if (stored == null || stored.length != secret.length) {
      throw StateError('invalid credentials');
    }
    for (var i = 0; i < stored.length; i++) {
      if (stored[i] != secret[i]) throw StateError('invalid credentials');
    }
    final handle = _nextId++;
    _sessionVault[handle] = path;
    return handle;
  }
}
