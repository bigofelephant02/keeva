import 'package:flutter/services.dart';

import 'document_files.dart';

class RecoveryDirectoryAccess {
  const RecoveryDirectoryAccess.prepared(this.borrow) : refresh = null;
  const RecoveryDirectoryAccess.scoped(this.borrow, this.refresh);
  final Future<RecoveryDirectoryLease> Function(String) borrow;
  final Future<void> Function(String)? refresh;
}

bool isRecoveryScopeHandle(Object? value) => value is int && value > 0;

/// Both a released and an already retired scope confirm withdrawal.
void requireRecoveryWithdrawalReceipt(Object? reply) {
  if (reply is! bool) {
    throw PlatformException(code: 'recovery_release_unconfirmed');
  }
}

/// The platform lends directory access for one exact source.
class RecoveryDirectoryLease {
  const RecoveryDirectoryLease({
    required this.selection,
    required this.host,
    required this.source,
    required this.registration,
    required this.release,
  });

  final String? selection;
  final BigInt host, source, registration;
  final Future<void> Function() release;
}

/// Binds document-provider directory grants to the exact Rust source.
class DocumentRecoveryDirectoryAccess {
  const DocumentRecoveryDirectoryAccess(this.access, this.host, this.source);

  final DocumentRecoveryAccess access;
  final BigInt host, source;

  // The document unlock workflow has just adopted the staged snapshot.
  RecoveryDirectoryAccess get borrowRead =>
      RecoveryDirectoryAccess.prepared(_read);
  Future<RecoveryDirectoryLease> _read(String selection) async {
    final registration = await access.openRecoveryRead(selection, host, source);
    return _lease(selection, registration, access.closeRecoveryRead);
  }

  RecoveryDirectoryAccess borrowCleanup(DocumentRestoreScopeAccess cleanup) =>
      RecoveryDirectoryAccess.prepared((selection) async {
        final registration = await cleanup.openRestoreScope(
          selection,
          host,
          source,
        );
        return _lease(selection, registration, cleanup.closeRestoreScope);
      });

  RecoveryDirectoryLease _lease(
    String selection,
    int registration,
    Future<void> Function(BigInt, int) close,
  ) => RecoveryDirectoryLease(
    selection: selection,
    host: host,
    source: source,
    registration: BigInt.from(registration),
    release: () => close(host, registration),
  );
}

class ChannelRecoveryDirectoryAccess {
  const ChannelRecoveryDirectoryAccess(this.channel);

  final MethodChannel channel;

  RecoveryDirectoryAccess get borrowRead => RecoveryDirectoryAccess.scoped(
    (selection) => _borrow(
      selection,
      'prepareRecoveryReadScope',
      'closeRecoveryReadScope',
    ),
    (selection) async {
      try {
        final receipt = await channel.invokeMethod<Object>(
          'refreshRecoverySource',
          {'selection': selection},
        );
        if (receipt != true) throw PlatformException(code: 'core_4');
      } on MissingPluginException {
        throw UnimplementedError('Recovery source refresh is not registered');
      }
    },
  );

  RecoveryDirectoryAccess get borrowCleanup => RecoveryDirectoryAccess.prepared(
    (selection) => _borrow(
      selection,
      'prepareCleanupRecoveryScope',
      'closeCleanupRecoveryScope',
      forCleanup: true,
    ),
  );

  Future<RecoveryDirectoryLease> _borrow(
    String selection,
    String prepareMethod,
    String closeMethod, {
    bool forCleanup = false,
  }) async {
    final Object? scope;
    try {
      scope = await channel.invokeMethod<Object>(prepareMethod, {
        'selection': selection,
      });
    } on MissingPluginException {
      // TODO: Register recovery directory scopes when bringing up each host.
      throw UnimplementedError(
        'Recovery directory method $prepareMethod is not registered',
      );
    }
    PlatformException invalidReply() => forCleanup
        ? _invalidScope()
        : PlatformException(code: 'recovery_unavailable');

    if (scope is! Map) throw invalidReply();
    final registration = scope['registration'];
    final host = scope['host'], source = scope['source'];
    if (!isRecoveryScopeHandle(registration)) throw invalidReply();
    Future<void> release() async {
      try {
        final reply = await channel.invokeMethod<Object>(closeMethod, {
          'registration': registration,
        });
        requireRecoveryWithdrawalReceipt(reply);
      } on MissingPluginException {
        // TODO: Register recovery directory release on the host.
        throw UnimplementedError(
          'Recovery directory method $closeMethod is not registered',
        );
      }
    }

    return RecoveryDirectoryLease(
      selection: scope['selection'] is String
          ? scope['selection'] as String
          : null,
      host: BigInt.from(host is int && host > 0 ? host : 0),
      source: BigInt.from(source is int && source > 0 ? source : 0),
      registration: BigInt.from(registration as int),
      release: release,
    );
  }
}

PlatformException _invalidScope() =>
    PlatformException(code: 'core_1', message: '无法确认文件授权，请重新打开密码库');
