import 'backend.dart';
import 'models.dart';

/// A ready-made collection created with a new vault.
class SeedCollection {
  const SeedCollection(this.name, this.icon, this.colour);

  final String name;
  final String icon;
  final String colour;
}

/// Order matters: Personal is first and becomes the default collection.
const List<SeedCollection> prebuiltCollections = [
  SeedCollection('Personal', 'home', '#3F6B5C'),
  SeedCollection('Work', 'briefcase', '#5C6BC0'),
  SeedCollection('Finance', 'wallet', '#B07D3C'),
  SeedCollection('Learning', 'book', '#8E5AA8'),
  SeedCollection('Development', 'code', '#3C8FA8'),
];

/// Vault setting recording that the pre-built collections have been seeded.
const String prebuiltCollectionsMarker = 'prebuilt_collections_seeded';

/// Vault setting recording which collection is the built-in Default Storage.
const String defaultCollectionSetting = 'default_collection_id';

/// Picks the built-in Default Storage collection: the saved choice, else the
/// seeded "Personal" collection, else the first collection for earlier vaults.
VaultCollection? pickDefaultCollection(List<VaultCollection> collections, String savedId) {
  if (savedId.isNotEmpty) {
    for (final collection in collections) {
      if (collection.id == savedId) return collection;
    }
  }
  for (final collection in collections) {
    if (collection.name.trim().toLowerCase() == 'personal') return collection;
  }
  return collections.isEmpty ? null : collections.first;
}

/// Resolves and remembers the Default Storage collection for an existing or
/// newly seeded vault without moving or duplicating any items.
Future<VaultCollection?> resolveDefaultCollection(
  VaultBackend backend,
  int handle,
  List<VaultCollection> collections,
) async {
  final savedId = await backend.getSetting(handle, defaultCollectionSetting, '');
  final chosen = pickDefaultCollection(collections, savedId) ??
      await backend.createCollection(
        handle,
        prebuiltCollections.first.name,
        prebuiltCollections.first.icon,
        prebuiltCollections.first.colour,
        0,
      );
  if (chosen.id != savedId) {
    await backend.setSetting(handle, defaultCollectionSetting, chosen.id);
  }
  return chosen;
}

/// Seeds the ready-made collections for a new vault, or runs the one-time
/// migration for an existing vault whose only collection is the empty default.
///
/// A vault that already has more than one collection, or a single collection
/// holding items, is left untouched. The marker in vault settings keeps the
/// seed to a single run so renamed, recoloured or deleted collections stay as
/// the user left them.
Future<List<VaultCollection>> seedPrebuiltCollections(
  VaultBackend backend,
  int handle,
) async {
  if (await backend.getSetting(handle, prebuiltCollectionsMarker, 'false') == 'true') {
    return backend.listCollections(handle);
  }

  final existing = await backend.listCollections(handle);
  if (existing.isEmpty) {
    for (var i = 0; i < prebuiltCollections.length; i++) {
      final seed = prebuiltCollections[i];
      await backend.createCollection(handle, seed.name, seed.icon, seed.colour, i);
    }
  } else if (existing.length == 1 &&
      await _collectionIsEmpty(backend, handle, existing.single.id)) {
    final only = existing.single;
    final match = prebuiltCollections
        .indexWhere((seed) => seed.name.toLowerCase() == only.name.trim().toLowerCase());
    // The single empty collection is the auto-created default. Reuse it for
    // the matching seed (or as Personal when it predates the named defaults)
    // so the vault ends up with exactly one copy of each ready-made collection.
    final reuseIndex = match < 0 ? 0 : match;
    for (var i = 0; i < prebuiltCollections.length; i++) {
      final seed = prebuiltCollections[i];
      if (i == reuseIndex) {
        await backend.updateCollection(handle, only.id, seed.name, seed.icon, seed.colour, i);
      } else {
        await backend.createCollection(handle, seed.name, seed.icon, seed.colour, i);
      }
    }
  }

  await backend.setSetting(handle, prebuiltCollectionsMarker, 'true');
  return backend.listCollections(handle);
}

Future<bool> _collectionIsEmpty(VaultBackend backend, int handle, String collectionId) async {
  if ((await backend.listFiles(handle, collectionId, includeDeleted: true)).isNotEmpty) return false;
  if ((await backend.listNotes(handle, collectionId, includeDeleted: true)).isNotEmpty) return false;
  if ((await backend.listSecrets(handle, collectionId, includeDeleted: true)).isNotEmpty) return false;
  if ((await backend.listDocuments(handle, collectionId, includeDeleted: true)).isNotEmpty) return false;
  if ((await backend.listLinks(handle, collectionId, includeDeleted: true)).isNotEmpty) return false;
  if ((await backend.listFolders(handle, collectionId)).isNotEmpty) return false;
  if ((await backend.listTags(handle, collectionId)).isNotEmpty) return false;
  if ((await backend.listFavourites(handle, collectionId)).isNotEmpty) return false;
  if ((await backend.listSmartFolders(handle, collectionId)).isNotEmpty) return false;
  if ((await backend.listReminders(handle, collectionId)).isNotEmpty) return false;
  return true;
}
