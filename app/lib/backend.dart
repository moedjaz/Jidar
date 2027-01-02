import 'dart:typed_data';

import 'models.dart';

/// A loopback-only decrypting stream for a video file. The URL carries a
/// random per-session capability token and stops when the vault locks.
class VaultVideoStream {
  const VaultVideoStream({
    required this.id,
    required this.url,
    required this.mimeType,
    required this.sizeBytes,
  });

  final String id;
  final String url;
  final String mimeType;
  final int sizeBytes;
}

/// The Dart-facing vault API. Keys live only in the Rust core; a session is an
/// opaque integer handle and plaintext crosses this boundary only for display.
abstract class VaultBackend
    implements VaultBackupBackend, VaultTagBackend, VaultSecretBackend, VaultDocumentBackend, VaultLinkBackend, VaultDiscoveryBackend, VaultBiometricBackend, VaultThumbnailBackend, VaultReminderBackend {
  Future<bool> vaultExists(String path);
  Future<String> createVault(String path, String passphrase);
  Future<int> unlock(String path, String passphrase);
  Future<int> unlockWithRecovery(String path, String phrase);
  Future<void> lock(int handle);
  Future<void> changePassphrase(int handle, String currentPassphrase, String newPassphrase);
  Future<void> resetPassphraseWithRecovery(int handle, String phrase, String newPassphrase);
  Future<String> rotateRecoveryPhrase(int handle, String currentPassphrase);
  Future<bool> sessionUnlockedWithRecovery(int handle);

  Future<List<VaultCollection>> listCollections(int handle);
  Future<VaultCollection> createCollection(
    int handle,
    String name,
    String icon,
    String colour,
    int sortOrder,
  );
  Future<void> updateCollection(
    int handle,
    String id,
    String name,
    String icon,
    String colour,
    int sortOrder,
  );
  Future<void> renameCollection(int handle, String id, String name);
  Future<void> deleteCollection(int handle, String id);

  /// Moves one item (file, note, document, secret or link) into another
  /// collection, re-wrapping file keys under the destination collection key.
  Future<void> moveItem(int handle, String itemType, String itemId, String targetCollectionId);

  Future<List<VaultFile>> listFiles(int handle, String collectionId, {bool includeDeleted = false});
  Future<VaultFile> importFile(
    int handle,
    String collectionId,
    String name,
    String mimeType,
    Uint8List data,
  );
  Future<Uint8List> readFile(int handle, String fileId);
  Future<Uint8List> readFileRange(int handle, String fileId, int offset, int len);
  Future<VaultVideoStream> startVideoStream(int handle, String fileId);
  Future<void> stopVideoStream(String streamId);
  Future<void> renameFile(int handle, String fileId, String name);
  Future<void> moveFile(int handle, String fileId, String folderId);
  Future<void> exportFile(int handle, String fileId, String destination);
  Future<void> deleteFile(int handle, String fileId);
  Future<void> restoreFile(int handle, String fileId);
  Future<void> purgeFile(int handle, String fileId);

  Future<List<VaultFolder>> listFolders(int handle, String collectionId);
  Future<VaultFolder> createFolder(int handle, String collectionId, String parentId, String name);
  Future<void> renameFolder(int handle, String folderId, String name);
  Future<void> deleteFolder(int handle, String folderId);

  Future<List<VaultNote>> listNotes(int handle, String collectionId, {bool includeDeleted = false});
  Future<VaultNote> createNote(int handle, String collectionId, String title, String body);
  Future<VaultNote> updateNote(int handle, String noteId, String title, String body);
  Future<void> deleteNote(int handle, String noteId);
  Future<void> restoreNote(int handle, String noteId);
  Future<void> purgeNote(int handle, String noteId);

  Future<StorageUsage> storageUsage(int handle, String collectionId);
  Future<List<SearchResult>> search(int handle, String collectionId, String query);
  Future<void> addFavourite(int handle, String collectionId, String itemType, String itemId);
  Future<void> removeFavourite(int handle, String itemType, String itemId);
  Future<List<Favourite>> listFavourites(int handle, String collectionId);
}

/// Backup, restore and verify operations. Verification works on a backup file
/// and the vault passphrase or recovery phrase; in-place restore also needs the
/// open session handle so the core can lock and close it before the swap.
abstract class VaultBackupBackend {
  Future<BackupInfo> createBackup(int handle, String destination);
  Future<BackupSummary> verifyBackup(String path, String passphrase);
  Future<BackupSummary> verifyBackupWithRecovery(String path, String phrase);
  Future<RestoreResult> restoreBackupInPlace(
    int handle,
    String vaultPath,
    String path,
    String passphrase,
  );
  Future<RestoreResult> restoreBackupInPlaceWithRecovery(
    int handle,
    String vaultPath,
    String path,
    String phrase,
  );
}

