import 'dart:typed_data';

import 'backend.dart';
import 'models.dart';
import 'src/rust/api.dart' as rust;

export 'src/rust/frb_generated.dart' show RustLib;

BigInt _h(int handle) => BigInt.from(handle);

VaultCollection _collection(rust.BridgeCollection c) => VaultCollection(
      id: c.id,
      name: c.name,
      icon: c.icon,
      colour: c.colour,
      sortOrder: c.sortOrder,
    );

VaultFile _file(rust.BridgeFile f) => VaultFile(
      id: f.id,
      collectionId: f.collectionId,
      folderId: f.folderId,
      name: f.name,
      mimeType: f.mimeType,
      sizeBytes: f.sizeBytes,
      chunkCount: f.chunkCount,
      deletedAt: f.deletedAt,
      createdAt: f.createdAt,
      updatedAt: f.updatedAt,
    );

VaultNote _note(rust.BridgeNote n) => VaultNote(
      id: n.id,
      collectionId: n.collectionId,
      title: n.title,
      body: n.body,
      deletedAt: n.deletedAt,
      createdAt: n.createdAt,
      updatedAt: n.updatedAt,
    );

VaultFolder _folder(rust.BridgeFolder f) => VaultFolder(
      id: f.id,
      collectionId: f.collectionId,
      parentId: f.parentId,
      name: f.name,
    );

/// Backend that forwards to the Rust core through flutter_rust_bridge.
class RustVaultBackend implements VaultBackend {
  @override
  Future<bool> vaultExists(String path) => rust.vaultExists(path: path);

  @override
  Future<String> createVault(String path, String passphrase) =>
      rust.createVault(path: path, passphrase: passphrase);

  @override
  Future<int> unlock(String path, String passphrase) async =>
      (await rust.unlockVault(path: path, passphrase: passphrase)).toInt();

  @override
  Future<int> unlockWithRecovery(String path, String phrase) async =>
      (await rust.unlockVaultWithRecovery(path: path, phrase: phrase)).toInt();

  @override
  Future<void> lock(int handle) => rust.lockVault(handle: _h(handle));

  @override
  Future<void> changePassphrase(int handle, String currentPassphrase, String newPassphrase) =>
      rust.changePassphrase(
        handle: _h(handle),
        currentPassphrase: currentPassphrase,
        newPassphrase: newPassphrase,
      );

  @override
  Future<void> resetPassphraseWithRecovery(int handle, String phrase, String newPassphrase) =>
      rust.resetPassphraseWithRecovery(
        handle: _h(handle),
        phrase: phrase,
        newPassphrase: newPassphrase,
      );

  @override
  Future<String> rotateRecoveryPhrase(int handle, String currentPassphrase) =>
      rust.rotateRecoveryPhrase(handle: _h(handle), currentPassphrase: currentPassphrase);

  @override
  Future<bool> sessionUnlockedWithRecovery(int handle) =>
      rust.sessionUnlockedWithRecovery(handle: _h(handle));

  @override
  Future<List<VaultCollection>> listCollections(int handle) async =>
      (await rust.listCollections(handle: _h(handle))).map(_collection).toList();

  @override
  Future<VaultCollection> createCollection(
    int handle,
    String name,
    String icon,
    String colour,
    int sortOrder,
  ) async =>
      _collection(await rust.createCollection(
        handle: _h(handle),
        name: name,
        icon: icon,
        colour: colour,
        sortOrder: sortOrder,
      ));

  @override
  Future<void> updateCollection(
    int handle,
    String id,
    String name,
    String icon,
    String colour,
    int sortOrder,
  ) =>
      rust.updateCollection(
        handle: _h(handle),
        id: id,
        name: name,
        icon: icon,
        colour: colour,
        sortOrder: sortOrder,
      );

  @override
  Future<void> renameCollection(int handle, String id, String name) =>
      rust.renameCollection(handle: _h(handle), id: id, name: name);

  @override
  Future<void> deleteCollection(int handle, String id) =>
      rust.deleteCollection(handle: _h(handle), id: id);

  @override
  Future<void> moveItem(
    int handle,
    String itemType,
    String itemId,
    String targetCollectionId,
  ) =>
      rust.moveItem(
        handle: _h(handle),
        itemType: itemType,
        itemId: itemId,
        targetCollectionId: targetCollectionId,
      );

