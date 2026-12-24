import 'dart:typed_data';

import 'models.dart';

/// The Dart-facing vault API. Keys live only in the Rust core; a session is an
/// opaque integer handle and plaintext crosses this boundary only for display.
abstract class VaultBackend {
  Future<bool> vaultExists(String path);
  Future<String> createVault(String path, String passphrase);
  Future<int> unlock(String path, String passphrase);
  Future<int> unlockWithRecovery(String path, String phrase);
  Future<void> lock(int handle);
  Future<void> changePassphrase(int handle, String newPassphrase);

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
