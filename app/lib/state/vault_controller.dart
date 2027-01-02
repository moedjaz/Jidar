import 'dart:io';
import 'dart:typed_data';

import 'dart:async';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../platform/android_bridge.dart';
import '../platform/platform_bridge.dart';
import '../platform/video_temp_files.dart';

import '../appearance_store.dart';
import '../backend.dart';
import '../collection_seeds.dart';
import '../file_kinds.dart';
import '../models.dart';

enum VaultSection {
  everything,
  favourites,
  documentFiles,
  photos,
  videos,
  recent,
  documents,
  secrets,
  notes,
  links,
  expiring,
  deleted,
  smart,
  search,
  settings,
  files,
  collection,
}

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
      if (text.isEmpty) return;
      // Keep a shared link received while the vault is locked so the shell can
      // ask for confirmation as soon as the vault opens.
      _pendingSharedLink = text;
      notifyListeners();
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
  RestoreResult? _restoreNotice;

  List<VaultCollection> _collections = [];
  String? _defaultCollectionId;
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
  List<VaultReminder> _reminders = [];
  final Set<String> _notifiedReminderIds = {};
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
  int _loadGeneration = 0;
  int _globalSearchSeq = 0;

  int _requiredHandle() {
    final handle = _handle;
    if (handle == null) throw StateError('vault is locked');
    return handle;
  }

  VaultSection _section = VaultSection.everything;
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
  VaultCollection? get defaultCollection =>
      _collections.where((c) => c.id == _defaultCollectionId).firstOrNull;
  List<VaultCollection> get customCollections =>
      _collections.where((c) => c.id != _defaultCollectionId).toList();
  bool isDefaultCollection(String id) => id == _defaultCollectionId;
  String collectionDisplayName(VaultCollection collection) =>
      collection.id == _defaultCollectionId ? 'Default Storage' : collection.name;
  String collectionLabel(String collectionId, [String? fallbackName]) {
    if (collectionId == _defaultCollectionId) return 'Default Storage';
    final match = _collections.where((c) => c.id == collectionId).firstOrNull;
    return match?.name ?? fallbackName ?? '';
  }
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
  List<VaultReminder> get reminders => _reminders;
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
  RestoreResult? get restoreNotice => _restoreNotice;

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
    unawaited(VideoTempFiles.cleanupStale());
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

  Future<void> setAutoLockSeconds(int seconds) async {
    final handle = _handle;
    if (handle != null) {
      await backend.setSetting(handle, 'auto_lock_seconds', '$seconds');
    }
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

  Future<bool> unlock(String passphrase) => _unlockWith(() => backend.unlock(vaultPath, passphrase));

  Future<bool> unlockWithRecovery(String phrase) =>
      _unlockWith(() => backend.unlockWithRecovery(vaultPath, phrase));

  /// Opens one session at a time; extra submit events while an unlock is in
  /// flight are ignored instead of opening (and leaking) a second handle.
  Future<bool> _unlockWith(Future<int> Function() openSession) async {
    if (_busy) return false;
    _busy = true;
    _error = null;
    notifyListeners();
    int? opened;
    try {
      opened = await openSession();
      await _attachSession(opened);
      return true;
    } catch (e) {
      await _clearUnlockedState(extraHandle: opened);
      _error = friendlyError(e);
      _busy = false;
      notifyListeners();
      return false;
    }
  }

  Future<void> _attachSession(int handle) async {
    final previous = _handle;
    if (previous != null && previous != handle) {
      try {
        await backend.lock(previous);
      } catch (_) {}
    }
    _handle = handle;
    await _afterUnlock();
  }

  Future<void> _afterUnlock() async {
    final handle = _requiredHandle();
    _onboarding = false;
_section = VaultSection.everything;
    _collections = await seedPrebuiltCollections(backend, handle);
    var resolved = await resolveDefaultCollection(backend, handle, _collections);
    _collections = await backend.listCollections(handle);
    if (resolved != null) {
      final resolvedId = resolved.id;
      resolved = _collections.where((c) => c.id == resolvedId).firstOrNull ?? resolved;
    }
    _defaultCollectionId = resolved?.id;
    _current = resolved ?? (_collections.isEmpty ? null : _collections.first);
    await _loadCurrent();
    _unlockedWithRecovery = await backend.sessionUnlockedWithRecovery(handle);
    _restoreNotice = null;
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
  Future<String?> acceptSharedLink() async {
    final link = _pendingSharedLink;
    _pendingSharedLink = null;
    if (link == null || link.isEmpty) {
      notifyListeners();
      return null;
    }
    if (_current == null) {
      notifyListeners();
      return 'Select a collection before saving shared links.';
    }
    final error = await addLink(link, enrich: false);
    notifyListeners();
    return error;
  }

  /// Discards a link shared from another app.
  void dismissSharedLink() {
    _pendingSharedLink = null;
    notifyListeners();
  }

  Future<void> lock() async {
    final handle = _handle;
    _loadGeneration++;
    _clearSessionFields();
    notifyListeners();
    await _clearClipboardIfOurs();
    if (handle != null) {
      try {
        await backend.lock(handle);
      } catch (_) {}
    }
    await VideoTempFiles.cleanupAll();
  }

  void _clearSessionFields() {
    _autoLockTimer?.cancel();
    _pendingSharedLink = null;
    _unlockedWithRecovery = false;
    _handle = null;
    _current = null;
    _defaultCollectionId = null;
    _collections = [];
    _files = [];
    _notes = [];
    _deletedFiles = [];
    _deletedNotes = [];
    _secrets = [];
    _deletedSecrets = [];
    _itemTags = [];
    _documents = [];
    _deletedDocuments = [];
    _expiringItems = [];
    _reminders = [];
    _notifiedReminderIds.clear();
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
    _tags = [];
    _noteTags = [];
    _searchHits = [];
    _usage = null;
    _error = null;
  }

  Future<void> _clearUnlockedState({int? extraHandle}) async {
    final handle = _handle ?? extraHandle;
    _loadGeneration++;
    _clearSessionFields();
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

  Future<void> selectSection(VaultSection section) async {
    _section = section == VaultSection.collection ? VaultSection.everything : section;
    final def = defaultCollection;
    if (def != null && _current?.id != def.id) {
      _current = def;
      await _loadCurrent();
    } else if (def == null && _current != null) {
      _current = null;
      await _loadCurrent();
    }
    notifyListeners();
  }

  void setViewMode(ItemViewMode mode) {
    _viewMode = mode;
    notifyListeners();
  }

  Future<void> selectCollection(String id) async {
    final target = _collections.where((c) => c.id == id).firstOrNull;
    if (target == null) return;
    _current = target;
    if (target.id == _defaultCollectionId) {
      if (_section == VaultSection.collection) _section = VaultSection.everything;
    } else {
      _section = VaultSection.collection;
    }
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> refresh() async {
    if (_handle == null) return;
    _collections = await backend.listCollections(_requiredHandle());
    if (_current != null) {
      _current = _collections.where((c) => c.id == _current!.id).firstOrNull ??
          defaultCollection ??
          _collections.firstOrNull;
    } else {
      _current = defaultCollection ?? _collections.firstOrNull;
    }
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> _loadCurrent() async {
    final handle = _handle;
    final collection = _current;
    final generation = ++_loadGeneration;
    if (handle == null || collection == null) {
      _files = [];
      _notes = [];
      _deletedFiles = [];
      _deletedNotes = [];
      _folders = [];
      _favourites = [];
      _secrets = [];
      _deletedSecrets = [];
      _itemTags = [];
      _documents = [];
      _deletedDocuments = [];
      _expiringItems = [];
      _reminders = [];
      _links = [];
      _deletedLinks = [];
      _linkThumbnails.clear();
      _smartFolders = [];
      _recentItems = [];
      _tags = [];
      _noteTags = [];
      _usage = null;
      return;
    }
    try {
      final files = await backend.listFiles(handle, collection.id);
      final notes = await backend.listNotes(handle, collection.id);
      final deletedFiles = await backend
          .listFiles(handle, collection.id, includeDeleted: true)
          .then((all) => all.where((f) => f.isDeleted).toList());
      final deletedNotes = await backend
          .listNotes(handle, collection.id, includeDeleted: true)
          .then((all) => all.where((n) => n.isDeleted).toList());
      final folders = await backend.listFolders(handle, collection.id);
      final favourites = await backend.listFavourites(handle, collection.id);
      final secrets = await backend.listSecrets(handle, collection.id);
      final deletedSecrets = await backend
          .listSecrets(handle, collection.id, includeDeleted: true)
          .then((all) => all.where((s) => s.isDeleted).toList());
      final itemTags = await backend.listItemTags(handle, collection.id);
      final documents = await backend.listDocuments(handle, collection.id);
      final deletedDocuments = await backend
          .listDocuments(handle, collection.id, includeDeleted: true)
          .then((all) => all.where((d) => d.isDeleted).toList());
      final expiringItems = await backend.expiringItems(handle, collection.id, 30);
      final reminders = await backend.listReminders(handle, collection.id);
      final links = await backend.listLinks(handle, collection.id);
      final deletedLinks = await backend
          .listLinks(handle, collection.id, includeDeleted: true)
          .then((all) => all.where((l) => l.isDeleted).toList());
      final fetchLinkMetadata =
          (await backend.getSetting(handle, 'fetch_link_metadata', 'true')) != 'false';
      final smartFolders = await backend.listSmartFolders(handle, collection.id);
      final recentItems = await backend.recentItems(handle, 200);
      final tags = await backend.listTags(handle, collection.id);
      final noteTags = await backend.listNoteTags(handle, collection.id);
      final usage = await backend.storageUsage(handle, collection.id);
      final clipboardClearSeconds =
          int.tryParse(await backend.getSetting(handle, 'clipboard_clear_seconds', '30')) ?? 30;
      final hideFromCapture =
          (await backend.getSetting(handle, 'hide_from_capture', 'true')) != 'false';
      final notificationTitles =
          (await backend.getSetting(handle, 'notification_titles', 'false')) == 'true';
      final expiryReminders =
          (await backend.getSetting(handle, 'expiry_reminders', 'true')) != 'false';
      final trayEnabled = (await backend.getSetting(handle, 'tray_enabled', 'false')) == 'true';
      final storedAutoLock =
          int.tryParse(await backend.getSetting(handle, 'auto_lock_seconds', ''));

      if (_handle != handle ||
          _current?.id != collection.id ||
          generation != _loadGeneration) {
        return;
      }
      _files = files;
      _notes = notes;
      _deletedFiles = deletedFiles;
      _deletedNotes = deletedNotes;
      _folders = folders;
      _favourites = favourites;
      _secrets = secrets;
      _deletedSecrets = deletedSecrets;
      _itemTags = itemTags;
      _documents = documents;
      _deletedDocuments = deletedDocuments;
      _expiringItems = expiringItems;
      _reminders = reminders;
      _links = links;
      _deletedLinks = deletedLinks;
      _linkThumbnails.removeWhere((id, _) => !links.any((l) => l.id == id && l.hasThumbnail));
      _fetchLinkMetadata = fetchLinkMetadata;
      _smartFolders = smartFolders;
      _recentItems = recentItems;
      _tags = tags;
      _noteTags = noteTags;
      _usage = usage;
      _clipboardClearSeconds = clipboardClearSeconds;
      _hideFromCapture = hideFromCapture;
      _notificationTitles = notificationTitles;
      _expiryReminders = expiryReminders;
      _trayEnabled = trayEnabled;
      if (storedAutoLock != null) autoLockSeconds = storedAutoLock;
      await PlatformBridge.setCaptureProtection(_hideFromCapture);
      await PlatformBridge.setTrayEnabled(_trayEnabled);
      await _maybeNotifyExpiry();
      await _maybeNotifyDueReminders();
    } catch (e) {
      if (_handle != handle ||
          _current?.id != collection.id ||
          generation != _loadGeneration) {
        return;
      }
      rethrow;
    }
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
    final previous = _clipboardClearSeconds;
    try {
      await backend.setSetting(handle, 'clipboard_clear_seconds', '$seconds');
    } catch (_) {
      if (_handle == handle) _clipboardClearSeconds = previous;
      rethrow;
    }
    if (_handle != handle) return;
    _clipboardClearSeconds = seconds;
    notifyListeners();
  }

  Future<void> setHideFromCapture(bool enabled) async {
    final handle = _handle;
    if (handle == null) return;
    final previous = _hideFromCapture;
    try {
      await backend.setSetting(handle, 'hide_from_capture', enabled ? 'true' : 'false');
    } catch (_) {
      if (_handle == handle) _hideFromCapture = previous;
      rethrow;
    }
    if (_handle != handle) return;
    _hideFromCapture = enabled;
    await PlatformBridge.setCaptureProtection(enabled);
    notifyListeners();
  }

  Future<void> setNotificationTitles(bool enabled) async {
    final handle = _handle;
    if (handle == null) return;
    final previous = _notificationTitles;
    try {
      await backend.setSetting(handle, 'notification_titles', enabled ? 'true' : 'false');
    } catch (_) {
      if (_handle == handle) _notificationTitles = previous;
      rethrow;
    }
    if (_handle != handle) return;
    _notificationTitles = enabled;
    notifyListeners();
  }

  Future<void> setExpiryReminders(bool enabled) async {
    final handle = _handle;
    if (handle == null) return;
    final previous = _expiryReminders;
    try {
      await backend.setSetting(handle, 'expiry_reminders', enabled ? 'true' : 'false');
    } catch (_) {
      if (_handle == handle) _expiryReminders = previous;
      rethrow;
    }
    if (_handle != handle) return;
    _expiryReminders = enabled;
    if (enabled && Platform.isAndroid) {
      await AndroidBridge.requestNotificationPermission();
    }
    notifyListeners();
  }

  Future<void> setTrayEnabled(bool enabled) async {
    final handle = _handle;
    if (handle == null) return;
    final previous = _trayEnabled;
    try {
      await backend.setSetting(handle, 'tray_enabled', enabled ? 'true' : 'false');
    } catch (_) {
      if (_handle == handle) _trayEnabled = previous;
      rethrow;
    }
    if (_handle != handle) return;
    _trayEnabled = enabled;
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

  Future<void> _maybeNotifyDueReminders() async {
    if (_handle == null) return;
    if (!PlatformBridge.supported && !AndroidBridge.supported) return;
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final due = _reminders
        .where((r) => !r.done && r.remindAt > 0 && r.remindAt <= now)
        .where((r) => !_notifiedReminderIds.contains(r.id))
        .toList();
    if (due.isEmpty) return;
    _notifiedReminderIds.addAll(due.map((r) => r.id));
    // Titles stay out of notifications unless the user opts in, matching the
    // expiry reminder privacy rule.
    final body = _notificationTitles && due.length == 1
        ? '“${due.first.title}” is due.'
        : due.length == 1
            ? 'You have a reminder due.'
            : '${due.length} reminders are due.';
    if (Platform.isAndroid) {
      await AndroidBridge.notify('Jidar — reminder', body);
    } else {
      await PlatformBridge.showToast('Jidar — reminder', body);
    }
  }

  Future<VaultReminder?> createReminder({
    required String title,
    String note = '',
    required int remindAt,
    String itemType = '',
    String itemId = '',
  }) async {
    final handle = _handle;
    final collection = _current;
    if (handle == null || collection == null) return null;
    final created = await backend.createReminder(
      handle,
      collection.id,
      title: title,
      note: note,
      remindAt: remindAt,
      itemType: itemType,
      itemId: itemId,
    );
    await _loadCurrent();
    notifyListeners();
    return created;
  }

  Future<void> updateReminder(
    String reminderId, {
    required String title,
    required String note,
    required int remindAt,
    required String itemType,
    required String itemId,
    required bool done,
  }) async {
    await backend.updateReminder(
      _requiredHandle(),
      reminderId,
      title: title,
      note: note,
      remindAt: remindAt,
      itemType: itemType,
      itemId: itemId,
      done: done,
    );
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> setReminderDone(String reminderId, bool done) async {
    await backend.setReminderDone(_requiredHandle(), reminderId, done);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> deleteReminder(String reminderId) async {
    await backend.deleteReminder(_requiredHandle(), reminderId);
    await _loadCurrent();
    notifyListeners();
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
    if (_busy) return false;
    _busy = true;
    _error = null;
    notifyListeners();
    final label = biometricLabel;
    int? opened;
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
        opened = await backend.unlockWithBiometric(vaultPath, secret);
      } finally {
        secret.fillRange(0, secret.length, 0);
      }
      await _attachSession(opened);
      return true;
    } catch (_) {
      await _clearUnlockedState(extraHandle: opened);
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
    if (_defaultCollectionId == null) {
      _defaultCollectionId = created.id;
      await backend.setSetting(handle, defaultCollectionSetting, created.id);
    }
    _current = created;
    _section = VaultSection.collection;
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> renameCollection(String id, String name) async {
    final handle = _handle;
    if (handle == null) return;
    await backend.renameCollection(handle, id, name);
    await refresh();
  }

  Future<void> updateCollectionDetails(
    String id, {
    required String name,
    required String icon,
    required String colour,
  }) async {
    final handle = _handle;
    if (handle == null) return;
    final existing = _collections.where((c) => c.id == id).firstOrNull;
    if (existing == null) return;
    await backend.updateCollection(handle, id, name, icon, colour, existing.sortOrder);
    await refresh();
  }

  Future<void> recolourCollection(String id, String icon, String colour) async {
    final existing = _collections.where((c) => c.id == id).firstOrNull;
    if (existing == null) return;
    await updateCollectionDetails(id, name: existing.name, icon: icon, colour: colour);
  }

  Future<void> moveCollection(String id, int delta) async {
    final handle = _handle;
    if (handle == null || delta == 0) return;
    final custom = List<VaultCollection>.from(customCollections);
    custom.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    final index = custom.indexWhere((c) => c.id == id);
    final target = index + delta;
    if (index < 0 || target < 0 || target >= custom.length) return;
    final moved = custom.removeAt(index);
    custom.insert(target, moved);
    final base = (defaultCollection?.sortOrder ?? -1) + 1;
    for (var i = 0; i < custom.length; i++) {
      final collection = custom[i];
      final order = base + i;
      if (collection.sortOrder != order) {
        await backend.updateCollection(
          handle,
          collection.id,
          collection.name,
          collection.icon,
          collection.colour,
          order,
        );
      }
    }
    await refresh();
  }

  Future<void> deleteCollection(String id) async {
    final handle = _handle;
    if (handle == null || id == _defaultCollectionId) return;
    await backend.deleteCollection(handle, id);
    if (_current?.id == id) {
      _current = null;
      _section = VaultSection.everything;
    }
    await refresh();
  }

  Future<String?> moveItemToCollection(
    String itemType,
    String itemId,
    String targetCollectionId,
  ) async {
    final handle = _handle;
    if (handle == null) return null;
    try {
      await backend.moveItem(handle, itemType, itemId, targetCollectionId);
      await _loadCurrent();
      notifyListeners();
      return null;
    } catch (e) {
      return friendlyError(e);
    }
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

  Future<VaultDocument?> createDocument({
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
    if (handle == null || collection == null) return null;
    final created = await backend.createDocument(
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
    return created;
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
      _requiredHandle(),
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
    await backend.deleteDocument(_requiredHandle(), documentId);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> restoreDocument(String documentId) async {
    await backend.restoreDocument(_requiredHandle(), documentId);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> purgeDocument(String documentId) async {
    await backend.purgeDocument(_requiredHandle(), documentId);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> attachDocumentFile(String documentId, String fileId) async {
    await backend.attachDocumentFile(_requiredHandle(), documentId, fileId);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> detachDocumentFile(String documentId, String fileId) async {
    await backend.detachDocumentFile(_requiredHandle(), documentId, fileId);
    await _loadCurrent();
    notifyListeners();
  }

  Future<VaultFile?> importDocumentImage(
    String documentId,
    String name,
    String mimeType,
    Uint8List data,
  ) async {
    final handle = _handle;
    if (handle == null) return null;
    final file = await _tracked(
      'Encrypting and saving $name…',
      () => backend.importDocumentImage(handle, documentId, name, mimeType, data),
    );
    await _loadCurrent();
    notifyListeners();
    return file;
  }

  Future<Uint8List> readFile(String fileId) async {
    return backend.readFile(_requiredHandle(), fileId);
  }

  Future<VaultVideoStream> startVideoStream(String fileId) async {
    return backend.startVideoStream(_requiredHandle(), fileId);
  }

  Future<void> stopVideoStream(String streamId) async {
    try {
      await backend.stopVideoStream(streamId);
    } catch (_) {}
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
    await backend.renameFile(_requiredHandle(), fileId, name);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> deleteFile(String fileId) async {
    await backend.deleteFile(_requiredHandle(), fileId);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> restoreFile(String fileId) async {
    await backend.restoreFile(_requiredHandle(), fileId);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> purgeFile(String fileId) async {
    await backend.purgeFile(_requiredHandle(), fileId);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> exportFile(String fileId, String destination) async {
    await _tracked('Exporting file…', () => backend.exportFile(_requiredHandle(), fileId, destination));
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
    await backend.updateNote(_requiredHandle(), noteId, title, body);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> deleteNote(String noteId) async {
    await backend.deleteNote(_requiredHandle(), noteId);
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
    _itemTags = await backend.listItemTags(handle, collection.id);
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
      _requiredHandle(),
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
      backend.revealSecret(_requiredHandle(), secretId, passphrase);

  Future<void> deleteSecret(String secretId) async {
    await backend.deleteSecret(_requiredHandle(), secretId);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> restoreSecret(String secretId) async {
    await backend.restoreSecret(_requiredHandle(), secretId);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> purgeSecret(String secretId) async {
    await backend.purgeSecret(_requiredHandle(), secretId);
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
    if (_handle != handle) return;
    await _loadCurrent();
    notifyListeners();
  }

  Future<String?> refreshLink(String linkId) async {
    final handle = _handle;
    if (handle == null) return 'The vault is locked.';
    if (!_fetchLinkMetadata) {
      return 'Metadata fetching is turned off in Settings.';
    }
    try {
      await backend.enrichLink(handle, linkId);
      _linkThumbnails.remove(linkId);
      if (_handle != handle) return null;
      await _loadCurrent();
      notifyListeners();
      return null;
    } catch (e) {
      // A failed fetch marks the link as failed in the backend; reload even on
      // failure so the list stops showing the stale pending status.
      _linkThumbnails.remove(linkId);
      if (_handle == handle) {
        try {
          await _loadCurrent();
        } catch (_) {}
        notifyListeners();
      }
      return friendlyError(e);
    }
  }

  Future<void> updateLink(
    String linkId, {
    required String folderId,
    required String title,
    required String notes,
  }) async {
    await backend.updateLink(_requiredHandle(), linkId, folderId: folderId, title: title, notes: notes);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> deleteLink(String linkId) async {
    await backend.deleteLink(_requiredHandle(), linkId);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> restoreLink(String linkId) async {
    await backend.restoreLink(_requiredHandle(), linkId);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> purgeLink(String linkId) async {
    await backend.purgeLink(_requiredHandle(), linkId);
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
    if (_handle != handle) return null;
    _linkThumbnails[linkId] = bytes;
    return bytes;
  }

  Future<void> setFetchLinkMetadata(bool enabled) async {
    final handle = _handle;
    if (handle == null) return;
    final previous = _fetchLinkMetadata;
    try {
      await backend.setSetting(handle, 'fetch_link_metadata', enabled ? 'true' : 'false');
    } catch (_) {
      if (_handle == handle) _fetchLinkMetadata = previous;
      rethrow;
    }
    if (_handle != handle) return;
    _fetchLinkMetadata = enabled;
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
    final seq = ++_globalSearchSeq;
    final query = _globalQuery;
    final types = _globalTypes.toList();
    final collectionId = _globalCollection;
    final tagIds = _globalTagIds.toList();
    final days = _globalDays;
    final favouritesOnly = _globalFavouritesOnly;
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    try {
      final hits = await backend.searchGlobal(
        handle,
        query: query,
        itemTypes: types,
        collectionIds: collectionId.isEmpty ? const [] : [collectionId],
        tagIds: tagIds,
        updatedAfter: days > 0 ? now - days * 86400 : 0,
        favouritesOnly: favouritesOnly,
      );
      if (_handle != handle || seq != _globalSearchSeq) return;
      _globalHits = hits;
      notifyListeners();
    } catch (e) {
      if (_handle != handle || seq != _globalSearchSeq) return;
      _globalHits = [];
      _error = friendlyError(e);
      notifyListeners();
    }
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
    _recentItems = await backend.recentItems(handle, 200);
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

  Future<String?> openSmartFolder(String id) async {
    final handle = _handle;
    if (handle == null) return 'The vault is locked.';
    _activeSmartFolderId = id;
    try {
      final hits = await backend.runSmartFolder(handle, id);
      if (_handle != handle) return null;
      _smartHits = hits;
      notifyListeners();
      return null;
    } catch (e) {
      if (_handle != handle) return null;
      _smartHits = [];
      notifyListeners();
      return friendlyError(e);
    }
  }

  /// Switches to the hit's collection and section so the shell can open it.
  Future<void> focusHit(GlobalSearchHit hit) async {
    final target = _collections.where((c) => c.id == hit.collectionId).firstOrNull;
    if (target != null && target.id != _current?.id) {
      _current = target;
      await _loadCurrent();
    }
    if (target != null && target.id != _defaultCollectionId) {
      _section = VaultSection.collection;
    } else {
      _section = switch (hit.itemType) {
        'note' => VaultSection.notes,
        'file' => switch (fileKindFor(hit.title, '')) {
            VaultFileKind.photo => VaultSection.photos,
            VaultFileKind.video => VaultSection.videos,
            VaultFileKind.document => VaultSection.documentFiles,
            VaultFileKind.other => VaultSection.files,
          },
        'document' => VaultSection.documents,
        'secret' => VaultSection.secrets,
        'link' => VaultSection.links,
        _ => _section,
      };
    }
    notifyListeners();
  }

  Future<void> renameFolder(String folderId, String name) async {
    await backend.renameFolder(_requiredHandle(), folderId, name);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> deleteFolder(String folderId) async {
    await backend.deleteFolder(_requiredHandle(), folderId);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> moveFile(String fileId, String folderId) async {
    await backend.moveFile(_requiredHandle(), fileId, folderId);
    await _loadCurrent();
    notifyListeners();
  }

  Future<BackupInfo> createBackup(String destination) => _tracked(
        'Writing encrypted backup…',
        () => backend.createBackup(_requiredHandle(), destination),
      );

  Future<BackupSummary> verifyBackup(String path, String passphrase) => _tracked(
        'Verifying backup…',
        () => backend.verifyBackup(path, passphrase),
      );

  Future<BackupSummary> verifyBackupWithRecovery(String path, String phrase) => _tracked(
        'Verifying backup…',
        () => backend.verifyBackupWithRecovery(path, phrase),
      );

  Future<RestoreResult> restoreBackupInPlace(String path, String passphrase) {
    final handle = _requiredHandle();
    return _restoreInPlace(
      handle,
      () => backend.restoreBackupInPlace(handle, vaultPath, path, passphrase),
    );
  }

  Future<RestoreResult> restoreBackupInPlaceWithRecovery(String path, String phrase) {
    final handle = _requiredHandle();
    return _restoreInPlace(
      handle,
      () => backend.restoreBackupInPlaceWithRecovery(handle, vaultPath, path, phrase),
    );
  }

  Future<RestoreResult> _restoreInPlace(
    int handle,
    Future<RestoreResult> Function() action,
  ) async {
    try {
      final result = await _tracked('Restoring vault…', action);
      try {
        await backend.lock(handle);
      } catch (_) {}
      _loadGeneration++;
      _clearSessionFields();
      _helloEnrolled = false;
      _restoreNotice = result;
      _busy = false;
      notifyListeners();
      return result;
    } catch (e) {
      var sessionAlive = true;
      try {
        await backend.sessionUnlockedWithRecovery(handle);
      } catch (_) {
        sessionAlive = false;
      }
      if (!sessionAlive) {
        _loadGeneration++;
        _clearSessionFields();
        _helloEnrolled = false;
        _restoreNotice = null;
        _error =
            'Restore failed: ${friendlyError(e)} Your original vault is intact — unlock it with your current passphrase.';
        _busy = false;
        notifyListeners();
      }
      rethrow;
    }
  }

  Future<void> restoreNote(String noteId) async {
    await backend.restoreNote(_requiredHandle(), noteId);
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> purgeNote(String noteId) async {
    await backend.purgeNote(_requiredHandle(), noteId);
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
    if (text.contains('reminder title is required')) {
      return 'Give the reminder a title.';
    }
    if (text.contains('reminder title is too long')) {
      return 'Keep the reminder title under 200 characters.';
    }
    if (text.contains('reminder note is too long')) {
      return 'Keep the reminder note under 5000 characters.';
    }
    if (text.contains('reminder time is required')) {
      return 'Choose a date and time for the reminder.';
    }
    if (text.contains('reminder link item') || text.contains('reminder link needs')) {
      return 'The linked item is not available in this collection.';
    }
    return text
        .replaceFirst('StateError: ', '')
        .replaceFirst('Bad state: ', '')
        .replaceFirst('Exception: ', '');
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
