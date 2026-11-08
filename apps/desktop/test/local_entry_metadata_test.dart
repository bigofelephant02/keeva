import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/bridge/local_entry_metadata.dart';
import 'package:keeplune/application/vault_workspace_access.dart';
import 'package:keeplune/bridge/editing_state.dart';

const session = BridgeUnlockState(
  host: 1,
  handle: 2,
  epoch: 3,
  editable: false,
  selection: 'synthetic',
);

class Store implements EntryMetadataStore {
  int version = 0, writes = 0;
  List<String> favorites = [], recent = [];
  bool conflict = false, uncertain = false;
  void Function()? afterRead;
  Map<String, Object> value() => {
    'version': version,
    'favorites': favorites.toList(),
    'recent': recent.toList(),
  };
  @override
  Future<Object?> read(BridgeUnlockState s) async {
    final v = value();
    afterRead?.call();
    return v;
  }

  @override
  Future<Object?> write(BridgeUnlockState s, EntryMetadata v) async {
    writes++;
    if (conflict) {
      conflict = false;
      favorites.add('other');
      version++;
      throw PlatformException(code: 'metadata_conflict');
    }
    if (v.version != version)
      throw PlatformException(code: 'metadata_conflict');
    favorites = v.favorites.toList();
    recent = v.recent.toList();
    version++;
    if (uncertain) throw PlatformException(code: 'unavailable');
    return value();
  }
}

void main() {
  test('workspace reuses the local metadata store for recent and favorites', () async {
    final store = Store();
    final access = RustVaultWorkspaceAccess(
      session,
      () => true,
      platformEntryMetadata: LocalEntryMetadataRepository(store),
    );

    expect(access.canManageEntryMetadata, isTrue);
    await access.entryMetadata(record: 'a');
    await access.entryMetadata(toggle: 'a');
    final result = await access.setFavorites(['a', 'b'], true);
    expect(result.favorites, ['a', 'b']);
    expect(result.recent, ['a']);
    expect(store.writes, 3);
  });

  test('maximum stored version remains readable', () {
    final value = EntryMetadata.parse({
      'version': 0x7fffffffffffffff,
      'favorites': ['a'],
      'recent': [],
    });
    expect(value.version, 0x7fffffffffffffff);
  });
  test(
    'legacy metadata is normalized without writing or changing order',
    () async {
      final s = Store()
        ..favorites = ['a', 'a', '', 'b']
        ..recent = ['b', 'b', 'a'];
      final v = await LocalEntryMetadataRepository(s).read(session, () => true);
      expect(v.favorites, ['a', 'b']);
      expect(v.recent, ['b', 'a']);
      expect(s.writes, 0);
    },
  );
  test('explicit CAS conflict reapplies a fixed toggle intent and preserves unrelated entries', () async {
    final s = Store()..conflict = true;
    final v = await LocalEntryMetadataRepository(s)
        .change(session, () => true, toggle: 'a');
    expect(v.favorites, ['other', 'a']);
    expect(s.writes, 2);
  });
  test('ambiguous completion is never retried or toggled back', () async {
    final s = Store()..uncertain = true;
    await expectLater(
      LocalEntryMetadataRepository(s).change(session, () => true, toggle: 'a'),
      throwsA(isA<PlatformException>()),
    );
    expect(s.writes, 1);
    expect(s.favorites, ['a']);
  });
  test('concurrent repositories preserve both favorites through CAS', () async {
    final s = Store();
    final a = LocalEntryMetadataRepository(s),
        b = LocalEntryMetadataRepository(s);
    await Future.wait([
      a.change(session, () => true, favoriteIDs: ['a'], favorited: true),
      b.change(session, () => true, favoriteIDs: ['b'], favorited: true),
    ]);
    expect(s.favorites.toSet(), {'a', 'b'});
  });
  test(
    'revocation after read rejects actual writes and subsequent requests',
    () async {
      var current = true;
      final s = Store()..afterRead = () => current = false;
      final r = LocalEntryMetadataRepository(s);
      await expectLater(
        r.change(session, () => current, toggle: 'a'),
        throwsA(isA<PlatformException>()),
      );
      await expectLater(
        r.read(session, () => current),
        throwsA(isA<PlatformException>()),
      );
      expect(s.writes, 0);
    },
  );
  test(
    'recent move-to-front is bounded and does not change favorites',
    () async {
      final s = Store()
        ..favorites = ['fav']
        ..recent = List.generate(50, (i) => 'entry-$i');
      await LocalEntryMetadataRepository(s)
          .change(session, () => true, record: 'entry-40');
      expect(s.recent.first, 'entry-40');
      expect(s.recent.length, 50);
      expect(s.recent.toSet().length, 50);
      expect(s.favorites, ['fav']);
    },
  );
  test('batch limits, malformed metadata and favorite capacity reject without writes', () async {
    final s = Store()..favorites = List.generate(4096, (i) => 'entry-$i');
    final r = LocalEntryMetadataRepository(s);
    await expectLater(
      r.change(session, () => true, toggle: 'overflow'),
      throwsA(isA<PlatformException>()),
    );
    for (final ids in [
      <String>[],
      ['duplicate', 'duplicate'],
      List.generate(101, (i) => 'a-$i'),
      ['bad\u0000id'],
    ]) {
      await expectLater(
        r.change(session, () => true, favoriteIDs: ids, favorited: true),
        throwsA(isA<PlatformException>()),
      );
    }
    expect(s.writes, 0);
    expect(
      () =>
          EntryMetadata.parse({'version': true, 'favorites': [], 'recent': []}),
      throwsA(isA<PlatformException>()),
    );
    expect(
      () => EntryMetadata.parse({
        'version': 0,
        'favorites': [1],
        'recent': [],
      }),
      throwsA(isA<PlatformException>()),
    );
  });
}
