import 'editing_state.dart';

class EntryMetadata {
  const EntryMetadata(this.version, this.favorites);

  final int version;
  final List<String> favorites;
}

abstract interface class EntryMetadataStore {
  Future<EntryMetadata> read(BridgeUnlockState session);
  Future<EntryMetadata> toggle(BridgeUnlockState session, String id);
}
