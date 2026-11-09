import 'package:flutter/services.dart';

import '../bridge/editing_state.dart';
import '../bridge/local_entry_metadata.dart';

class PlatformEntryMetadataStore implements EntryMetadataStore {
  const PlatformEntryMetadataStore(this.channel);
  final MethodChannel channel;

  Future<Object?> _invoke(String method, Map<String, Object> arguments) async {
    try {
      return await channel.invokeMethod<Object>(method, arguments);
    } on MissingPluginException {
      // TODO: Register local favorites persistence when bringing up each host.
      throw UnimplementedError('Entry metadata method $method is not registered');
    }
  }

  Map<String, Object> identity(BridgeUnlockState s) => {
    'host': s.host,
    'handle': s.handle,
    'epoch': s.epoch,
    'selection': s.selection,
  };
  @override
  Future<Object?> read(BridgeUnlockState s) =>
      _invoke('entryMetadata', identity(s));
  @override
  Future<Object?> write(BridgeUnlockState s, EntryMetadata value) =>
      _invoke('compareAndSetEntryMetadata', {
        ...identity(s),
        'version': value.version,
        'favorites': value.favorites,
      });
}
