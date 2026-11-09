import 'package:flutter/services.dart';

import 'document_files.dart';

typedef RecoveryDirectoryAccess = Future<RecoveryDirectoryLease> Function(
  String selection,
);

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
}

/// Binds document-provider directory grants to the exact Rust source.
class DocumentRecoveryDirectoryAccess {
  const DocumentRecoveryDirectoryAccess(this.access, this.host, this.source);

  final DocumentRecoveryAccess access;
  final BigInt host, source;

  Future<RecoveryDirectoryLease> borrowRead(String selection) async {
    final registration = await access.openRecoveryRead(selection, host, source);
    return RecoveryDirectoryLease(
      host: host,
      source: source,
      registration: BigInt.from(registration),
      release: () => access.closeRecoveryRead(host, registration),
    );
  }

  Future<RecoveryDirectoryLease> borrowCleanup(String selection) async {
    final registration = await access.openRestoreScope(selection, host, source);
    return RecoveryDirectoryLease(
      host: host,
      source: source,
      registration: BigInt.from(registration),
      release: () => access.closeRestoreScope(host, registration),
    );
  }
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
    final Map<String, dynamic>? scope;
    try {
      scope = await channel.invokeMapMethod<String, dynamic>(
        prepareMethod,
        {'selection': selection},
      );
    } on MissingPluginException {
      // TODO: Register recovery directory scopes when bringing up each host.
      throw UnimplementedError('Recovery directory method $prepareMethod is not registered');
    }
    if (scope == null) {
      if (forCleanup) throw _invalidScope();
      throw PlatformException(code: 'recovery_unavailable');
    }
    final registration = scope['registration'];
    final host = scope['host'], source = scope['source'];
    if (!_positive(registration)) {
      throw forCleanup
          ? _invalidScope()
          : PlatformException(code: 'recovery_unavailable');
    }
    Future<void> release() async {
      try {
        final reply = await channel.invokeMethod<Object>(closeMethod, {
          'registration': registration,
        });
        if (reply is! bool) {
          throw PlatformException(code: 'recovery_release_unconfirmed');
        }
      } on MissingPluginException {
        // TODO: Register recovery directory release on the host.
        throw UnimplementedError('Recovery directory method $closeMethod is not registered');
      }
    }

    if (!_positive(host) || !_positive(source)) {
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

  bool _positive(Object? value) =>
      value is int && value > 0 && value <= 0x7fffffffffffffff;
}

PlatformException _invalidScope() =>
    PlatformException(code: 'core_1', message: '无法确认文件授权，请重新打开密码库');

PlatformException _stale() =>
    PlatformException(code: 'core_4', message: '操作已失效，请重新打开密码库');
