import 'package:flutter_test/flutter_test.dart';
import 'package:jidar/collection_seeds.dart';
import 'package:jidar/fake_backend.dart';
import 'package:jidar/theme.dart';

void main() {
  group('seedPrebuiltCollections', () {
    test('seeds the ready-made set for a new empty vault in order', () async {
      final backend = FakeVaultBackend();
      await backend.createVault('vault', 'correct-secret');
      final handle = await backend.unlock('vault', 'correct-secret');

      final collections = await seedPrebuiltCollections(backend, handle);

      expect(
        collections.map((c) => c.name).toList(),
        ['Personal', 'Work', 'Finance', 'Learning', 'Development'],
      );
      expect(collections.map((c) => c.sortOrder).toList(), [0, 1, 2, 3, 4]);
      expect(
        collections.map((c) => c.icon).toList(),
        ['home', 'briefcase', 'wallet', 'book', 'code'],
      );
      expect(collections.every((c) => jidarIconNames.contains(c.icon)), isTrue);
      expect(collections.every((c) => jidarColours.contains(c.colour)), isTrue);
      expect(await backend.getSetting(handle, prebuiltCollectionsMarker, 'false'), 'true');

      // The marker makes the seed a one-time operation: renamed or deleted
      // collections are not re-created on the next unlock.
      await backend.renameCollection(handle, collections.first.id, 'Mine');
      final again = await seedPrebuiltCollections(backend, handle);
      expect(
        again.map((c) => c.name).toList(),
        ['Mine', 'Work', 'Finance', 'Learning', 'Development'],
      );
    });

    test('adds the set once to an existing vault whose only collection is empty', () async {
      final backend = FakeVaultBackend();
      await backend.createVault('vault', 'correct-secret');
      final handle = await backend.unlock('vault', 'correct-secret');
      final existing = await backend.createCollection(handle, 'Personal', 'lock', '#000000', 0);

      final seeded = await seedPrebuiltCollections(backend, handle);

      expect(
        seeded.map((c) => c.name).toList(),
        ['Personal', 'Work', 'Finance', 'Learning', 'Development'],
      );
      expect(seeded.first.id, existing.id);
      expect(seeded.first.icon, 'home');
      expect(jidarIconNames.contains(seeded.first.icon), isTrue);
      expect(jidarColours.contains(seeded.first.colour), isTrue);
      expect(await backend.getSetting(handle, prebuiltCollectionsMarker, 'false'), 'true');
      expect((await backend.listCollections(handle)).length, 5);
    });

    test('adds the set to a legacy vault that has no collections yet', () async {
      final backend = FakeVaultBackend();
      await backend.createVault('vault', 'correct-secret');
      final handle = await backend.unlock('vault', 'correct-secret');

      final seeded = await seedPrebuiltCollections(backend, handle);

      expect((await backend.listCollections(handle)).length, 5);
      expect(seeded.first.name, 'Personal');
    });

    test('reuses a single empty non-default collection as Personal', () async {
      final backend = FakeVaultBackend();
      await backend.createVault('vault', 'correct-secret');
      final handle = await backend.unlock('vault', 'correct-secret');
      final existing = await backend.createCollection(handle, 'Default', 'lock', '#111111', 7);

      final seeded = await seedPrebuiltCollections(backend, handle);

      expect(
        seeded.map((c) => c.name).toList(),
        ['Personal', 'Work', 'Finance', 'Learning', 'Development'],
      );
      expect(seeded.first.id, existing.id);
    });

    test('leaves a single collection with items untouched', () async {
      final backend = FakeVaultBackend();
      await backend.createVault('vault', 'correct-secret');
      final handle = await backend.unlock('vault', 'correct-secret');
      final existing = await backend.createCollection(handle, 'Personal', 'home', '#3F6B5C', 0);
      await backend.createNote(handle, existing.id, 'Hello', 'body');

      final result = await seedPrebuiltCollections(backend, handle);

      expect(result.map((c) => c.name).toList(), ['Personal']);
      expect(await backend.getSetting(handle, prebuiltCollectionsMarker, 'false'), 'true');
    });

    test('adds nothing when the user already has other collections', () async {
      final backend = FakeVaultBackend();
      await backend.createVault('vault', 'correct-secret');
      final handle = await backend.unlock('vault', 'correct-secret');
      await backend.createCollection(handle, 'Home', 'home', '#3F6B5C', 0);
      await backend.createCollection(handle, 'Archive', 'folder', '#5C6BC0', 1);

      final result = await seedPrebuiltCollections(backend, handle);

      expect(result.map((c) => c.name).toList(), ['Home', 'Archive']);
      expect(await backend.getSetting(handle, prebuiltCollectionsMarker, 'false'), 'true');
    });
  });
}
