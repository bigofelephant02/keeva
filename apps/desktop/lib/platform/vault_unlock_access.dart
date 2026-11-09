import 'package:flutter/services.dart';

import '../bridge/editing_state.dart';
import '../src/rust/api.dart'
    show BridgeEditingAuthorization, BridgeVaultUnlock;

/// Opaque Rust source and the platform lease for this unlock attempt.
sealed class VaultUnlockScope {
  const VaultUnlockScope(this.host, this.source, this.selection, this.ticket);
  final int host, source;
  final String selection, ticket;
  bool get requestEditable;
}

final class OrdinaryUnlockScope extends VaultUnlockScope {
  const OrdinaryUnlockScope(
    super.host, super.source, super.selection, super.ticket, {
    required this.requestEditable,
    required this.unlockAttempt,
    this.existingGrantRegistration,
  });

  @override
  final bool requestEditable;
  final int unlockAttempt;
  final int? existingGrantRegistration;
}

final class RecoveryUnlockScope extends VaultUnlockScope {
  const RecoveryUnlockScope(
    super.host, super.source, super.selection, super.ticket,
    this.registration,
  );

  final int registration;
  @override
  bool get requestEditable => true;
}

/// Transports the native file scope and the Rust receipts for an unlock.
abstract interface class VaultUnlockAccess {
  Future<VaultUnlockScope> prepare(String selection, String attempt, {required bool restoring});
  Future<bool> adoptWriter(
    BridgeEditingAuthorization receipt, {
    required String selection,
    required String ticket,
  });
  Future<bool> activate(
    BridgeVaultUnlock receipt, {
    required String selection,
    required String ticket,
    int? unlockAttempt,
    int? registration,
    int? writer,
    int? authority,
  });
  Future<void> endScope({
    required String selection,
    required String ticket,
    required bool restoring,
    int? registration,
    bool registrationKnown = false,
  });
  Future<void> revoke(BridgeUnlockState session);
}

class ChannelVaultUnlockAccess implements VaultUnlockAccess {
  const ChannelVaultUnlockAccess(this.channel);

  final MethodChannel channel;

  Future<bool> _acknowledge(String method, Map<String, Object?> arguments) async {
    try {
      final reply = await channel.invokeMethod<Object>(method, arguments);
      if (reply is! bool) {
        throw PlatformException(
          code: 'unlock_receipt',
          message: '无法确认解锁操作结果，请重新打开密码库',
        );
      }
      return reply;
    } on MissingPluginException {
      // TODO: Register vault unlock methods when bringing up each host.
      throw UnimplementedError('Vault unlock platform method $method is not registered');
    }
  }

  @override
  Future<VaultUnlockScope> prepare(String selection, String attempt, {required bool restoring}) async {
    final Object? reply;
    try {
      reply = await channel.invokeMethod<Object>(
        restoring ? 'prepareRestoreUnlock' : 'prepareUnlock',
        {'selection': selection, 'attempt': attempt},
      );
    } on MissingPluginException {
      // TODO: Register scoped unlock methods on new hosts.
      throw UnimplementedError('Vault unlock scope provider is not registered for this host');
    }
    final raw = reply is Map ? reply : null;
    final host = raw?['host'], source = raw?['source'];
    final ticket = raw?['ticket'], editable = raw?['requestEditable'];
    final unlockAttempt = raw?['unlockAttempt'];
    final registration = raw?['registration'];
    final existingGrant = raw?['existingGrantRegistration'];
    if (!_positive(host) ||
        !_positive(source) ||
        raw?['selection'] != selection ||
        editable is! bool ||
        ticket is! String ||
        ticket.isEmpty ||
        ticket.length > 256 ||
        ticket != attempt ||
        (restoring
            ? !_positive(registration) ||
                editable != true ||
                unlockAttempt != null ||
                existingGrant != null
            : !_positive(unlockAttempt) ||
                registration != null ||
                (existingGrant != null &&
                    (editable != true || !_positive(existingGrant))))) {
      throw PlatformException(code: 'invalid', message: '无法确认密码库文件，请重新打开');
    }
    return restoring
        ? RecoveryUnlockScope(host as int, source as int, selection, ticket, registration as int)
        : OrdinaryUnlockScope(
            host as int, source as int, selection, ticket,
            requestEditable: editable,
            unlockAttempt: unlockAttempt as int,
            existingGrantRegistration: existingGrant as int?,
          );
  }

  static bool _positive(Object? value) =>
      value is int && value > 0 && value <= 0x7fffffffffffffff;

  @override
  Future<bool> adoptWriter(
    BridgeEditingAuthorization receipt, {
    required String selection,
    required String ticket,
  }) =>
      _acknowledge('adoptUnlockEditing', {
        'selection': selection,
        'ticket': ticket,
        'host': receipt.host.toInt(),
        'source': receipt.source.toInt(),
        'registration': receipt.registration.toInt(),
        'handle': receipt.sessionHandle.toInt(),
        'epoch': receipt.epoch.toInt(),
        'writer': receipt.writer.toInt(),
        'authority': receipt.authority.toInt(),
        'reusedWriter': receipt.reusedWriter,
      });

  @override
  Future<bool> activate(
    BridgeVaultUnlock receipt, {
    required String selection,
    required String ticket,
    int? unlockAttempt,
    int? registration,
    int? writer,
    int? authority,
  }) =>
      _acknowledge('activateUnlocked', {
        'selection': selection,
        'ticket': ticket,
        'host': receipt.host.toInt(),
        'source': receipt.source.toInt(),
        'handle': receipt.sessionHandle.toInt(),
        'epoch': receipt.epoch.toInt(),
        'editable': receipt.editable,
        if (unlockAttempt != null) 'unlockAttempt': unlockAttempt,
        if (registration != null) 'registration': registration,
        if (writer != null) 'writer': writer,
        if (authority != null) 'authority': authority,
      });

  @override
  Future<void> endScope({
    required String selection,
    required String ticket,
    required bool restoring,
    int? registration,
    bool registrationKnown = false,
  }) async {
    // False means this exact attempt is already absent.
    await _acknowledge(
      restoring ? 'endRestoreUnlockScope' : 'endUnlockEditingScope',
      {'selection': selection, 'ticket': ticket, if (registrationKnown) 'registration': registration},
    );
  }

  @override
  Future<void> revoke(BridgeUnlockState session) async {
    // False leaves a later or unrelated presentation untouched.
    await _acknowledge('revokeUnlocked', {
      'selection': session.selection,
      'host': session.host,
      'handle': session.handle,
      'epoch': session.epoch,
    });
  }
}
