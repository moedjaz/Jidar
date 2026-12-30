import 'dart:io';
import 'dart:typed_data';

import 'dart:async';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../platform/android_bridge.dart';
import '../platform/platform_bridge.dart';

import '../appearance_store.dart';
import '../backend.dart';
import '../collection_seeds.dart';
import '../models.dart';

enum VaultSection { files, notes, documents, secrets, links, expiring, favourites, smart, recent, deleted, search, settings }

enum ItemViewMode { list, grid }

/// Application state for one vault window. All cryptography happens in the backend;
/// this controller only drives the UI and the auto-lock timer.
class VaultController extends ChangeNotifier with WidgetsBindingObserver {
  VaultController({
    required this.backend,
    required this.vaultPath,
    this.autoLockSeconds = 300,
    ThemeMode? appearance,
    this.appearanceStore,
  }) : appearance = appearance ?? appearanceStore?.load() ?? ThemeMode.system {
    WidgetsBinding.instance.addObserver(this);
    PlatformBridge.ensureInitialized();
    PlatformBridge.onEvent = _onNativeEvent;
    AndroidBridge.ensureInitialized();
    AndroidBridge.onSharedText = (text) {
      if (_handle != null) {
        _pendingSharedLink = text;
        notifyListeners();
      }
    };
    AndroidBridge.onEvent = (event) {
      // Screen-off and leaving the app for another task always lock, even
      // while a system file picker launched by Jidar is open.
      if ((event == 'screenOff' || event == 'userLeft') && _handle != null) {
        lock();
      }
    };
  }

  final VaultBackend backend;
  final String vaultPath;
  final AppearanceStore? appearanceStore;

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
  List<VaultLink> _links = [];
  List<VaultLink> _deletedLinks = [];
  bool _fetchLinkMetadata = true;
  final Map<String, Uint8List?> _linkThumbnails = {};
  List<GlobalSearchHit> _globalHits = [];
  List<GlobalSearchHit> _recentItems = [];
  List<SmartFolder> _smartFolders = [];
  List<GlobalSearchHit> _smartHits = [];
  String? _activeSmartFolderId;
  String _globalQuery = '';
  final Set<String> _globalTypes = {};
  final Set<String> _globalTagIds = {};
  String _globalCollection = '';
  int _globalDays = 0;
  bool _globalFavouritesOnly = false;
  int _clipboardClearSeconds = 30;
  bool _hideFromCapture = true;
  bool _notificationTitles = false;
  String? _pendingSharedLink;
  bool _unlockedWithRecovery = false;
  int _nativePickerDepth = 0;
  String? _activity;
  bool _expiryReminders = true;
  bool _trayEnabled = false;
  bool _helloEnrolled = false;
  bool _helloAvailable = false;
  Timer? _clipboardTimer;
  String? _lastClipboard;
  String? _lastExpiryNotice;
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
  List<VaultLink> get links => _links;
  List<VaultLink> get deletedLinks => _deletedLinks;
  bool get fetchLinkMetadata => _fetchLinkMetadata;
  List<GlobalSearchHit> get globalHits => _globalHits;
  List<GlobalSearchHit> get recentItems => _recentItems;
  List<SmartFolder> get smartFolders => _smartFolders;
  List<GlobalSearchHit> get smartHits => _smartHits;
  String? get activeSmartFolderId => _activeSmartFolderId;
  String get globalQuery => _globalQuery;
  Set<String> get globalTypes => _globalTypes;
  Set<String> get globalTagIds => _globalTagIds;
  String get globalCollection => _globalCollection;
  int get globalDays => _globalDays;
  bool get globalFavouritesOnly => _globalFavouritesOnly;
  int get clipboardClearSeconds => _clipboardClearSeconds;
  bool get hideFromCapture => _hideFromCapture;
  bool get expiryReminders => _expiryReminders;
  bool get trayEnabled => _trayEnabled;
  bool get helloEnrolled => _helloEnrolled;
  bool get helloAvailable => _helloAvailable;
  bool get notificationTitles => _notificationTitles;
  String? get pendingSharedLink => _pendingSharedLink;
  bool get unlockedWithRecovery => _unlockedWithRecovery;

