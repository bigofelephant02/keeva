import '../application/entry_order.dart';
import 'editing_state.dart';
import 'entry_page.dart';

class EntryMetadata {
  const EntryMetadata(this.version, this.favorites);

  final int version;
  final List<String> favorites;
}

abstract interface class EntryMetadataStore {
  Future<EntryMetadata> read(BridgeUnlockState session);
  Future<EntryMetadata> toggle(BridgeUnlockState session, String id);
  Future<BridgeEntryPage> favoriteEntries(
    BridgeUnlockState session,
    int offset, {
    required String query,
    required EntryOrder order,
    required bool descending,
  });
}
