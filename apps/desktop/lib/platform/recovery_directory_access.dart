import 'package:flutter/services.dart';

import 'document_files.dart';

typedef RecoveryDirectoryAccess = Future<RecoveryDirectoryLease> Function(
  String selection,
);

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
    required this.host,
    required this.source,
    required this.registration,
    required this.release,
  });

  final BigInt host, source, registration;
  final Future<void> Function() release;

  Future<T> use<T>(
    Future<T> Function() operation, {
    required bool Function() isCurrent,
    required Exception Function() stale,
    required Exception Function() invalidIdentity,
    required Exception Function() withdrawalFailure,
  }) async {
    var missingOperation = false;
    try {
      if (!isCurrent()) throw stale();
      if (!_hasValidIdentity) throw invalidIdentity();
      return await operation();
    } on UnimplementedError {
      missingOperation = true;
      rethrow;
    } finally {
      try {
        await release();
      } on Exception {
        if (!missingOperation) throw withdrawalFailure();
      }
    }
  }

  static final _maximum = BigInt.from(0x7fffffffffffffff);
  static bool _validIdentity(BigInt value) =>
      value > BigInt.zero && value <= _maximum;

  bool get _hasValidIdentity =>
      _validIdentity(host) && _validIdentity(source) && _validIdentity(registration);

  bool matchesReceipt({
    required BigInt host,
    required BigInt source,
    required BigInt registration,
    required BigInt sourceEpoch,
  }) =>
      host == this.host &&
      source == this.source &&
      registration == this.registration &&
      _validIdentity(sourceEpoch);
}

/// Binds document-provider directory grants to the exact Rust source.
class DocumentRecoveryDirectoryAccess {
  const DocumentRecoveryDirectoryAccess(this.access, this.host, this.source);

  final DocumentRecoveryAccess access;
  final BigInt host, source;

  Future<RecoveryDirectoryLease> borrowRead(String selection) async {
    final registration = await access.openRecoveryRead(selection, host, source);
    return _lease(registration, access.closeRecoveryRead);
  }

  Future<RecoveryDirectoryLease> borrowCleanup(
    DocumentRestoreScopeAccess cleanup,
    String selection,
  ) async {
    final registration = await cleanup.openRestoreScope(selection, host, source);
    return _lease(registration, cleanup.closeRestoreScope);
  }

  RecoveryDirectoryLease _lease(
    int registration,
    Future<void> Function(BigInt, int) close,
  ) => RecoveryDirectoryLease(
    host: host,
    source: source,
    registration: BigInt.from(registration),
    release: () => close(host, registration),
  );
}

class ChannelRecoveryDirectoryAccess {
  const ChannelRecoveryDirectoryAccess(this.channel);

  final MethodChannel channel;

  Future<RecoveryDirectoryLease> borrowRead(String selection) =>
      _borrow(selection, 'prepareRecoveryReadScope', 'closeRecoveryReadScope');

  Future<RecoveryDirectoryLease> borrowCleanup(String selection) => _borrow(
    selection,
    'prepareCleanupRecoveryScope',
    'closeCleanupRecoveryScope',
    forCleanup: true,
  );

  Future<RecoveryDirectoryLease> _borrow(
    String selection,
    String prepareMethod,
    String closeMethod, {
    bool forCleanup = false,
  }) async {
    final Object? scope;
    try {
      scope = await channel.invokeMethod<Object>(
        prepareMethod,
        {'selection': selection},
      );
    } on MissingPluginException {
      // TODO: Register recovery directory scopes when bringing up each host.
      throw UnimplementedError('Recovery directory method $prepareMethod is not registered');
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
        throw UnimplementedError('Recovery directory method $closeMethod is not registered');
      }
    }

    if (!isRecoveryScopeHandle(host) || !isRecoveryScopeHandle(source)) {
      await release();
      if (forCleanup) throw _invalidScope();
      throw _stale();
    }
    if (scope['selection'] != selection) {
      await release();
      throw _stale();
    }
    return RecoveryDirectoryLease(
      host: BigInt.from(host as int),
      source: BigInt.from(source as int),
      registration: BigInt.from(registration as int),
      release: release,
    );
  }

}

PlatformException _invalidScope() =>
    PlatformException(code: 'core_1', message: '无法确认文件授权，请重新打开密码库');

PlatformException _stale() =>
    PlatformException(code: 'core_4', message: '操作已失效，请重新打开密码库');