  /// True on platforms with a system biometric/Hello unlock (Windows, Android).
  bool get biometricSupported => Platform.isWindows || Platform.isAndroid;
  String get biometricLabel => Platform.isWindows ? 'Windows Hello' : 'Biometric unlock';
  bool get biometricEnrolled => _helloEnrolled;

  Set<String> tagsForItem(String itemType, String itemId) => _itemTags
      .where((t) => t.itemType == itemType && t.itemId == itemId)
      .map((t) => t.tagId)
      .toSet();
  List<SearchResult> get searchHits => _searchHits;
  StorageUsage? get usage => _usage;
  VaultSection get section => _section;
  ItemViewMode get viewMode => _viewMode;


  Future<void> init() async {
    // Capture protection is on from the moment the window exists, so the
    // recovery phrase shown during onboarding is never capturable.
    await PlatformBridge.setCaptureProtection(true);
    _hasVault = await backend.vaultExists(vaultPath);
    _initializing = false;
    _helloAvailable = Platform.isAndroid
        ? await AndroidBridge.biometricAvailable()
        : await PlatformBridge.helloAvailable();
    if (_hasVault) {
      try {
        final hasNativeKey = Platform.isAndroid
            ? await AndroidBridge.biometricHasKey(vaultPath)
            : await PlatformBridge.helloHasKey(vaultPath);
        _helloEnrolled = await backend.biometricEnrolled(vaultPath) && hasNativeKey;
      } catch (_) {
        _helloEnrolled = false;
      }
    }
    notifyListeners();
  }

