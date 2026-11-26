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
    super.host,
    super.source,
    super.selection,
    super.ticket, {
    this.existingGrantRegistration,
  });

  @override
  bool get requestEditable => existingGrantRegistration != null;
  final int? existingGrantRegistration;
}

final class RecoveryUnlockScope extends VaultUnlockScope {
  const RecoveryUnlockScope(
    super.host,
    super.source,
    super.selection,
    super.ticket,
    this.registration,
  );

  final int registration;
  @override
  bool get requestEditable => true;
}

/// Borrows and releases native file resources for a Rust unlock attempt.
abstract interface class UnlockFileAccess {
  Future<VaultUnlockScope> borrow(
    String selection,
    String attempt, {
    required bool requireWrite,
  });
  Future<bool> adoptWriter(
    BridgeEditingAuthorization receipt, {
    required OrdinaryUnlockScope scope,
  });
  Future<void> cancelPreparation({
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

class ChannelVaultUnlockAccess
    implements UnlockFileAccess, UnlockPresentationAccess {
  const ChannelVaultUnlockAccess(this.channel);

  VaultUnlockAccess get ports => (files: this, presentation: this);

  final MethodChannel channel;

  Future<bool> _acknowledge(
    String method,
    Map<String, Object?> arguments,
  ) async {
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
      throw UnimplementedError(
        'Vault unlock platform method $method is not registered',
      );
    }
  }

  @override
  Future<VaultUnlockScope> borrow(
    String selection,
    String attempt, {
    required bool requireWrite,
  }) async {
    final Object? reply;
    try {
      reply = await channel.invokeMethod<Object>('borrowUnlockFileScope', {
        'selection': selection,
        'attempt': attempt,
        'requireWrite': requireWrite,
      });
    } on MissingPluginException {
      // TODO: Register scoped unlock methods on new hosts.
      throw UnimplementedError(
        'Vault unlock scope provider is not registered for this host',
      );
    }
    if (reply is! Map) throw _invalidScope();
    final host = reply['host'], source = reply['source'];
    final ticket = reply['ticket'];
    if (!_positive(host) ||
        !_positive(source) ||
        reply['selection'] != selection ||
        ticket is! String ||
        ticket.isEmpty ||
        ticket.length > 256 ||
        ticket != attempt) {
      throw _invalidScope();
    }
    final registration = reply['registration'];
    if (reply.containsKey('unlockAttempt') ||
        (registration != null && !_positive(registration)) ||
        (requireWrite && registration == null)) {
      throw _invalidScope();
    }
    if (requireWrite) {
      return RecoveryUnlockScope(
        host as int,
        source as int,
        selection,
        attempt,
        registration as int,
      );
    }
    return OrdinaryUnlockScope(
      host as int,
      source as int,
      selection,
      attempt,
      existingGrantRegistration: registration as int?,
    );
  }

  PlatformException _invalidScope() =>
      PlatformException(code: 'invalid', message: '无法确认密码库文件，请重新打开');

  static bool _positive(Object? value) =>
      value is int && value > 0 && value <= 0x7fffffffffffffff;

  @override
  Future<bool> adoptWriter(
    BridgeEditingAuthorization receipt, {
    required OrdinaryUnlockScope scope,
  }) => _acknowledge('adoptUnlockEditing', {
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
      OrdinaryUnlockScope() =>
        writeGrant == null ? null : scope.existingGrantRegistration,
      RecoveryUnlockScope() => scope.registration,
    };
    return _acknowledge('activateUnlocked', {
      'selection': scope.selection,
      'ticket': scope.ticket,
      'host': receipt.host.toInt(),
      'source': receipt.source.toInt(),
      'handle': receipt.sessionHandle.toInt(),
      'epoch': receipt.epoch.toInt(),
      if (registration != null) 'registration': registration,
      if (writeGrant != null) 'writer': writeGrant.writer,
      if (writeGrant != null) 'authority': writeGrant.authority,
    });
  }

  @override
  Future<void> cancelPreparation({
    required String selection,
    required String ticket,
  }) => _endScope({'selection': selection, 'ticket': ticket});

  @override
  Future<void> endScope(VaultUnlockScope scope) => _endScope({
    'selection': scope.selection,
    'ticket': scope.ticket,
    'registration': switch (scope) {
      OrdinaryUnlockScope(:final existingGrantRegistration) =>
        existingGrantRegistration,
      RecoveryUnlockScope(:final registration) => registration,
    },
  });

  Future<void> _endScope(Map<String, Object?> arguments) async {
    // False means this exact attempt is already absent.
    await _acknowledge('releaseUnlockFileScope', arguments);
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
