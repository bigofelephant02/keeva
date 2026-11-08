import 'package:flutter/services.dart';

/// Lends a destination to a Rust-owned create-only transaction.
abstract interface class VaultCreationAccess {
  Future<Map<String, dynamic>?> open({
    required String? selection,
    required String filename,
    int? host,
    required String attempt,
  });

  Future<Map<String, dynamic>?> renew({
    required int host,
    required int request,
    required String attempt,
  });

  Future<Map<String, dynamic>?> activate({
    required int host,
    required int request,
    required int registration,
    required String attempt,
  });

  Future<void> close(String attempt);
}

class ChannelVaultCreationAccess implements VaultCreationAccess {
  const ChannelVaultCreationAccess(this.channel);

  final MethodChannel channel;

  @override
  Future<Map<String, dynamic>?> open({
    required String? selection,
    required String filename,
    int? host,
    required String attempt,
  }) => channel.invokeMapMethod<String, dynamic>('prepareCreationScope', {
    'selection': selection,
    'filename': filename,
    if (host != null) 'host': host,
    'attempt': attempt,
  });

  @override
  Future<Map<String, dynamic>?> renew({
    required int host,
    required int request,
    required String attempt,
  }) => channel.invokeMapMethod<String, dynamic>('renewCreationScope', {
    'host': host,
    'request': request,
    'attempt': attempt,
  });

  @override
  Future<Map<String, dynamic>?> activate({
    required int host,
    required int request,
    required int registration,
    required String attempt,
  }) => channel.invokeMapMethod<String, dynamic>('activateCreatedVault', {
    'host': host,
    'request': request,
    'registration': registration,
    'attempt': attempt,
  });

  @override
  Future<void> close(String attempt) async {
    await channel.invokeMethod<bool>('endCreationScope', {'attempt': attempt});
  }
}
