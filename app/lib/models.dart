/// Plain data types passed across the vault backend boundary.
/// They never contain key material.
class VaultCollection {
  const VaultCollection({
    required this.id,
    required this.name,
    required this.icon,
    required this.colour,
    required this.sortOrder,
  });

  final String id;
  final String name;
  final String icon;
  final String colour;
  final int sortOrder;

  VaultCollection copyWith({
    String? name,
    String? icon,
    String? colour,
    int? sortOrder,
  }) =>
      VaultCollection(
        id: id,
        name: name ?? this.name,
        icon: icon ?? this.icon,
        colour: colour ?? this.colour,
        sortOrder: sortOrder ?? this.sortOrder,
      );
}

class VaultFile {
  const VaultFile({
    required this.id,
    required this.collectionId,
    required this.folderId,
    required this.name,
    required this.mimeType,
    required this.sizeBytes,
    required this.chunkCount,
    required this.deletedAt,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String collectionId;
  final String folderId;
  final String name;
  final String mimeType;
  final int sizeBytes;
  final int chunkCount;
  final int deletedAt;
  final int createdAt;
  final int updatedAt;

  bool get isDeleted => deletedAt > 0;
}

class VaultNote {
  const VaultNote({
    required this.id,
    required this.collectionId,
    required this.title,
    required this.body,
    required this.deletedAt,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String collectionId;
  final String title;
  final String body;
  final int deletedAt;
  final int createdAt;
  final int updatedAt;

  bool get isDeleted => deletedAt > 0;
}

class VaultFolder {
  const VaultFolder({
    required this.id,
    required this.collectionId,
    required this.parentId,
    required this.name,
  });

  final String id;
  final String collectionId;
  final String parentId;
  final String name;
}

class SearchResult {
  const SearchResult({
    required this.itemType,
    required this.itemId,
    required this.title,
  });

  final String itemType;
  final String itemId;
  final String title;
}

class StorageUsage {
  const StorageUsage({
    required this.usedBytes,
    required this.fileCount,
    required this.noteCount,
  });

  final int usedBytes;
  final int fileCount;
  final int noteCount;
}

class Favourite {
  const Favourite({required this.itemType, required this.itemId});
  final String itemType;
  final String itemId;
}

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  const units = ['KB', 'MB', 'GB', 'TB'];
  double value = bytes / 1024;
  int unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return '${value.toStringAsFixed(value >= 10 ? 0 : 1)} ${units[unit]}';
}

class VaultTag {
  const VaultTag({
    required this.id,
    required this.collectionId,
    required this.name,
    required this.colour,
  });

  final String id;
  final String collectionId;
  final String name;
  final String colour;
}

class NoteTag {
  const NoteTag({required this.noteId, required this.tagId});
  final String noteId;
  final String tagId;
}

class BackupInfo {
  const BackupInfo({
    required this.destination,
    required this.bytes,
    required this.entryCount,
  });

  final String destination;
  final int bytes;
  final int entryCount;
}

class BackupSummary {
  const BackupSummary({
    required this.vaultId,
    required this.createdAt,
    required this.entryCount,
    required this.backupBytes,
  });

  final String vaultId;
  final int createdAt;
  final int entryCount;
  final int backupBytes;
}

class RestoreResult {
  const RestoreResult({
    required this.vaultId,
    required this.createdAt,
    required this.entryCount,
    required this.backupBytes,
    required this.safetyCopy,
  });

  final String vaultId;
  final int createdAt;
  final int entryCount;
  final int backupBytes;
  final String safetyCopy;
}

const List<String> secretKinds = [
  'password',
  'api_key',
  'access_token',
  'env_var',
  'ssh_key',
  'private_key',
  'recovery_phrase',
  'recovery_code',
  'other',
];

String secretKindLabel(String kind) {
  switch (kind) {
    case 'password':
      return 'Password';
    case 'api_key':
      return 'API key';
    case 'access_token':
      return 'Access token';
    case 'env_var':
      return 'Environment variable';
    case 'ssh_key':
      return 'SSH key';
    case 'private_key':
      return 'Private key';
    case 'recovery_phrase':
      return 'Recovery phrase';
    case 'recovery_code':
      return 'Recovery code';
    default:
      return 'Other';
  }
}

class VaultSecret {
  const VaultSecret({
    required this.id,
    required this.collectionId,
    required this.folderId,
    required this.kind,
    required this.title,
    required this.username,
    required this.url,
    required this.notes,
    required this.expiry,
    required this.deletedAt,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String collectionId;
  final String folderId;
  final String kind;
  final String title;
  final String username;
  final String url;
  final String notes;
  final int expiry;
  final int deletedAt;
  final int createdAt;
  final int updatedAt;

  bool get isDeleted => deletedAt > 0;
}

class ItemTag {
  const ItemTag({required this.itemType, required this.itemId, required this.tagId});
  final String itemType;
  final String itemId;
  final String tagId;
}

const List<String> documentCategories = [
  'passport',
  'id_card',
  'driving_licence',
  'certificate',
  'payment_card',
  'financial_document',
  'other',
];

String documentCategoryLabel(String category) {
  switch (category) {
    case 'passport':
      return 'Passport';
    case 'id_card':
      return 'ID card';
    case 'driving_licence':
      return 'Driving licence';
    case 'certificate':
      return 'Certificate';
    case 'payment_card':
      return 'Payment card';
    case 'financial_document':
      return 'Financial document';
    default:
      return 'Other';
  }
}

class DocumentField {
  const DocumentField({required this.label, required this.value});
  final String label;
  final String value;
}

class VaultDocument {
  const VaultDocument({
    required this.id,
    required this.collectionId,
    required this.folderId,
    required this.category,
    required this.title,
    required this.number,
    required this.issueDate,
    required this.expiry,
    required this.notes,
    required this.customFields,
    required this.fileIds,
    required this.attachments,
    required this.deletedAt,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String collectionId;
  final String folderId;
  final String category;
  final String title;
  final String number;
  final int issueDate;
  final int expiry;
  final String notes;
  final List<DocumentField> customFields;
  final List<String> fileIds;
  final List<VaultFile> attachments;
  final int deletedAt;
  final int createdAt;
  final int updatedAt;

  bool get isDeleted => deletedAt > 0;
}

class ExpiringItem {
  const ExpiringItem({
    required this.itemType,
    required this.itemId,
    required this.title,
    required this.expiry,
    required this.daysLeft,
  });

  final String itemType;
  final String itemId;
  final String title;
  final int expiry;
  final int daysLeft;
}

/// A personal reminder saved in the vault with an optional linked item.
class VaultReminder {
  const VaultReminder({
    required this.id,
    required this.collectionId,
    required this.title,
    required this.note,
    required this.remindAt,
    required this.itemType,
    required this.itemId,
    required this.done,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String collectionId;
  final String title;
  final String note;
  final int remindAt;
  final String itemType;
  final String itemId;
  final bool done;
  final int createdAt;
  final int updatedAt;

  DateTime get remindAtDate => DateTime.fromMillisecondsSinceEpoch(remindAt * 1000);

  bool get hasLinkedItem => itemType.isNotEmpty && itemId.isNotEmpty;
}

const List<String> linkKinds = [
  'youtube_video',
  'youtube_playlist',
  'youtube_channel',
  'web_page',
];

String linkKindLabel(String kind) {
  switch (kind) {
    case 'youtube_video':
      return 'Video';
    case 'youtube_playlist':
      return 'Playlist';
    case 'youtube_channel':
      return 'Channel';
    default:
      return 'Web page';
  }
}

String linkStatusLabel(String status) {
  switch (status) {
    case 'enriched':
      return 'Details fetched';
    case 'failed':
      return 'No details found';
    default:
      return 'Waiting for details';
  }
}

class PlaylistEntry {
  const PlaylistEntry({required this.title, required this.url});
  final String title;
  final String url;
}

class VaultLink {
  const VaultLink({
    required this.id,
    required this.collectionId,
    required this.folderId,
    required this.kind,
    required this.url,
    required this.title,
    required this.description,
    required this.site,
    required this.durationSecs,
    required this.publishedAt,
    required this.playlist,
    required this.notes,
    required this.status,
    required this.hasThumbnail,
    required this.deletedAt,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String collectionId;
  final String folderId;
  final String kind;
  final String url;
  final String title;
  final String description;
  final String site;
  final int durationSecs;
  final String publishedAt;
  final List<PlaylistEntry> playlist;
  final String notes;
  final String status;
  final bool hasThumbnail;
  final int deletedAt;
  final int createdAt;
  final int updatedAt;

  bool get isDeleted => deletedAt > 0;

  String get displayTitle => title.trim().isNotEmpty ? title : url;
}

class GlobalSearchHit {
  const GlobalSearchHit({
    required this.itemType,
    required this.itemId,
    required this.title,
    required this.collectionId,
    required this.collectionName,
    required this.createdAt,
    required this.updatedAt,
  });

  final String itemType;
  final String itemId;
  final String title;
  final String collectionId;
  final String collectionName;
  final int createdAt;
  final int updatedAt;

  String get displayTitle => title.trim().isEmpty ? '(untitled)' : title;
}

String itemTypeLabel(String type) {
  switch (type) {
    case 'note':
      return 'Note';
    case 'file':
      return 'File';
    case 'document':
      return 'Document';
    case 'secret':
      return 'Secret';
    case 'link':
      return 'Link';
    default:
      return type;
  }
}

class SmartFolder {
  const SmartFolder({
    required this.id,
    required this.collectionId,
    required this.name,
    required this.query,
    required this.types,
    required this.tagIds,
    required this.days,
    required this.favouritesOnly,
    required this.createdAt,
  });

  final String id;
  final String collectionId;
  final String name;
  final String query;
  final List<String> types;
  final List<String> tagIds;
  final int days;
  final bool favouritesOnly;
  final int createdAt;
}
