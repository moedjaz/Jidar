import 'dart:typed_data';

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../backend.dart';
import '../models.dart';

enum VaultSection { files, notes, documents, secrets, expiring, favourites, deleted, search, settings }

enum ItemViewMode { list, grid }

/// Application state for one vault window. All cryptography happens in the backend;
/// this controller only drives the UI and the auto-lock timer.
class VaultController extends ChangeNotifier {
  VaultController({
    required this.backend,
    required this.vaultPath,
    this.autoLockSeconds = 300,
    this.appearance = ThemeMode.system,
  });

  final VaultBackend backend;
  final String vaultPath;

  bool _initializing = true;
  bool _hasVault = false;
  bool _onboarding = false;
  int? _handle;
  String? _error;
  bool _busy = false;

  List<VaultCollection> _collections = [];
  VaultCollection? _current;
  List<VaultFile> _files = [];
  List<VaultNote> _notes = [];
  List<VaultNote> _deletedNotes = [];
  List<VaultFile> _deletedFiles = [];
  List<VaultFolder> _folders = [];
  List<Favourite> _favourites = [];
  List<VaultTag> _tags = [];
  List<NoteTag> _noteTags = [];
  List<VaultSecret> _secrets = [];
  List<VaultSecret> _deletedSecrets = [];
  List<ItemTag> _itemTags = [];
  List<VaultDocument> _documents = [];
  List<VaultDocument> _deletedDocuments = [];
  List<ExpiringItem> _expiringItems = [];
  List<SearchResult> _searchHits = [];
  StorageUsage? _usage;

  VaultSection _section = VaultSection.files;
  ItemViewMode _viewMode = ItemViewMode.list;
  ThemeMode appearance;
  int autoLockSeconds;
  Timer? _autoLockTimer;

  bool get initializing => _initializing;
  bool get hasVault => _hasVault;

  /// True while the onboarding flow is still showing the freshly created vault.
  bool get onboarding => _onboarding;
  bool get unlocked => _handle != null;
  String? get error => _error;
  bool get busy => _busy;
  List<VaultCollection> get collections => _collections;
  VaultCollection? get currentCollection => _current;
  List<VaultFile> get files => _files;
  List<VaultNote> get notes => _notes;
  List<VaultFile> get deletedFiles => _deletedFiles;
  List<VaultNote> get deletedNotes => _deletedNotes;
  List<VaultFolder> get folders => _folders;
  List<Favourite> get favourites => _favourites;
  List<VaultTag> get tags => _tags;
  List<NoteTag> get noteTags => _noteTags;

  Set<String> tagsForNote(String noteId) =>
      _noteTags.where((nt) => nt.noteId == noteId).map((nt) => nt.tagId).toSet();

  List<VaultSecret> get secrets => _secrets;
  List<VaultSecret> get deletedSecrets => _deletedSecrets;
  List<ItemTag> get itemTags => _itemTags;
  List<VaultDocument> get documents => _documents;
  List<VaultDocument> get deletedDocuments => _deletedDocuments;
  List<ExpiringItem> get expiringItems => _expiringItems;

  Set<String> tagsForItem(String itemType, String itemId) => _itemTags
      .where((t) => t.itemType == itemType && t.itemId == itemId)
      .map((t) => t.tagId)
      .toSet();
  List<SearchResult> get searchHits => _searchHits;
  StorageUsage? get usage => _usage;
  VaultSection get section => _section;
  ItemViewMode get viewMode => _viewMode;


  Future<void> init() async {
    _hasVault = await backend.vaultExists(vaultPath);
    _initializing = false;
    notifyListeners();
  }

  void setError(String? message) {
    _error = message;
    notifyListeners();
  }

  void setAppearance(ThemeMode mode) {
    appearance = mode;
    notifyListeners();
  }

  void setAutoLockSeconds(int seconds) {
    autoLockSeconds = seconds;
    _resetAutoLock();
    notifyListeners();
  }

  /// Creates the vault and returns its one-time recovery phrase.
  Future<String?> createVault(String passphrase) async {
    _busy = true;
    _error = null;
    notifyListeners();
    try {
      final phrase = await backend.createVault(vaultPath, passphrase);
      _hasVault = true;
      _onboarding = true;
      _busy = false;
      notifyListeners();
      return phrase;
    } catch (e) {
      _error = _friendly(e);
      _busy = false;
      notifyListeners();
      return null;
    }
  }