  @override
  Future<List<VaultFile>> listFiles(
    int handle,
    String collectionId, {
    bool includeDeleted = false,
  }) async =>
      (await rust.listFiles(
        handle: _h(handle),
        collectionId: collectionId,
        includeDeleted: includeDeleted,
      ))
          .map(_file)
          .toList();

  @override
  Future<VaultFile> importFile(
    int handle,
    String collectionId,
    String name,
    String mimeType,
    Uint8List data,
  ) async =>
      _file(await rust.importFile(
        handle: _h(handle),
        collectionId: collectionId,
        name: name,
        mimeType: mimeType,
        data: data,
      ));

  @override
  Future<Uint8List> readFile(int handle, String fileId) =>
      rust.readFile(handle: _h(handle), fileId: fileId);

  @override
  Future<Uint8List> readFileRange(int handle, String fileId, int offset, int len) =>
      rust.readFileRange(
        handle: _h(handle),
        fileId: fileId,
        offset: BigInt.from(offset),
        len: BigInt.from(len),
      );

  @override
  Future<VaultVideoStream> startVideoStream(int handle, String fileId) async {
    final stream = await rust.startVideoStream(handle: _h(handle), fileId: fileId);
    return VaultVideoStream(
      id: stream.id,
      url: stream.url,
      mimeType: stream.mimeType,
      sizeBytes: stream.sizeBytes,
    );
  }

  @override
  Future<void> stopVideoStream(String streamId) => rust.stopVideoStream(id: streamId);

  @override
  Future<Uint8List?> readFileThumbnail(int handle, String fileId) =>
      rust.readFileThumbnail(handle: _h(handle), fileId: fileId);

  @override
  Future<void> setFileThumbnail(int handle, String fileId, Uint8List data) =>
      rust.setFileThumbnail(handle: _h(handle), fileId: fileId, data: data);

  @override
  Future<void> renameFile(int handle, String fileId, String name) =>
      rust.renameFile(handle: _h(handle), fileId: fileId, newName: name);

  @override
  Future<void> moveFile(int handle, String fileId, String folderId) =>
      rust.moveFile(handle: _h(handle), fileId: fileId, folderId: folderId);

  @override
  Future<void> exportFile(int handle, String fileId, String destination) =>
      rust.exportFile(handle: _h(handle), fileId: fileId, destination: destination);

  @override
  Future<void> deleteFile(int handle, String fileId) =>
      rust.deleteFile(handle: _h(handle), fileId: fileId);

  @override
  Future<void> restoreFile(int handle, String fileId) =>
      rust.restoreFile(handle: _h(handle), fileId: fileId);

  @override
  Future<void> purgeFile(int handle, String fileId) =>
      rust.purgeFile(handle: _h(handle), fileId: fileId);

  @override
  Future<List<VaultFolder>> listFolders(int handle, String collectionId) async =>
      (await rust.listFolders(handle: _h(handle), collectionId: collectionId))
          .map(_folder)
          .toList();

  @override
  Future<VaultFolder> createFolder(
    int handle,
    String collectionId,
    String parentId,
    String name,
  ) async =>
      _folder(await rust.createFolder(
        handle: _h(handle),
        collectionId: collectionId,
        parentId: parentId,
        name: name,
      ));

  @override
  Future<void> renameFolder(int handle, String folderId, String name) =>
      rust.renameFolder(handle: _h(handle), folderId: folderId, newName: name);

  @override
  Future<void> deleteFolder(int handle, String folderId) =>
      rust.deleteFolder(handle: _h(handle), folderId: folderId);

  @override
  Future<List<VaultNote>> listNotes(
    int handle,
    String collectionId, {
    bool includeDeleted = false,
  }) async =>
      (await rust.listNotes(
        handle: _h(handle),
        collectionId: collectionId,
        includeDeleted: includeDeleted,
      ))
          .map(_note)
          .toList();

  @override
  Future<VaultNote> createNote(int handle, String collectionId, String title, String body) async =>
      _note(await rust.createNote(
        handle: _h(handle),
        collectionId: collectionId,
        title: title,
        body: body,
      ));

  @override
  Future<VaultNote> updateNote(int handle, String noteId, String title, String body) async =>
      _note(await rust.updateNote(handle: _h(handle), noteId: noteId, title: title, body: body));

  @override
  Future<void> deleteNote(int handle, String noteId) =>
      rust.deleteNote(handle: _h(handle), noteId: noteId);

  @override
  Future<void> restoreNote(int handle, String noteId) =>
      rust.restoreNote(handle: _h(handle), noteId: noteId);

