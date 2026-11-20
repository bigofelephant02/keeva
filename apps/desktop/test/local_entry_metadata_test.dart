import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/entry_order.dart';
import 'package:keeplune/application/vault_workspace_access.dart';
import 'package:keeplune/bridge/editing_state.dart';
import 'package:keeplune/bridge/entry_page.dart';
import 'package:keeplune/bridge/local_entry_metadata.dart';

const session = BridgeUnlockState(
  host: 1,
  handle: 2,
  epoch: 3,
  editable: false,
  selection: 'synthetic',
);

class Store implements EntryMetadataStore {
  Store(this.change);
  final Future<EntryMetadata> Function(BridgeUnlockState, String) change;

  @override
  Future<EntryMetadata> read(BridgeUnlockState session) async =>
      const EntryMetadata(1, ['a']);

  @override
  Future<EntryMetadata> toggle(BridgeUnlockState session, String id) =>
      change(session, id);

  @override
  Future<BridgeEntryPage> favoriteEntries(
    BridgeUnlockState session,
    int offset, {
    required String query,
    required EntryOrder order,
    required bool descending,
  }) => throw UnimplementedError('This fixture only exercises metadata changes');
}

void main() {
  test('read-only sessions can update app-local favorites', () async {
    final access = RustVaultWorkspaceAccess(
      session,
      () => true,
      platformEntryMetadata: Store((received, id) async {
        expect(received, session);
        expect(id, 'b');
        return const EntryMetadata(2, ['a', 'b']);
      }),
    );

    expect(access.canManageEntryMetadata, isTrue);
    expect((await access.entryMetadata()).favorites, ['a']);
    expect((await access.entryMetadata(toggle: 'b')).favorites, ['a', 'b']);
  });

  test('retiring the session discards an in-flight favorites result', () async {
    var current = true;
    final access = RustVaultWorkspaceAccess(
      session,
      () => current,
      platformEntryMetadata: Store((_, _) async {
        current = false;
        return const EntryMetadata(2, ['a', 'b']);
      }),
    );

    await expectLater(access.entryMetadata(toggle: 'b'), throwsA(isA<PlatformException>()));
  });
}