  Future<bool> unlock(String passphrase) async {
    _busy = true;
    _error = null;
    notifyListeners();
    try {
      _handle = await backend.unlock(vaultPath, passphrase);
      await _afterUnlock();
      return true;
    } catch (e) {
      _error = _friendly(e);
      _busy = false;
      notifyListeners();
      return false;
    }
  }

  Future<bool> unlockWithRecovery(String phrase) async {
    _busy = true;
    _error = null;
    notifyListeners();
    try {
      _handle = await backend.unlockWithRecovery(vaultPath, phrase);
      await _afterUnlock();
      return true;
    } catch (e) {
      _error = _friendly(e);
      _busy = false;
      notifyListeners();
      return false;
    }
  }

  Future<void> _afterUnlock() async {
    _onboarding = false;
    _section = VaultSection.files;
    _collections = await backend.listCollections(_handle!);
    _current = _collections.isEmpty ? null : _collections.first;
    await _loadCurrent();
    _busy = false;
    _resetAutoLock();
    notifyListeners();
  }

  Future<void> lock() async {
    final handle = _handle;
    _autoLockTimer?.cancel();
    _handle = null;
    _current = null;
    _collections = [];
    _files = [];
    _notes = [];
    _deletedFiles = [];
    _deletedNotes = [];
    _secrets = [];
    _deletedSecrets = [];
    _itemTags = [];
    _folders = [];
    _favourites = [];
    _searchHits = [];
    _usage = null;
    _error = null;
    notifyListeners();
    if (handle != null) {
      try {
        await backend.lock(handle);
      } catch (_) {}
    }
  }

  /// Resets the inactivity timer; called on user interaction.
  void touch() => _resetAutoLock();

  void _resetAutoLock() {
    _autoLockTimer?.cancel();
    if (_handle == null || autoLockSeconds <= 0) return;
    _autoLockTimer = Timer(Duration(seconds: autoLockSeconds), () {
      if (_handle != null) lock();
    });
  }

  void selectSection(VaultSection section) {
    _section = section;
    notifyListeners();
  }

  void setViewMode(ItemViewMode mode) {
    _viewMode = mode;
    notifyListeners();
  }

