import 'package:flutter/services.dart';

import 'contracts.dart' show VaultLocation;
import 'session_copy_access.dart' show CopyOutputScope;

/// Borrows system file grants and observes opaque Rust recovery-copy receipts.
abstract interface class RecoveryCopyAccess {
  Future<Map<String, dynamic>?> authenticate(Map<String, Object> arguments);
  Future<bool?> adopt(Map<String, Object> receipt);
  Future<void> endAuthentication(String ticket, int? abandonedRequest);
  Future<CopyOutputScope?> choose(Map<String, Object> arguments);
  Future<CopyOutputScope?> check(String ticket, int request);
  Future<CopyOutputScope?> completion(String ticket, int request);
  Future<bool?> hideOriginal(String ticket, int request);
  Future<VaultLocation?> open(String ticket, int request);
  Future<void> close(int request, String? ticket);
}

class ChannelRecoveryCopyAccess implements RecoveryCopyAccess {
  const ChannelRecoveryCopyAccess(this.channel);

  final MethodChannel channel;

  Map<String, Object> _request(String ticket, int request) => {
    'ticket': ticket,
    'request': request,
  };

  @override
  Future<Map<String, dynamic>?> authenticate(Map<String, Object> arguments) =>
      channel.invokeMapMethod<String, dynamic>(
        'prepareRecoveryCopyScope',
        arguments,
      );

  @override
  Future<bool?> adopt(Map<String, Object> receipt) =>
      channel.invokeMethod<bool>('adoptRecoveryCopyRequest', receipt);

  @override
  Future<void> endAuthentication(String ticket, int? abandonedRequest) async {
    await channel.invokeMethod<bool>('endRecoveryCopyAuthentication', {
      'ticket': ticket,
      if (abandonedRequest != null) 'abandonRequest': abandonedRequest,
    });
  }

  @override
  Future<CopyOutputScope?> choose(Map<String, Object> arguments) async =>
      CopyOutputScope.decode(await channel.invokeMapMethod<String, dynamic>(
        'prepareRecoveryCopyOutputScope',
        arguments,
      ));

  @override
  Future<CopyOutputScope?> check(String ticket, int request) async =>
      CopyOutputScope.decode(await channel.invokeMapMethod<String, dynamic>(
        'prepareRecoveryCopyCheckScope',
        _request(ticket, request),
      ));

  @override
  Future<CopyOutputScope?> completion(String ticket, int request) async =>
      CopyOutputScope.decode(await channel.invokeMapMethod<String, dynamic>(
        'prepareRecoveryCopyCompletion',
        _request(ticket, request),
      ));

  @override
  Future<bool?> hideOriginal(String ticket, int request) =>
      channel.invokeMethod<bool>(
        'hideRecoveryCopyPresentation',
        _request(ticket, request),
      );

  @override
  Future<VaultLocation?> open(String ticket, int request) async =>
      VaultLocation.parse(await channel.invokeMapMethod<String, dynamic>(
        'openRecoveryCopy',
        _request(ticket, request),
      ));

  @override
  Future<void> close(int request, String? ticket) async {
    await channel.invokeMethod<bool>('endRecoveryCopySelection', {
      'request': request,
      if (ticket != null) 'ticket': ticket,
    });
  }
}
