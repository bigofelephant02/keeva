import 'package:flutter/services.dart';

import '../bridge/editing_state.dart';
import '../src/rust/api.dart' show BridgeEditingAuthorization;

sealed class EditingAuthorizationSelection {
  const EditingAuthorizationSelection();
}

final class EditingDirectoryGrant extends EditingAuthorizationSelection {
  const EditingDirectoryGrant();
}

final class EditingSessionScope extends EditingAuthorizationSelection {
  const EditingSessionScope({
    required this.source,
    required this.registration,
    required this.ticket,
    required this.replyHost,
    required this.replyHandle,
    required this.replyEpoch,
    this.previousWriter,
    this.previousAuthority,
  });

  final int source, registration, replyHost, replyHandle, replyEpoch;
  final String ticket;
  final int? previousWriter, previousAuthority;
}

/// Owns the system file picker and the lifetime of its borrowed write scope.
abstract interface class EditingAuthorizationAccess {
  Future<EditingAuthorizationSelection?> select(
    String selection,
    BridgeUnlockState? session,
  );
  Future<bool> adopt(
    String selection,
    String ticket,
    BridgeEditingAuthorization receipt,
  );
  Future<bool> close(int registration, {required bool complete});
}

class ChannelEditingAuthorizationAccess implements EditingAuthorizationAccess {
  const ChannelEditingAuthorizationAccess(this.channel);

  final MethodChannel channel;

  Future<T?> _invoke<T>(String method, Map<String, Object?> arguments) async {
    try {
      return await channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      // TODO: Register editing authorization methods when bringing up each host.
      throw UnimplementedError('Editing authorization platform method $method is not registered');
    }
  }

  @override
  Future<EditingAuthorizationSelection?> select(
    String selection,
    BridgeUnlockState? session,
  ) async {
    final raw = await _invoke<Object>(
      'selectVaultWriteScope',
      {
        'selection': selection,
        if (session != null) ...{
          'host': session.host,
          'handle': session.handle,
          'epoch': session.epoch,
        },
      },
    );
    if (raw == null) return null;
    if (raw is! Map) throw _invalidScope();
    if (session == null) {
      if (raw['selection'] != selection || raw['grantOnly'] != true) throw _stale();
      return const EditingDirectoryGrant();
    }
    final registration = raw['registration'];
    if (!_positive(registration)) throw _invalidScope();
    // Rust decides whether the reply names this session (reply_* below).
    final matchesSelection = raw['selection'] == selection;
    final ticket = raw['ticket'];
    final previousWriter = raw['previousWriter'];
    final previousAuthority = raw['previousAuthority'];
    // Preserve the registration so Rust can withdraw a malformed reply.
    return EditingSessionScope(
      source: matchesSelection ? _wireIdentifier(raw['source']) : 0,
      replyHost: _wireIdentifier(raw['host']),
      replyHandle: _wireIdentifier(raw['handle']),
      replyEpoch: _wireIdentifier(raw['epoch']),
      registration: registration as int,
      ticket: ticket is String ? ticket : '',
      previousWriter: previousWriter == null ? null : _wireIdentifier(previousWriter),
      previousAuthority: previousAuthority == null ? null : _wireIdentifier(previousAuthority),
    );
  }

  static int _wireIdentifier(Object? value) => _positive(value) ? value as int : 0;

  static bool _positive(Object? value) =>
      value is int && value > 0 && value <= 0x7fffffffffffffff;

  static PlatformException _invalidScope() => PlatformException(
    code: 'core_1',
    message: '无法确认文件授权，请重新打开密码库',
  );

  static PlatformException _stale() => PlatformException(
    code: 'core_4',
    message: '本次授权已失效，请重新打开密码库核对；保留的修改不会被清空',
  );

  Future<bool> _acknowledge(String method, Map<String, Object?> arguments) async {
    final reply = await _invoke<Object>(method, arguments);
    if (reply is! bool) {
      throw PlatformException(
        code: 'core_15',
        message: '无法确认本次授权结果，请重新打开密码库核对',
      );
    }
    return reply;
  }

  @override
  Future<bool> adopt(
    String selection,
    String ticket,
    BridgeEditingAuthorization receipt,
  ) =>
      _acknowledge('adoptEditingAuthorization', {
        'selection': selection,
        'ticket': ticket,
        'registration': receipt.registration.toInt(),
        'host': receipt.host.toInt(),
        'source': receipt.source.toInt(),
        'handle': receipt.sessionHandle.toInt(),
        'epoch': receipt.epoch.toInt(),
        'writer': receipt.writer.toInt(),
        'authority': receipt.authority.toInt(),
        'reusedWriter': receipt.reusedWriter,
      });

  @override
  Future<bool> close(int registration, {required bool complete}) =>
      _acknowledge('closeEditingAuthorizationScope', {
        'registration': registration,
        'complete': complete,
      });
}