  @override
  Future<void> purgeNote(int handle, String noteId) =>
      rust.purgeNote(handle: _h(handle), noteId: noteId);

  @override
  Future<StorageUsage> storageUsage(int handle, String collectionId) async {
    final u = await rust.storageUsage(handle: _h(handle), collectionId: collectionId);
    return StorageUsage(
      usedBytes: u.usedBytes,
      fileCount: u.fileCount,
      noteCount: u.noteCount,
    );
  }

  @override
  Future<List<SearchResult>> search(int handle, String collectionId, String query) async =>
      (await rust.search(handle: _h(handle), collectionId: collectionId, query: query))
          .map((h) => SearchResult(itemType: h.itemType, itemId: h.itemId, title: h.title))
          .toList();

  @override
  Future<void> addFavourite(
    int handle,
    String collectionId,
    String itemType,
    String itemId,
  ) =>
      rust.addFavourite(
        handle: _h(handle),
        collectionId: collectionId,
        itemType: itemType,
        itemId: itemId,
      );

  @override
  Future<void> removeFavourite(int handle, String itemType, String itemId) =>
      rust.removeFavourite(handle: _h(handle), itemType: itemType, itemId: itemId);

  @override
  Future<List<Favourite>> listFavourites(int handle, String collectionId) async =>
      (await rust.listFavourites(handle: _h(handle), collectionId: collectionId))
          .map((f) => Favourite(itemType: f.itemType, itemId: f.itemId))
          .toList();

  @override
  Future<List<VaultTag>> listTags(int handle, String collectionId) async =>
      (await rust.listTags(handle: _h(handle), collectionId: collectionId))
          .map((t) => VaultTag(
                id: t.id,
                collectionId: t.collectionId,
                name: t.name,
                colour: t.colour,
              ))
          .toList();

  @override
  Future<VaultTag> createTag(int handle, String collectionId, String name, String colour) async {
    final t = await rust.createTag(
      handle: _h(handle),
      collectionId: collectionId,
      name: name,
      colour: colour,
    );
    return VaultTag(id: t.id, collectionId: t.collectionId, name: t.name, colour: t.colour);
  }

  @override
  Future<void> deleteTag(int handle, String tagId) =>
      rust.deleteTag(handle: _h(handle), tagId: tagId);

  @override
  Future<void> addNoteTag(int handle, String noteId, String tagId) =>
      rust.addNoteTag(handle: _h(handle), noteId: noteId, tagId: tagId);

  @override
  Future<void> removeNoteTag(int handle, String noteId, String tagId) =>
      rust.removeNoteTag(handle: _h(handle), noteId: noteId, tagId: tagId);

  @override
  Future<List<NoteTag>> listNoteTags(int handle, String collectionId) async =>
      (await rust.listNoteTags(handle: _h(handle), collectionId: collectionId))
          .map((nt) => NoteTag(noteId: nt.noteId, tagId: nt.tagId))
          .toList();

  @override
  Future<BackupInfo> createBackup(int handle, String destination) async {
    final info = await rust.createBackup(handle: _h(handle), destination: destination);
    return BackupInfo(
      destination: info.destination,
      bytes: info.bytes,
      entryCount: info.entryCount,
    );
  }

  @override
  Future<BackupSummary> verifyBackup(String path, String passphrase) async {
    final s = await rust.verifyBackup(path: path, passphrase: passphrase);
    return _summary(s);
  }

  @override
  Future<BackupSummary> verifyBackupWithRecovery(String path, String phrase) async {
    final s = await rust.verifyBackupWithRecovery(path: path, phrase: phrase);
    return _summary(s);
  }

  @override
  Future<RestoreResult> restoreBackupInPlace(
    int handle,
    String vaultPath,
    String path,
    String passphrase,
  ) async {
    final r = await rust.restoreBackupInPlace(
      handle: _h(handle),
      vaultPath: vaultPath,
      backupPath: path,
      passphrase: passphrase,
    );
    return _restoreResult(r);
  }

  @override
  Future<RestoreResult> restoreBackupInPlaceWithRecovery(
    int handle,
    String vaultPath,
    String path,
    String phrase,
  ) async {
    final r = await rust.restoreBackupInPlaceWithRecovery(
      handle: _h(handle),
      vaultPath: vaultPath,
      backupPath: path,
      phrase: phrase,
    );
    return _restoreResult(r);
  }

