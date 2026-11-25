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

/// Borrows and releases native file resources for a Rust unlock attempt.
abstract interface class UnlockFileAccess {
  Future<OrdinaryUnlockScope> prepareOrdinary(String selection, String attempt);
  Future<RecoveryUnlockScope> prepareRecovery(String selection, String attempt);
  Future<bool> adoptWriter(
    BridgeEditingAuthorization receipt, {
    required OrdinaryUnlockScope scope,
  });
  Future<void> cancelOrdinaryPreparation({
    required String selection,
    required String ticket,
  });
  Future<void> cancelRecoveryPreparation({
    required String selection,
    required String ticket,
  });
  Future<void> endScope(VaultUnlockScope scope);
}

/// Installs or removes window resources for the exact Rust session receipt.
abstract interface class UnlockPresentationAccess {
  Future<bool> activate(
    BridgeVaultUnlock receipt, {
    required VaultUnlockScope scope,
    ({int writer, int authority})? writeGrant,
  });
  Future<void> revoke(BridgeUnlockState session);
}

typedef VaultUnlockAccess = ({
  UnlockFileAccess files,
  UnlockPresentationAccess presentation,
});

class ChannelVaultUnlockAccess implements UnlockFileAccess, UnlockPresentationAccess {
  const ChannelVaultUnlockAccess(this.channel);

  VaultUnlockAccess get ports => (files: this, presentation: this);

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
  Future<OrdinaryUnlockScope> prepareOrdinary(String selection, String attempt) async {
    final reply = await _prepare('prepareUnlock', selection, attempt);
    final unlockAttempt = reply.raw['unlockAttempt'];
    final existingGrant = reply.raw['existingGrantRegistration'];
    if (!_positive(unlockAttempt) ||
        reply.raw['registration'] != null ||
        (existingGrant != null && (!reply.editable || !_positive(existingGrant)))) {
      throw _invalidScope();
    }
    return OrdinaryUnlockScope(
      reply.host, reply.source, selection, attempt,
      requestEditable: reply.editable,
      unlockAttempt: unlockAttempt as int,
      existingGrantRegistration: existingGrant as int?,
    );
  }

  @override
  Future<RecoveryUnlockScope> prepareRecovery(String selection, String attempt) async {
    final reply = await _prepare('prepareRestoreUnlock', selection, attempt);
    final registration = reply.raw['registration'];
    if (!_positive(registration) || !reply.editable ||
        reply.raw['unlockAttempt'] != null ||
        reply.raw['existingGrantRegistration'] != null) {
      throw _invalidScope();
    }
    return RecoveryUnlockScope(reply.host, reply.source, selection, attempt, registration as int);
  }

  Future<({Map<dynamic, dynamic> raw, int host, int source, bool editable})> _prepare(
    String method,
    String selection,
    String attempt,
  ) async {
    final Object? reply;
    try {
      reply = await channel.invokeMethod<Object>(
        method,
        {'selection': selection, 'attempt': attempt},
      );
    } on MissingPluginException {
      // TODO: Register scoped unlock methods on new hosts.
      throw UnimplementedError('Vault unlock scope provider is not registered for this host');
    }
    if (reply is! Map) throw _invalidScope();
    final host = reply['host'], source = reply['source'];
    final ticket = reply['ticket'], editable = reply['requestEditable'];
    if (!_positive(host) ||
        !_positive(source) ||
        reply['selection'] != selection ||
        editable is! bool ||
        ticket is! String ||
        ticket.isEmpty ||
        ticket.length > 256 ||
        ticket != attempt) {
      throw _invalidScope();
    }
    return (raw: reply, host: host as int, source: source as int, editable: editable);
  }

  PlatformException _invalidScope() =>
      PlatformException(code: 'invalid', message: '无法确认密码库文件，请重新打开');

  static bool _positive(Object? value) =>
      value is int && value > 0 && value <= 0x7fffffffffffffff;

  @override
  Future<bool> adoptWriter(
    BridgeEditingAuthorization receipt, {
    required OrdinaryUnlockScope scope,
  }) =>
      _acknowledge('adoptUnlockEditing', {
        'selection': scope.selection,
        'ticket': scope.ticket,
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
    required VaultUnlockScope scope,
    ({int writer, int authority})? writeGrant,
  }) {
      final registration = switch (scope) {
        OrdinaryUnlockScope() => writeGrant == null ? null : scope.existingGrantRegistration,
        RecoveryUnlockScope() => scope.registration,
      };
      return _acknowledge('activateUnlocked', {
        'selection': scope.selection,
        'ticket': scope.ticket,
        'host': receipt.host.toInt(),
        'source': receipt.source.toInt(),
        'handle': receipt.sessionHandle.toInt(),
        'epoch': receipt.epoch.toInt(),
        if (scope case OrdinaryUnlockScope(:final unlockAttempt))
          'unlockAttempt': unlockAttempt,
        if (registration != null) 'registration': registration,
        if (writeGrant != null) 'writer': writeGrant.writer,
        if (writeGrant != null) 'authority': writeGrant.authority,
      });
  }

  @override
  Future<void> cancelOrdinaryPreparation({
    required String selection,
    required String ticket,
  }) => _endScope('endUnlockEditingScope', {'selection': selection, 'ticket': ticket});

  @override
  Future<void> cancelRecoveryPreparation({
    required String selection,
    required String ticket,
  }) => _endScope('endRestoreUnlockScope', {'selection': selection, 'ticket': ticket});

  @override
  Future<void> endScope(VaultUnlockScope scope) {
    final (method, registration) = switch (scope) {
      OrdinaryUnlockScope(:final existingGrantRegistration) =>
        ('endUnlockEditingScope', existingGrantRegistration),
      RecoveryUnlockScope(:final registration) => ('endRestoreUnlockScope', registration),
    };
    return _endScope(method, {
      'selection': scope.selection,
      'ticket': scope.ticket,
      'registration': registration,
    });
  }

  Future<void> _endScope(String method, Map<String, Object?> arguments) async {
    // False means this exact attempt is already absent.
    await _acknowledge(method, arguments);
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
