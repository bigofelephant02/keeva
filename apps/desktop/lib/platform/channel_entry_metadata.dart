import 'package:flutter/services.dart';

import '../bridge/editing_state.dart';
import '../bridge/local_entry_metadata.dart';

class PlatformEntryMetadataStore implements EntryMetadataStore {
  const PlatformEntryMetadataStore(this.channel);
  final MethodChannel channel;
  Map<String, Object> identity(BridgeUnlockState s) => {
    'host': s.host,
    'handle': s.handle,
    'epoch': s.epoch,
    'selection': s.selection,
  };
  @override
  Future<Object?> read(BridgeUnlockState s) =>
      channel.invokeMethod('entryMetadata', identity(s));
  @override
  Future<Object?> write(BridgeUnlockState s, EntryMetadata value) =>
      channel.invokeMethod('compareAndSetEntryMetadata', {
        ...identity(s),
        'version': value.version,
        'favorites': value.favorites,
        'recent': value.recent,
      });
}
