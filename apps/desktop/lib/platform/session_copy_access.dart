import 'package:flutter/services.dart';

import '../bridge/editing_state.dart';

/// Selects and lends the destination of a Rust-owned encrypted copy.
abstract interface class SessionCopyAccess {
  Future<Map<String, dynamic>?> choose(BridgeUnlockState session);
  Future<bool?> adopt(
    BridgeUnlockState session, {
    required String ticket,
    required int registration,
    required int request,
  });
  Future<Map<String, dynamic>?> check(String ticket, int request);
  Future<Map<String, dynamic>?> completion(String ticket, int request);
  Future<bool?> hideOriginal(String ticket, int request);
  Future<Map<String, dynamic>?> open(String ticket, int request);
  Future<void> close(String ticket);
}

class ChannelSessionCopyAccess implements SessionCopyAccess {
  const ChannelSessionCopyAccess(this.channel);

  final MethodChannel channel;

  Map<String, Object> _session(BridgeUnlockState session) => {
    'host': session.host,
    'handle': session.handle,
    'epoch': session.epoch,
  };

  Map<String, Object> _request(String ticket, int request) => {
    'ticket': ticket,
    'request': request,
  };

  @override
  Future<Map<String, dynamic>?> choose(BridgeUnlockState session) =>
      channel.invokeMapMethod<String, dynamic>('prepareSessionCopyScope', {
        ..._session(session),
        'selection': session.selection,
      });

  @override
  Future<bool?> adopt(
    BridgeUnlockState session, {
    required String ticket,
    required int registration,
    required int request,
  }) => channel.invokeMethod<bool>('adoptSessionCopyRequest', {
    ..._session(session),
    ..._request(ticket, request),
    'registration': registration,
  });

  @override
  Future<Map<String, dynamic>?> check(String ticket, int request) =>
      channel.invokeMapMethod<String, dynamic>(
        'prepareSessionCopyCheckScope',
        _request(ticket, request),
      );

  @override
  Future<Map<String, dynamic>?> completion(String ticket, int request) =>
      channel.invokeMapMethod<String, dynamic>(
        'prepareSessionCopyCompletion',
        _request(ticket, request),
      );

  @override
  Future<bool?> hideOriginal(String ticket, int request) =>
      channel.invokeMethod<bool>(
        'hideSessionCopyPresentation',
        _request(ticket, request),
      );

  @override
  Future<Map<String, dynamic>?> open(String ticket, int request) =>
      channel.invokeMapMethod<String, dynamic>(
        'openSessionCopy',
        _request(ticket, request),
      );

  @override
  Future<void> close(String ticket) async {
    await channel.invokeMethod<bool>('endSessionCopySelection', {'ticket': ticket});
  }
}