  Future<void> selectCollection(String id) async {
    _current = _collections.firstWhere((c) => c.id == id);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> refresh() async {
    if (_handle == null) return;
    _collections = await backend.listCollections(_handle!);
    if (_current != null) {
      _current = _collections.where((c) => c.id == _current!.id).firstOrNull ?? (_collections.firstOrNull);
    }
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> _loadCurrent() async {
    final handle = _handle;
    final collection = _current;
    if (handle == null || collection == null) {
      _files = [];
      _notes = [];
      _folders = [];
      _favourites = [];
      _usage = null;
      return;
    }
    _files = await backend.listFiles(handle, collection.id);
    _notes = await backend.listNotes(handle, collection.id);
    _deletedFiles = await backend.listFiles(handle, collection.id, includeDeleted: true)
        .then((all) => all.where((f) => f.isDeleted).toList());
    _deletedNotes = await backend.listNotes(handle, collection.id, includeDeleted: true)
        .then((all) => all.where((n) => n.isDeleted).toList());
    _secrets = await backend.listSecrets(handle, collection.id);
    _deletedSecrets = await backend.listSecrets(handle, collection.id, includeDeleted: true).then((all) => all.where((s) => s.isDeleted).toList());
    _itemTags = await backend.listItemTags(handle, collection.id);
    _documents = await backend.listDocuments(handle, collection.id);
    _deletedDocuments = await backend.listDocuments(handle, collection.id, includeDeleted: true).then((all) => all.where((d) => d.isDeleted).toList());
    _expiringItems = await backend.expiringItems(handle, collection.id, 30);
    _tags = await backend.listTags(handle, collection.id);
    _noteTags = await backend.listNoteTags(handle, collection.id);
    _usage = await backend.storageUsage(handle, collection.id);
  }

  Future<void> createCollection(String name, String icon, String colour) async {
    final handle = _handle;
    if (handle == null) return;
    final created = await backend.createCollection(handle, name, icon, colour, _collections.length);
    _collections = [..._collections, created];
    _current = created;
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> renameCollection(String id, String name) async {
    final handle = _handle;
    if (handle == null) return;
    await backend.renameCollection(handle, id, name);
    await refresh();
  }

  Future<VaultFile?> importFile(String name, String mimeType, Uint8List data) async {
    final handle = _handle;
    final collection = _current;
    if (handle == null || collection == null) return null;
    final file = await backend.importFile(handle, collection.id, name, mimeType, data);
    await _loadCurrent();
    notifyListeners();
    return file;
  }

  Future<void> createDocument({
    required String category,
    required String title,
    required String number,
    required int issueDate,
    required int expiry,
    required String notes,
    required List<DocumentField> customFields,
    String folderId = '',
  }) async {
    final handle = _handle;
    final collection = _current;
    if (handle == null || collection == null) return;
    await backend.createDocument(
      handle,
      collection.id,
      folderId: folderId,
      category: category,
      title: title,
      number: number,
      issueDate: issueDate,
      expiry: expiry,
      notes: notes,
      customFields: customFields,
    );
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> updateDocument(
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
    await backend.updateDocument(
      _handle!,
      documentId,
      folderId: folderId,
      category: category,
      title: title,
      number: number,
      issueDate: issueDate,
      expiry: expiry,
      notes: notes,
      customFields: customFields,
    );
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> deleteDocument(String documentId) async {
    await backend.deleteDocument(_handle!, documentId);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> restoreDocument(String documentId) async {
    await backend.restoreDocument(_handle!, documentId);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> purgeDocument(String documentId) async {
    await backend.purgeDocument(_handle!, documentId);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> attachDocumentFile(String documentId, String fileId) async {
    await backend.attachDocumentFile(_handle!, documentId, fileId);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> detachDocumentFile(String documentId, String fileId) async {
    await backend.detachDocumentFile(_handle!, documentId, fileId);
    await _loadCurrent();
    notifyListeners();
  }

  Future<Uint8List> readFile(String fileId) async {
    return backend.readFile(_handle!, fileId);
  }

  Future<void> renameFile(String fileId, String name) async {
    await backend.renameFile(_handle!, fileId, name);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> deleteFile(String fileId) async {
    await backend.deleteFile(_handle!, fileId);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> restoreFile(String fileId) async {
    await backend.restoreFile(_handle!, fileId);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> purgeFile(String fileId) async {
    await backend.purgeFile(_handle!, fileId);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> exportFile(String fileId, String destination) async {
    await backend.exportFile(_handle!, fileId, destination);
  }

  Future<void> createFolder(String name) async {
    final handle = _handle;
    final collection = _current;
    if (handle == null || collection == null) return;
    await backend.createFolder(handle, collection.id, '', name);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> createNote() async {
    final handle = _handle;
    final collection = _current;
    if (handle == null || collection == null) return;
    await backend.createNote(handle, collection.id, 'Untitled note', '');
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> updateNote(String noteId, String title, String body) async {
    await backend.updateNote(_handle!, noteId, title, body);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> deleteNote(String noteId) async {
    await backend.deleteNote(_handle!, noteId);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> createTag(String name, String colour) async {
    final handle = _handle;
    final collection = _current;
    if (handle == null || collection == null) return;
    await backend.createTag(handle, collection.id, name, colour);
    _tags = await backend.listTags(handle, collection.id);
    notifyListeners();
  }

  Future<void> deleteTag(String tagId) async {
    final handle = _handle;
    final collection = _current;
    if (handle == null || collection == null) return;
    await backend.deleteTag(handle, tagId);
    _tags = await backend.listTags(handle, collection.id);
    _noteTags = await backend.listNoteTags(handle, collection.id);
    notifyListeners();
  }

  Future<void> toggleNoteTag(String noteId, String tagId) async {
    final handle = _handle;
    final collection = _current;
    if (handle == null || collection == null) return;
    final attached = tagsForNote(noteId).contains(tagId);
    if (attached) {
      await backend.removeNoteTag(handle, noteId, tagId);
    } else {
      await backend.addNoteTag(handle, noteId, tagId);
    }
    _noteTags = await backend.listNoteTags(handle, collection.id);
    notifyListeners();
  }

  Future<void> toggleItemTag(String itemType, String itemId, String tagId) async {
    final handle = _handle;
    final collection = _current;
    if (handle == null || collection == null) return;
    if (tagsForItem(itemType, itemId).contains(tagId)) {
      await backend.removeItemTag(handle, itemType, itemId, tagId);
    } else {
      await backend.addItemTag(handle, itemType, itemId, tagId);
    }
    _itemTags = await backend.listItemTags(handle, collection.id);
    _noteTags = await backend.listNoteTags(handle, collection.id);
    notifyListeners();
  }

  Future<VaultSecret?> createSecret({
    required String kind,
    required String title,
    required String username,
    required String value,
    required String url,
    required String notes,
    required int expiry,
    String folderId = '',
  }) async {
    final handle = _handle;
    final collection = _current;
    if (handle == null || collection == null) return null;
    final created = await backend.createSecret(
      handle,
      collection.id,
      folderId: folderId,
      kind: kind,
      title: title,
      username: username,
      value: value,
      url: url,
      notes: notes,
      expiry: expiry,
    );
    await _loadCurrent();
    notifyListeners();
    return created;
  }

  Future<void> updateSecret(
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
    await backend.updateSecret(
      _handle!,
      secretId,
      folderId: folderId,
      kind: kind,
      title: title,
      username: username,
      value: value,
      url: url,
      notes: notes,
      expiry: expiry,
    );
    await _loadCurrent();
    notifyListeners();
  }

  Future<String> revealSecret(String secretId, String passphrase) =>
      backend.revealSecret(_handle!, secretId, passphrase);

  Future<void> deleteSecret(String secretId) async {
    await backend.deleteSecret(_handle!, secretId);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> restoreSecret(String secretId) async {
    await backend.restoreSecret(_handle!, secretId);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> purgeSecret(String secretId) async {
    await backend.purgeSecret(_handle!, secretId);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> renameFolder(String folderId, String name) async {
    await backend.renameFolder(_handle!, folderId, name);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> deleteFolder(String folderId) async {
    await backend.deleteFolder(_handle!, folderId);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> moveFile(String fileId, String folderId) async {
    await backend.moveFile(_handle!, fileId, folderId);
    await _loadCurrent();
    notifyListeners();
  }

  Future<BackupInfo> createBackup(String destination) =>
      backend.createBackup(_handle!, destination);

  Future<BackupSummary> verifyBackup(String path, String passphrase) =>
      backend.verifyBackup(path, passphrase);

  Future<BackupSummary> verifyBackupWithRecovery(String path, String phrase) =>
      backend.verifyBackupWithRecovery(path, phrase);

  Future<BackupSummary> restoreBackup(String path, String destination, String passphrase) =>
      backend.restoreBackup(path, destination, passphrase);

  Future<BackupSummary> restoreBackupWithRecovery(
    String path,
    String destination,
    String phrase,
  ) =>
      backend.restoreBackupWithRecovery(path, destination, phrase);

  Future<void> restoreNote(String noteId) async {
    await backend.restoreNote(_handle!, noteId);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> purgeNote(String noteId) async {
    await backend.purgeNote(_handle!, noteId);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> runSearch(String query) async {
    final handle = _handle;
    final collection = _current;
    if (handle == null || collection == null) return;
    _searchHits = query.trim().isEmpty ? [] : await backend.search(handle, collection.id, query.trim());
    notifyListeners();
  }

  Future<bool> isFavourite(String itemType, String itemId) async {
    return _favourites.any((f) => f.itemType == itemType && f.itemId == itemId);
  }

  Future<void> toggleFavourite(String itemType, String itemId) async {
    final handle = _handle;
    final collection = _current;
    if (handle == null || collection == null) return;
    if (_favourites.any((f) => f.itemType == itemType && f.itemId == itemId)) {
      await backend.removeFavourite(handle, itemType, itemId);
    } else {
      await backend.addFavourite(handle, collection.id, itemType, itemId);
    }
    _favourites = await backend.listFavourites(handle, collection.id);
    notifyListeners();
  }

  Future<bool> changePassphrase(String newPassphrase) async {
    final handle = _handle;
    if (handle == null) return false;
    try {
      await backend.changePassphrase(handle, newPassphrase);
      return true;
    } catch (e) {
      _error = _friendly(e);
      notifyListeners();
      return false;
    }
  }

  String _friendly(Object e) {
    final text = e.toString();
    if (text.contains('InvalidCredentials') || text.contains('invalid credentials')) {
      return 'Incorrect passphrase.';
    }
    if (text.contains('InvalidRecoveryPhrase') || text.contains('invalid recovery phrase')) {
      return 'That recovery phrase is not valid.';
    }
    if (text.contains('vault is locked')) return 'The vault is locked.';
    return text.replaceFirst('StateError: ', '');
  }

  @override
  void dispose() {
    _autoLockTimer?.cancel();
    super.dispose();
  }
}
