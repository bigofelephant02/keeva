import 'package:flutter/services.dart';

/// Lends the bounded locator directory for a Rust recovery catalog read.
abstract interface class RecoveryCatalogAccess {
  Future<Map<String, dynamic>?> open(
    String? selection,
    int offset,
    String attempt,
  );
  Future<bool> close(String attempt);
}

class ChannelRecoveryCatalogAccess implements RecoveryCatalogAccess {
  const ChannelRecoveryCatalogAccess(this.channel);

  final MethodChannel channel;

  @override
  Future<Map<String, dynamic>?> open(
    String? selection,
    int offset,
    String attempt,
  ) => channel.invokeMapMethod<String, dynamic>('prepareRecoveryCatalogScope', {
    'selection': selection,
    'offset': offset,
    'attempt': attempt,
  });

  @override
  Future<bool> close(String attempt) async =>
      await channel.invokeMethod<bool>('endRecoveryCatalogScope', {
        'attempt': attempt,
      }) ==
      true;
}
