import 'package:flutter/services.dart';

import '../bridge/editing_state.dart';
import 'contracts.dart' show VaultLocation;

class CopyOutputScope {
  const CopyOutputScope({
    required this.host,
    required this.handle,
    required this.epoch,
    required this.registration,
    required this.selection,
    required this.ticket,
    this.source,
    this.request,
  });

  final int host, handle, epoch, registration;
  final String selection, ticket;
  final int? source, request;

  static String? readTicket(Object? value) =>
      value is String && value.isNotEmpty && value.length <= 128 ? value : null;

  static CopyOutputScope? decode(Map<String, dynamic>? raw) {
    if (raw == null) return null;
    final host = raw['host'], handle = raw['handle'], epoch = raw['epoch'];
    final registration = raw['registration'], selection = raw['selection'];
    final ticket = readTicket(raw['ticket']);
    final source = raw['source'], request = raw['request'];
    if (host is! int || handle is! int || epoch is! int ||
        registration is! int || registration <= 0 ||
        registration > 0x7fffffffffffffff || selection is! String || ticket == null) {
      throw const FormatException('Invalid copy output scope');
    }
    return CopyOutputScope(
      host: host, handle: handle, epoch: epoch, registration: registration,
      selection: selection, ticket: ticket,
      source: source is int ? source : null,
      request: request is int ? request : null,
    );
  }
}

/// Selects and lends the destination of a Rust-owned encrypted copy.
abstract interface class SessionCopyAccess {
  Future<CopyOutputScope?> choose(BridgeUnlockState session);
  Future<bool?> adopt(
    BridgeUnlockState session, {
    required String ticket,
    required int registration,
    required int request,
  });
  Future<CopyOutputScope?> check(String ticket, int request);
  Future<CopyOutputScope?> completion(String ticket, int request);
  Future<bool?> hideOriginal(String ticket, int request);
  Future<VaultLocation?> open(String ticket, int request);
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
  Future<CopyOutputScope?> choose(BridgeUnlockState session) async {
    final raw = await channel.invokeMapMethod<String, dynamic>('prepareSessionCopyScope', {
      ..._session(session),
      'selection': session.selection,
    });
    try {
      return CopyOutputScope.decode(raw);
    } on FormatException {
      final ticket = CopyOutputScope.readTicket(raw?['ticket']);
      if (ticket != null) {
        try {
          await close(ticket);
        } catch (_) {
          // The source may already have retired the destination.
        }
      }
      rethrow;
    }
  }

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
  Future<CopyOutputScope?> check(String ticket, int request) async =>
      CopyOutputScope.decode(await channel.invokeMapMethod<String, dynamic>(
        'prepareSessionCopyCheckScope',
        _request(ticket, request),
      ));

  @override
  Future<CopyOutputScope?> completion(String ticket, int request) async =>
      CopyOutputScope.decode(await channel.invokeMapMethod<String, dynamic>(
        'prepareSessionCopyCompletion',
        _request(ticket, request),
      ));

  @override
  Future<bool?> hideOriginal(String ticket, int request) =>
      channel.invokeMethod<bool>(
        'hideSessionCopyPresentation',
        _request(ticket, request),
      );

  @override
  Future<VaultLocation?> open(String ticket, int request) async =>
      VaultLocation.parse(await channel.invokeMapMethod<String, dynamic>(
        'openSessionCopy',
        _request(ticket, request),
      ));

  @override
  Future<void> close(String ticket) async {
    await channel.invokeMethod<bool>('endSessionCopySelection', {'ticket': ticket});
  }
}