  /// Leaving the app (backgrounding on Android, minimising or hiding on the
  /// desktop) locks the vault at once. A system file picker pauses the Android
  /// activity without backgrounding it, so that pause is skipped; screen-off
  /// still locks through the native event.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      if (_handle != null && !nativePickerOpen) {
        lock();
      }
    }
  }

  /// Locks immediately when Windows locks the session or the machine sleeps/wakes.
  void _onNativeEvent(String event) {
    if (event == 'sessionLocked' ||
        event == 'suspended' ||
        event == 'resumed' ||
        event == 'trayHidden') {
      if (_handle != null) lock();
    }
  }

  void setError(String? message) {
    _error = message;
    notifyListeners();
  }

  void setAppearance(ThemeMode mode) {
    appearance = mode;
    appearanceStore?.save(mode);
    notifyListeners();
  }

  /// Flips light and dark from the current resolved brightness. System mode
  /// becomes the opposite explicit mode so one tap always changes the look.
  void toggleAppearance(Brightness current) {
    setAppearance(current == Brightness.dark ? ThemeMode.light : ThemeMode.dark);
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
      _error = friendlyError(e);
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
      _error = friendlyError(e);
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
      _error = friendlyError(e);
      _busy = false;
      notifyListeners();
      return false;
    }
  }

  Future<void> _afterUnlock() async {
    _onboarding = false;
    _section = VaultSection.files;
    _collections = await seedPrebuiltCollections(backend, _handle!);
    _current = _collections.isEmpty ? null : _collections.first;
    await _loadCurrent();
    _unlockedWithRecovery = await backend.sessionUnlockedWithRecovery(_handle!);
    if (Platform.isAndroid) {
      // A shared URL is untrusted input: hold it for confirmation, never save
      // or fetch it automatically.
      final shared = await AndroidBridge.takeSharedText();
      if (shared != null && shared.isNotEmpty) {
        _pendingSharedLink = shared;
      }
    }
    _busy = false;
    _resetAutoLock();
    notifyListeners();
  }

  /// True while a system file picker (SAF) is open on top of Jidar. Android
  /// pauses the activity for the picker; that pause must not lock the vault.
  bool get nativePickerOpen => _nativePickerDepth > 0;

  /// A short label for a long-running operation (import, export, backup), or
  /// null when nothing is in progress. The shell shows it as a progress banner.
  String? get activity => _activity;

  Future<T> _tracked<T>(String label, Future<T> Function() action) async {
    _activity = label;
    notifyListeners();
    try {
      return await action();
    } finally {
      _activity = null;
      notifyListeners();
    }
  }

  void beginNativePicker() {
    _nativePickerDepth++;
    AndroidBridge.pickerStarted();
  }

  void endNativePicker() {
    if (_nativePickerDepth > 0) _nativePickerDepth--;
  }

  /// Saves the link shared from another app after the user confirmed it.
  Future<void> acceptSharedLink() async {
    final link = _pendingSharedLink;
    _pendingSharedLink = null;
    if (link != null && link.isNotEmpty && _current != null) {
      await addLink(link, enrich: false);
    }
    notifyListeners();
  }

  /// Discards a link shared from another app.
  void dismissSharedLink() {
    _pendingSharedLink = null;
    notifyListeners();
  }

  Future<void> lock() async {
    final handle = _handle;
    _autoLockTimer?.cancel();
    await _clearClipboardIfOurs();
    _pendingSharedLink = null;
    _unlockedWithRecovery = false;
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
    _links = [];
    _deletedLinks = [];
    _linkThumbnails.clear();
    _globalHits = [];
    _recentItems = [];
    _smartFolders = [];
    _smartHits = [];
    _activeSmartFolderId = null;
    _globalQuery = '';
    _globalTypes.clear();
    _globalTagIds.clear();
    _globalCollection = '';
    _globalDays = 0;
    _globalFavouritesOnly = false;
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
    _folders = await backend.listFolders(handle, collection.id);
    _favourites = await backend.listFavourites(handle, collection.id);
    _secrets = await backend.listSecrets(handle, collection.id);
    _deletedSecrets = await backend.listSecrets(handle, collection.id, includeDeleted: true).then((all) => all.where((s) => s.isDeleted).toList());
    _itemTags = await backend.listItemTags(handle, collection.id);
    _documents = await backend.listDocuments(handle, collection.id);
    _deletedDocuments = await backend.listDocuments(handle, collection.id, includeDeleted: true).then((all) => all.where((d) => d.isDeleted).toList());
    _expiringItems = await backend.expiringItems(handle, collection.id, 30);
    _links = await backend.listLinks(handle, collection.id);
    _deletedLinks = await backend.listLinks(handle, collection.id, includeDeleted: true)
        .then((all) => all.where((l) => l.isDeleted).toList());
    _fetchLinkMetadata = (await backend.getSetting(handle, 'fetch_link_metadata', 'true')) != 'false';
    _smartFolders = await backend.listSmartFolders(handle, collection.id);
    _recentItems = await backend.recentItems(handle, 40);
    _tags = await backend.listTags(handle, collection.id);
    _noteTags = await backend.listNoteTags(handle, collection.id);
    _usage = await backend.storageUsage(handle, collection.id);
    _clipboardClearSeconds =
        int.tryParse(await backend.getSetting(handle, 'clipboard_clear_seconds', '30')) ?? 30;
    _hideFromCapture = (await backend.getSetting(handle, 'hide_from_capture', 'true')) != 'false';
    _notificationTitles =
        (await backend.getSetting(handle, 'notification_titles', 'false')) == 'true';
    _expiryReminders = (await backend.getSetting(handle, 'expiry_reminders', 'true')) != 'false';
    _trayEnabled = (await backend.getSetting(handle, 'tray_enabled', 'false')) == 'true';
    await PlatformBridge.setCaptureProtection(_hideFromCapture);
    await PlatformBridge.setTrayEnabled(_trayEnabled);
    await _maybeNotifyExpiry();
  }

  /// Copies text and arms the automatic clipboard clear (when enabled).
  Future<void> copyToClipboard(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    _clipboardTimer?.cancel();
    _lastClipboard = text;
    if (_clipboardClearSeconds <= 0) return;
    _clipboardTimer = Timer(Duration(seconds: _clipboardClearSeconds), _clearClipboardIfOurs);
  }

  Future<void> _clearClipboardIfOurs() async {
    final expected = _lastClipboard;
    _lastClipboard = null;
    if (expected == null) return;
    try {
      final current = await Clipboard.getData(Clipboard.kTextPlain);
      if (current?.text == expected) {
        await Clipboard.setData(const ClipboardData(text: ''));
      }
    } catch (_) {}
  }

  Future<void> setClipboardClearSeconds(int seconds) async {
    final handle = _handle;
    if (handle == null) return;
    _clipboardClearSeconds = seconds;
    await backend.setSetting(handle, 'clipboard_clear_seconds', '$seconds');
    notifyListeners();
  }

  Future<void> setHideFromCapture(bool enabled) async {
    final handle = _handle;
    if (handle == null) return;
    _hideFromCapture = enabled;
    await backend.setSetting(handle, 'hide_from_capture', enabled ? 'true' : 'false');
    await PlatformBridge.setCaptureProtection(enabled);
    notifyListeners();
  }

  Future<void> setNotificationTitles(bool enabled) async {
    final handle = _handle;
    if (handle == null) return;
    _notificationTitles = enabled;
    await backend.setSetting(handle, 'notification_titles', enabled ? 'true' : 'false');
    notifyListeners();
  }

  Future<void> setExpiryReminders(bool enabled) async {
    final handle = _handle;
    if (handle == null) return;
    _expiryReminders = enabled;
    await backend.setSetting(handle, 'expiry_reminders', enabled ? 'true' : 'false');
    if (enabled && Platform.isAndroid) {
      await AndroidBridge.requestNotificationPermission();
    }
    notifyListeners();
  }

  Future<void> setTrayEnabled(bool enabled) async {
    final handle = _handle;
    if (handle == null) return;
    _trayEnabled = enabled;
    await backend.setSetting(handle, 'tray_enabled', enabled ? 'true' : 'false');
    await PlatformBridge.setTrayEnabled(enabled);
    notifyListeners();
  }

  Future<void> _maybeNotifyExpiry() async {
    if (!_expiryReminders || _handle == null) return;
    if (!PlatformBridge.supported && !AndroidBridge.supported) return;
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final soon = _expiringItems.where((i) => i.expiry > 0 && i.expiry - now <= 7 * 86400).toList();
    if (soon.isEmpty) return;
    final today = DateTime.now();
    final stamp = '${today.year}-${today.month}-${today.day}';
    if (_lastExpiryNotice == stamp) return;
    _lastExpiryNotice = stamp;
    // Titles stay out of notifications unless the user opts in, so a locked
    // vault never leaks item names on a lock screen or mirrored display.
    final body = _notificationTitles && soon.length == 1
        ? '“${soon.first.title}” is due soon.'
        : soon.length == 1
            ? '1 document or secret is due soon.'
            : '${soon.length} documents or secrets are due soon.';
    if (Platform.isAndroid) {
      await AndroidBridge.notify('Jidar — expiring soon', body);
    } else {
      await PlatformBridge.showToast('Jidar — expiring soon', body);
    }
  }

  /// Enrols Windows Hello: creates the credential and stores the gated secret.
  Future<String?> enrollHello() async {
    final handle = _handle;
    if (handle == null) return 'Unlock the vault first.';
    if (!Platform.isWindows && !Platform.isAndroid) {
      return 'Biometric unlock is not available on this platform.';
    }
    try {
      if (Platform.isAndroid) {
        if (!await AndroidBridge.biometricAvailable()) {
          return 'Set up a fingerprint or face unlock in Android settings first.';
        }
        final secret = await backend.biometricEnroll(handle);
        try {
          final stored = await AndroidBridge.biometricEnroll(vaultPath, secret);
          if (!stored) {
            await backend.biometricDisable(handle);
            return 'Biometric enrolment was cancelled or failed. Nothing was changed.';
          }
        } finally {
          secret.fillRange(0, secret.length, 0);
        }
      } else {
        if (!await PlatformBridge.helloAvailable()) {
          return 'Windows Hello is not set up on this Windows account.';
        }
        final secret = await backend.biometricEnroll(handle);
        try {
          final stored = await PlatformBridge.helloEnroll(
            vaultPath,
            secret,
            PlatformBridge.entropyFor(vaultPath),
          );
          if (!stored) {
            await backend.biometricDisable(handle);
            return 'Windows Hello enrolment failed. Nothing was changed.';
          }
        } finally {
          secret.fillRange(0, secret.length, 0);
        }
      }
      _helloEnrolled = true;
      notifyListeners();
      return null;
    } catch (e) {
      return friendlyError(e);
    }
  }

  Future<void> disableHello() async {
    if (Platform.isAndroid) {
      await AndroidBridge.biometricRemove(vaultPath);
    } else {
      await PlatformBridge.helloRemove(vaultPath);
    }
    final handle = _handle;
    if (handle != null) {
      try {
        await backend.biometricDisable(handle);
      } catch (_) {}
    }
    _helloEnrolled = false;
    notifyListeners();
  }

  /// Unlocks using the Windows Hello-gated secret. Falls back to the passphrase
  /// whenever the credential or stored key is missing or verification fails.
  Future<bool> unlockWithHello() async {
    _busy = true;
    _error = null;
    notifyListeners();
    final label = biometricLabel;
    try {
      final secret = Platform.isAndroid
          ? await AndroidBridge.biometricUnlock(vaultPath)
          : await PlatformBridge.helloUnlock(vaultPath, PlatformBridge.entropyFor(vaultPath));
      if (secret == null || secret.isEmpty) {
        _error = '$label was cancelled or unavailable. Use your passphrase.';
        _busy = false;
        notifyListeners();
        return false;
      }
      try {
        _handle = await backend.unlockWithBiometric(vaultPath, secret);
      } finally {
        secret.fillRange(0, secret.length, 0);
      }
      await _afterUnlock();
      return true;
    } catch (_) {
      _error = '$label could not unlock this vault. Use your passphrase.';
      _busy = false;
      notifyListeners();
      return false;
    }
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
    final file = await _tracked(
      'Encrypting and saving $name…',
      () => backend.importFile(handle, collection.id, name, mimeType, data),
    );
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

  Future<Uint8List?> readFileThumbnail(String fileId) async {
    final handle = _handle;
    if (handle == null) return null;
    try {
      return await backend.readFileThumbnail(handle, fileId);
    } catch (_) {
      return null;
    }
  }

  Future<void> saveFileThumbnail(String fileId, Uint8List bytes) async {
    final handle = _handle;
    if (handle == null) return;
    await backend.setFileThumbnail(handle, fileId, bytes);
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
    await _tracked('Exporting file…', () => backend.exportFile(_handle!, fileId, destination));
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

  /// Saves a link locally. When online fetching is on, metadata is fetched
  /// afterwards; an offline or failed fetch leaves the link pending for later.
  Future<String?> addLink(
    String url, {
    String notes = '',
    String folderId = '',
    bool enrich = true,
  }) async {
    final handle = _handle;
    final collection = _current;
    if (handle == null || collection == null) return null;
    try {
      final created = await backend.addLink(
        handle,
        collection.id,
        folderId: folderId,
        url: url,
        notes: notes,
      );
      await _loadCurrent();
      notifyListeners();
      if (enrich && _fetchLinkMetadata) {
        await _enrichQuietly(handle, created.id);
      }
      return null;
    } catch (e) {
      return friendlyError(e);
    }
  }

  Future<void> _enrichQuietly(int handle, String linkId) async {
    try {
      await backend.enrichLink(handle, linkId);
    } catch (_) {
      // Offline or unreachable: the link stays pending and can be refreshed later.
    }
    await _loadCurrent();
    notifyListeners();
  }

  Future<String?> refreshLink(String linkId) async {
    final handle = _handle;
    if (handle == null) return null;
    if (!_fetchLinkMetadata) {
      return 'Metadata fetching is turned off in Settings.';
    }
    try {
      await backend.enrichLink(handle, linkId);
      _linkThumbnails.remove(linkId);
      await _loadCurrent();
      notifyListeners();
      return null;
    } catch (e) {
      return friendlyError(e);
    }
  }

  Future<void> updateLink(
    String linkId, {
    required String folderId,
    required String title,
    required String notes,
  }) async {
    await backend.updateLink(_handle!, linkId, folderId: folderId, title: title, notes: notes);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> deleteLink(String linkId) async {
    await backend.deleteLink(_handle!, linkId);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> restoreLink(String linkId) async {
    await backend.restoreLink(_handle!, linkId);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> purgeLink(String linkId) async {
    await backend.purgeLink(_handle!, linkId);
    _linkThumbnails.remove(linkId);
    await _loadCurrent();
    notifyListeners();
  }

  Future<Uint8List?> linkThumbnail(String linkId) async {
    if (_linkThumbnails.containsKey(linkId)) return _linkThumbnails[linkId];
    final handle = _handle;
    if (handle == null) return null;
    Uint8List? bytes;
    try {
      bytes = await backend.linkThumbnail(handle, linkId);
    } catch (_) {
      bytes = null;
    }
    _linkThumbnails[linkId] = bytes;
    return bytes;
  }

  Future<void> setFetchLinkMetadata(bool enabled) async {
    final handle = _handle;
    if (handle == null) return;
    _fetchLinkMetadata = enabled;
    await backend.setSetting(handle, 'fetch_link_metadata', enabled ? 'true' : 'false');
    notifyListeners();
  }

  // ------------------------------------------------------------- discovery

  Future<List<GlobalSearchHit>> quickSearch(String query) async {
    final handle = _handle;
    if (handle == null || query.trim().isEmpty) return [];
    return backend.searchGlobal(handle, query: query.trim());
  }

  Future<void> _runGlobalSearch() async {
    final handle = _handle;
    if (handle == null) return;
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    _globalHits = await backend.searchGlobal(
      handle,
      query: _globalQuery,
      itemTypes: _globalTypes.toList(),
      collectionIds: _globalCollection.isEmpty ? const [] : [_globalCollection],
      tagIds: _globalTagIds.toList(),
      updatedAfter: _globalDays > 0 ? now - _globalDays * 86400 : 0,
      favouritesOnly: _globalFavouritesOnly,
    );
    notifyListeners();
  }

  Future<void> updateGlobalSearch({
    String? query,
    Set<String>? types,
    Set<String>? tagIds,
    String? collectionId,
    int? days,
    bool? favouritesOnly,
  }) async {
    if (query != null) _globalQuery = query;
    if (types != null) {
      _globalTypes
        ..clear()
        ..addAll(types);
    }
    if (tagIds != null) {
      _globalTagIds
        ..clear()
        ..addAll(tagIds);
    }
    if (collectionId != null) _globalCollection = collectionId;
    if (days != null) _globalDays = days;
    if (favouritesOnly != null) _globalFavouritesOnly = favouritesOnly;
    await _runGlobalSearch();
  }

  Future<void> toggleGlobalType(String type) {
    final next = {..._globalTypes};
    if (!next.remove(type)) next.add(type);
    return updateGlobalSearch(types: next);
  }

  Future<void> toggleGlobalTag(String tagId) {
    final next = {..._globalTagIds};
    if (!next.remove(tagId)) next.add(tagId);
    return updateGlobalSearch(tagIds: next);
  }

  Future<void> clearGlobalFilters() =>
      updateGlobalSearch(types: {}, tagIds: {}, collectionId: '', days: 0, favouritesOnly: false);

  Future<void> loadRecent() async {
    final handle = _handle;
    if (handle == null) return;
    _recentItems = await backend.recentItems(handle, 40);
    notifyListeners();
  }

  Future<String?> saveSmartFolder(String name) async {
    final handle = _handle;
    final collection = _current;
    if (handle == null || collection == null) return null;
    try {
      await backend.createSmartFolder(
        handle,
        collection.id,
        name: name,
        query: _globalQuery,
        types: _globalTypes.toList(),
        tagIds: _globalTagIds.toList(),
        days: _globalDays,
        favouritesOnly: _globalFavouritesOnly,
      );
      _smartFolders = await backend.listSmartFolders(handle, collection.id);
      notifyListeners();
      return null;
    } catch (e) {
      return friendlyError(e);
    }
  }

  Future<void> deleteSmartFolder(String id) async {
    final handle = _handle;
    final collection = _current;
    if (handle == null || collection == null) return;
    await backend.deleteSmartFolder(handle, id);
    if (_activeSmartFolderId == id) {
      _activeSmartFolderId = null;
      _smartHits = [];
    }
    _smartFolders = await backend.listSmartFolders(handle, collection.id);
    notifyListeners();
  }

  Future<void> openSmartFolder(String id) async {
    final handle = _handle;
    if (handle == null) return;
    _activeSmartFolderId = id;
    try {
      _smartHits = await backend.runSmartFolder(handle, id);
    } catch (_) {
      _smartHits = [];
    }
    notifyListeners();
  }

  /// Switches to the hit's collection and section so the shell can open it.
  Future<void> focusHit(GlobalSearchHit hit) async {
    final target = _collections.where((c) => c.id == hit.collectionId).firstOrNull;
    if (target != null && target.id != _current?.id) {
      _current = target;
      await _loadCurrent();
    }
    _section = switch (hit.itemType) {
      'note' => VaultSection.notes,
      'file' => VaultSection.files,
      'document' => VaultSection.documents,
      'secret' => VaultSection.secrets,
      'link' => VaultSection.links,
      _ => _section,
    };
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

  Future<BackupInfo> createBackup(String destination) => _tracked(
        'Writing encrypted backup…',
        () => backend.createBackup(_handle!, destination),
      );

  Future<BackupSummary> verifyBackup(String path, String passphrase) => _tracked(
        'Verifying backup…',
        () => backend.verifyBackup(path, passphrase),
      );

  Future<BackupSummary> verifyBackupWithRecovery(String path, String phrase) => _tracked(
        'Verifying backup…',
        () => backend.verifyBackupWithRecovery(path, phrase),
      );

  Future<BackupSummary> restoreBackup(String path, String destination, String passphrase) =>
      _tracked(
        'Restoring vault…',
        () => backend.restoreBackup(path, destination, passphrase),
      );

  Future<BackupSummary> restoreBackupWithRecovery(
    String path,
    String destination,
    String phrase,
  ) =>
      _tracked(
        'Restoring vault…',
        () => backend.restoreBackupWithRecovery(path, destination, phrase),
      );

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

  Future<bool> changePassphrase(String currentPassphrase, String newPassphrase) async {
    final handle = _handle;
    if (handle == null) return false;
    try {
      await backend.changePassphrase(handle, currentPassphrase, newPassphrase);
      return true;
    } catch (e) {
      _error = friendlyError(e);
      notifyListeners();
      return false;
    }
  }

  /// Sets a new passphrase for a session opened with the recovery phrase.
  Future<bool> resetPassphraseWithRecovery(String phrase, String newPassphrase) async {
    final handle = _handle;
    if (handle == null) return false;
    try {
      await backend.resetPassphraseWithRecovery(handle, phrase, newPassphrase);
      return true;
    } catch (e) {
      _error = friendlyError(e);
      notifyListeners();
      return false;
    }
  }

  /// Issues a fresh recovery phrase after re-verifying the current passphrase;
  /// the old phrase stops working immediately.
  Future<String?> rotateRecoveryPhrase(String currentPassphrase) async {
    final handle = _handle;
    if (handle == null) return null;
    try {
      return await backend.rotateRecoveryPhrase(handle, currentPassphrase);
    } catch (e) {
      _error = friendlyError(e);
      notifyListeners();
      return null;
    }
  }

  String friendlyError(Object e) {
    final text = e.toString();
    if (text.contains('too many attempts')) {
      return 'Too many attempts. Wait a moment and try again.';
    }
    if (text.contains('does not match this vault database')) {
      return 'This vault’s files do not match each other. Restore a backup or check the vault folder.';
    }
    if (text.contains('vault database is missing')) {
      return 'The vault database is missing. Restore a backup to recover your vault.';
    }
    if (text.contains('passphrase must be')) {
      return 'Use a passphrase between 8 and 1024 characters.';
    }
    if (text.contains('InvalidCredentials') || text.contains('invalid credentials')) {
      return 'Incorrect passphrase.';
    }
    if (text.contains('InvalidRecoveryPhrase') || text.contains('invalid recovery phrase')) {
      return 'That recovery phrase is not valid.';
    }
    if (text.contains('vault is locked')) return 'The vault is locked.';
    if (text.contains('already saved') || text.contains('Duplicate')) {
      return 'This link is already saved in this collection.';
    }
    if (text.contains('only http and https') || text.contains('Only http and https')) {
      return 'Only http and https links can be saved.';
    }
    if (text.contains('invalid URL') || text.contains('Invalid URL')) {
      return 'That does not look like a valid link.';
    }
    return text.replaceFirst('StateError: ', '');
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _autoLockTimer?.cancel();
    _clipboardTimer?.cancel();
    // Best effort: clear a copied secret when the window closes.
    _clearClipboardIfOurs();
    super.dispose();
  }
}