  RestoreResult _restoreResult(rust.BridgeRestoreResult r) => RestoreResult(
        vaultId: r.vaultId,
        createdAt: r.createdAt,
        entryCount: r.entryCount,
        backupBytes: r.backupBytes,
        safetyCopy: r.safetyCopy,
      );

  BackupSummary _summary(rust.BridgeBackupSummary s) => BackupSummary(
        vaultId: s.vaultId,
        createdAt: s.createdAt,
        entryCount: s.entryCount,
        backupBytes: s.backupBytes,
      );

  VaultSecret _secret(rust.BridgeSecret s) => VaultSecret(
        id: s.id,
        collectionId: s.collectionId,
        folderId: s.folderId,
        kind: s.kind,
        title: s.title,
        username: s.username,
        url: s.url,
        notes: s.notes,
        expiry: s.expiry,
        deletedAt: s.deletedAt,
        createdAt: s.createdAt,
        updatedAt: s.updatedAt,
      );

  @override
  Future<List<VaultSecret>> listSecrets(
    int handle,
    String collectionId, {
    bool includeDeleted = false,
  }) async =>
      (await rust.listSecrets(
        handle: _h(handle),
        collectionId: collectionId,
        includeDeleted: includeDeleted,
      ))
          .map(_secret)
          .toList();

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
  }) async =>
      _secret(await rust.createSecret(
        handle: _h(handle),
        collectionId: collectionId,
        folderId: folderId,
        kind: kind,
        title: title,
        username: username,
        value: value,
        url: url,
        notes: notes,
        expiry: expiry,
      ));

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
  }) async =>
      _secret(await rust.updateSecret(
        handle: _h(handle),
        secretId: secretId,
        folderId: folderId,
        kind: kind,
        title: title,
        username: username,
        value: value,
        url: url,
        notes: notes,
        expiry: expiry,
      ));

  @override
  Future<String> revealSecret(int handle, String secretId, String passphrase) =>
      rust.revealSecret(handle: _h(handle), secretId: secretId, passphrase: passphrase);

  @override
  Future<void> deleteSecret(int handle, String secretId) =>
      rust.deleteSecret(handle: _h(handle), secretId: secretId);

  @override
  Future<void> restoreSecret(int handle, String secretId) =>
      rust.restoreSecret(handle: _h(handle), secretId: secretId);

  @override
  Future<void> purgeSecret(int handle, String secretId) =>
      rust.purgeSecret(handle: _h(handle), secretId: secretId);

  @override
  Future<void> addItemTag(int handle, String itemType, String itemId, String tagId) =>
      rust.addItemTag(handle: _h(handle), itemType: itemType, itemId: itemId, tagId: tagId);

  @override
  Future<void> removeItemTag(int handle, String itemType, String itemId, String tagId) =>
      rust.removeItemTag(handle: _h(handle), itemType: itemType, itemId: itemId, tagId: tagId);

  @override
  Future<List<ItemTag>> listItemTags(int handle, String collectionId) async =>
      (await rust.listItemTags(handle: _h(handle), collectionId: collectionId))
          .map((t) => ItemTag(itemType: t.itemType, itemId: t.itemId, tagId: t.tagId))
          .toList();

  VaultDocument _document(rust.BridgeDocument d) => VaultDocument(
        id: d.id,
        collectionId: d.collectionId,
        folderId: d.folderId,
        category: d.category,
        title: d.title,
        number: d.number,
        issueDate: d.issueDate,
        expiry: d.expiry,
        notes: d.notes,
        customFields: d.customFields
            .map((f) => DocumentField(label: f.label, value: f.value))
            .toList(),
        fileIds: d.fileIds,
        attachments: d.attachments.map(_file).toList(),
        deletedAt: d.deletedAt,
        createdAt: d.createdAt,
        updatedAt: d.updatedAt,
      );

  List<rust.BridgeDocumentField> _coreFields(List<DocumentField> fields) =>
      fields.map((f) => rust.BridgeDocumentField(label: f.label, value: f.value)).toList();


  @override
  Future<List<VaultDocument>> listDocuments(
    int handle,
    String collectionId, {
    bool includeDeleted = false,
  }) async =>
      (await rust.listDocuments(
        handle: _h(handle),
        collectionId: collectionId,
        includeDeleted: includeDeleted,
      ))
          .map(_document)
          .toList();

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
  }) async =>
      _document(await rust.createDocument(
        handle: _h(handle),
        collectionId: collectionId,
        folderId: folderId,
        category: category,
        title: title,
        number: number,
        issueDate: issueDate,
        expiry: expiry,
        notes: notes,
        customFields: _coreFields(customFields),
      ));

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
  }) async =>
      _document(await rust.updateDocument(
        handle: _h(handle),
        documentId: documentId,
        folderId: folderId,
        category: category,
        title: title,
        number: number,
        issueDate: issueDate,
        expiry: expiry,
        notes: notes,
        customFields: _coreFields(customFields),
      ));

  @override
  Future<void> deleteDocument(int handle, String documentId) =>
      rust.deleteDocument(handle: _h(handle), documentId: documentId);

  @override
  Future<void> restoreDocument(int handle, String documentId) =>
      rust.restoreDocument(handle: _h(handle), documentId: documentId);

  @override
  Future<void> purgeDocument(int handle, String documentId) =>
      rust.purgeDocument(handle: _h(handle), documentId: documentId);

  @override
  Future<void> attachDocumentFile(int handle, String documentId, String fileId) =>
      rust.attachDocumentFile(handle: _h(handle), documentId: documentId, fileId: fileId);

  @override
  Future<void> detachDocumentFile(int handle, String documentId, String fileId) =>
      rust.detachDocumentFile(handle: _h(handle), documentId: documentId, fileId: fileId);

  @override
  Future<VaultFile> importDocumentImage(
    int handle,
    String documentId,
    String name,
    String mimeType,
    Uint8List data,
  ) async =>
      _file(await rust.importDocumentImage(
        handle: _h(handle),
        documentId: documentId,
        name: name,
        mimeType: mimeType,
        data: data,
      ));

  @override
  Future<List<ExpiringItem>> expiringItems(int handle, String collectionId, int withinDays) async =>
      (await rust.expiringItems(
        handle: _h(handle),
        collectionId: collectionId,
        withinDays: withinDays,
      ))
          .map((i) => ExpiringItem(
                itemType: i.itemType,
                itemId: i.itemId,
                title: i.title,
                expiry: i.expiry,
                daysLeft: i.daysLeft,
              ))
          .toList();

  VaultReminder _reminder(rust.BridgeReminder r) => VaultReminder(
        id: r.id,
        collectionId: r.collectionId,
        title: r.title,
        note: r.note,
        remindAt: r.remindAt,
        itemType: r.itemType,
        itemId: r.itemId,
        done: r.done,
        createdAt: r.createdAt,
        updatedAt: r.updatedAt,
      );

  @override
  Future<List<VaultReminder>> listReminders(int handle, String collectionId) async =>
      (await rust.listReminders(handle: _h(handle), collectionId: collectionId))
          .map(_reminder)
          .toList();

  @override
  Future<VaultReminder> createReminder(
    int handle,
    String collectionId, {
    required String title,
    required String note,
    required int remindAt,
    required String itemType,
    required String itemId,
  }) async =>
      _reminder(await rust.createReminder(
        handle: _h(handle),
        collectionId: collectionId,
        title: title,
        note: note,
        remindAt: remindAt,
        itemType: itemType,
        itemId: itemId,
      ));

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
  }) async =>
      _reminder(await rust.updateReminder(
        handle: _h(handle),
        reminderId: reminderId,
        title: title,
        note: note,
        remindAt: remindAt,
        itemType: itemType,
        itemId: itemId,
        done: done,
      ));

  @override
  Future<VaultReminder> setReminderDone(int handle, String reminderId, bool done) async =>
      _reminder(await rust.setReminderDone(
        handle: _h(handle),
        reminderId: reminderId,
        done: done,
      ));

  @override
  Future<void> deleteReminder(int handle, String reminderId) =>
      rust.deleteReminder(handle: _h(handle), reminderId: reminderId);

  VaultLink _link(rust.BridgeLink l) => VaultLink(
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
        playlist: l.playlist
            .map((p) => PlaylistEntry(title: p.title, url: p.url))
            .toList(),
        notes: l.notes,
        status: l.status,
        hasThumbnail: l.hasThumbnail,
        deletedAt: l.deletedAt,
        createdAt: l.createdAt,
        updatedAt: l.updatedAt,
      );

  @override
  Future<List<VaultLink>> listLinks(int handle, String collectionId, {bool includeDeleted = false}) async =>
      (await rust.listLinks(
        handle: _h(handle),
        collectionId: collectionId,
        includeDeleted: includeDeleted,
      ))
          .map(_link)
          .toList();

  @override
  Future<VaultLink> addLink(
    int handle,
    String collectionId, {
    required String folderId,
    required String url,
    required String notes,
  }) async =>
      _link(await rust.addLink(
        handle: _h(handle),
        collectionId: collectionId,
        folderId: folderId,
        url: url,
        notes: notes,
      ));

  @override
  Future<VaultLink> updateLink(
    int handle,
    String linkId, {
    required String folderId,
    required String title,
    required String notes,
  }) async =>
      _link(await rust.updateLink(
        handle: _h(handle),
        linkId: linkId,
        folderId: folderId,
        title: title,
        notes: notes,
      ));

  @override
  Future<VaultLink> enrichLink(int handle, String linkId) async =>
      _link(await rust.enrichLink(handle: _h(handle), linkId: linkId));

  @override
  Future<void> deleteLink(int handle, String linkId) =>
      rust.deleteLink(handle: _h(handle), linkId: linkId);

  @override
  Future<void> restoreLink(int handle, String linkId) =>
      rust.restoreLink(handle: _h(handle), linkId: linkId);

  @override
  Future<void> purgeLink(int handle, String linkId) =>
      rust.purgeLink(handle: _h(handle), linkId: linkId);

  @override
  Future<Uint8List> linkThumbnail(int handle, String linkId) =>
      rust.linkThumbnail(handle: _h(handle), linkId: linkId);

  @override
  Future<String> getSetting(int handle, String key, String defaultValue) =>
      rust.getSetting(handle: _h(handle), key: key, defaultValue: defaultValue);

  @override
  Future<void> setSetting(int handle, String key, String value) =>
      rust.setSetting(handle: _h(handle), key: key, value: value);

  GlobalSearchHit _globalHit(rust.BridgeGlobalHit h) => GlobalSearchHit(
        itemType: h.itemType,
        itemId: h.itemId,
        title: h.title,
        collectionId: h.collectionId,
        collectionName: h.collectionName,
        createdAt: h.createdAt,
        updatedAt: h.updatedAt,
      );

  SmartFolder _smartFolder(rust.BridgeSmartFolder f) => SmartFolder(
        id: f.id,
        collectionId: f.collectionId,
        name: f.name,
        query: f.query,
        types: f.types,
        tagIds: f.tagIds,
        days: f.days,
        favouritesOnly: f.favouritesOnly,
        createdAt: f.createdAt,
      );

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
      (await rust.searchGlobal(
        handle: _h(handle),
        query: query,
        itemTypes: itemTypes,
        collectionIds: collectionIds,
        tagIds: tagIds,
        updatedAfter: updatedAfter,
        updatedBefore: updatedBefore,
        favouritesOnly: favouritesOnly,
      ))
          .map(_globalHit)
          .toList();

  @override
  Future<List<GlobalSearchHit>> recentItems(int handle, int limit) async =>
      (await rust.recentItems(handle: _h(handle), limit: limit)).map(_globalHit).toList();

  @override
  Future<List<SmartFolder>> listSmartFolders(int handle, String collectionId) async =>
      (await rust.listSmartFolders(handle: _h(handle), collectionId: collectionId))
          .map(_smartFolder)
          .toList();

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
  }) async =>
      _smartFolder(await rust.createSmartFolder(
        handle: _h(handle),
        collectionId: collectionId,
        name: name,
        query: query,
        types: types,
        tagIds: tagIds,
        days: days,
        favouritesOnly: favouritesOnly,
      ));

  @override
  Future<void> deleteSmartFolder(int handle, String smartFolderId) =>
      rust.deleteSmartFolder(handle: _h(handle), smartFolderId: smartFolderId);

  @override
  Future<List<GlobalSearchHit>> runSmartFolder(int handle, String smartFolderId) async =>
      (await rust.runSmartFolder(handle: _h(handle), smartFolderId: smartFolderId))
          .map(_globalHit)
          .toList();

  @override
  Future<Uint8List> biometricEnroll(int handle) => rust.biometricEnroll(handle: _h(handle));

  @override
  Future<bool> biometricEnrolled(String path) => rust.biometricEnrolled(path: path);

  @override
  Future<void> biometricDisable(int handle) => rust.biometricDisable(handle: _h(handle));

  @override
  Future<int> unlockWithBiometric(String path, Uint8List secret) async =>
      (await rust.unlockVaultWithBiometric(path: path, secret: secret)).toInt();
}