/// Tag operations for notes.
abstract class VaultTagBackend {
  Future<List<VaultTag>> listTags(int handle, String collectionId);
  Future<VaultTag> createTag(int handle, String collectionId, String name, String colour);
  Future<void> deleteTag(int handle, String tagId);
  Future<void> addNoteTag(int handle, String noteId, String tagId);
  Future<void> removeNoteTag(int handle, String noteId, String tagId);
  Future<List<NoteTag>> listNoteTags(int handle, String collectionId);
  Future<void> addItemTag(int handle, String itemType, String itemId, String tagId);
  Future<void> removeItemTag(int handle, String itemType, String itemId, String tagId);
  Future<List<ItemTag>> listItemTags(int handle, String collectionId);
}

/// Secrets manager operations.
abstract class VaultSecretBackend {
  Future<List<VaultSecret>> listSecrets(int handle, String collectionId, {bool includeDeleted = false});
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
  });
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
  });
  Future<String> revealSecret(int handle, String secretId, String passphrase);
  Future<void> deleteSecret(int handle, String secretId);
  Future<void> restoreSecret(int handle, String secretId);
  Future<void> purgeSecret(int handle, String secretId);
}

/// Document manager operations.
abstract class VaultDocumentBackend {
  Future<List<VaultDocument>> listDocuments(int handle, String collectionId, {bool includeDeleted = false});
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
  });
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
  });
  Future<void> deleteDocument(int handle, String documentId);
  Future<void> restoreDocument(int handle, String documentId);
  Future<void> purgeDocument(int handle, String documentId);
  Future<void> attachDocumentFile(int handle, String documentId, String fileId);
  Future<void> detachDocumentFile(int handle, String documentId, String fileId);
  Future<VaultFile> importDocumentImage(
    int handle,
    String documentId,
    String name,
    String mimeType,
    Uint8List data,
  );
  Future<List<ExpiringItem>> expiringItems(int handle, String collectionId, int withinDays);
}

/// Cross-collection search, smart folders and recently added items.
abstract class VaultDiscoveryBackend {
  Future<List<GlobalSearchHit>> searchGlobal(
    int handle, {
    required String query,
    List<String> itemTypes = const [],
    List<String> collectionIds = const [],
    List<String> tagIds = const [],
    int updatedAfter = 0,
    int updatedBefore = 0,
    bool favouritesOnly = false,
  });
  Future<List<GlobalSearchHit>> recentItems(int handle, int limit);
  Future<List<SmartFolder>> listSmartFolders(int handle, String collectionId);
  Future<SmartFolder> createSmartFolder(
    int handle,
    String collectionId, {
    required String name,
    required String query,
    required List<String> types,
    required List<String> tagIds,
    required int days,
    required bool favouritesOnly,
  });
  Future<void> deleteSmartFolder(int handle, String smartFolderId);
  Future<List<GlobalSearchHit>> runSmartFolder(int handle, String smartFolderId);
}
/// Link vault operations. Adding a link never touches the network; only
/// `enrichLink` fetches public metadata for it.
abstract class VaultLinkBackend {
  Future<List<VaultLink>> listLinks(int handle, String collectionId, {bool includeDeleted = false});
  Future<VaultLink> addLink(
    int handle,
    String collectionId, {
    required String folderId,
    required String url,
    required String notes,
  });
  Future<VaultLink> updateLink(
    int handle,
    String linkId, {
    required String folderId,
    required String title,
    required String notes,
  });
  Future<VaultLink> enrichLink(int handle, String linkId);
  Future<void> deleteLink(int handle, String linkId);
  Future<void> restoreLink(int handle, String linkId);
  Future<void> purgeLink(int handle, String linkId);
  Future<Uint8List> linkThumbnail(int handle, String linkId);
  Future<String> getSetting(int handle, String key, String defaultValue);
  Future<void> setSetting(int handle, String key, String value);
}

/// Personal reminders stored encrypted in the vault.
abstract class VaultReminderBackend {
  Future<List<VaultReminder>> listReminders(int handle, String collectionId);
  Future<VaultReminder> createReminder(
    int handle,
    String collectionId, {
    required String title,
    required String note,
    required int remindAt,
    required String itemType,
    required String itemId,
  });
  Future<VaultReminder> updateReminder(
    int handle,
    String reminderId, {
    required String title,
    required String note,
    required int remindAt,
    required String itemType,
    required String itemId,
    required bool done,
  });
  Future<VaultReminder> setReminderDone(int handle, String reminderId, bool done);
  Future<void> deleteReminder(int handle, String reminderId);
}

/// Encrypted display thumbnails stored inside the vault blob store.
abstract class VaultThumbnailBackend {
  Future<Uint8List?> readFileThumbnail(int handle, String fileId);
  Future<void> setFileThumbnail(int handle, String fileId, Uint8List data);
}

/// Platform unlock keys (Windows Hello). The passphrase always remains valid.
abstract class VaultBiometricBackend {
  Future<Uint8List> biometricEnroll(int handle);
  Future<bool> biometricEnrolled(String path);
  Future<void> biometricDisable(int handle);
  Future<int> unlockWithBiometric(String path, Uint8List secret);
}
