import 'package:flutter/services.dart';

typedef RecoveryDirectoryAccess = Future<RecoveryDirectoryLease?> Function(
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

class ChannelRecoveryDirectoryAccess {
  const ChannelRecoveryDirectoryAccess(this.channel);

  final MethodChannel channel;

  Future<RecoveryDirectoryLease?> borrowRead(String selection) =>
      _borrow(selection, 'prepareRecoveryReadScope', 'closeRecoveryReadScope');

  Future<RecoveryDirectoryLease?> borrowCleanup(String selection) => _borrow(
    selection,
    'prepareCleanupRecoveryScope',
    'closeCleanupRecoveryScope',
    forCleanup: true,
  );

  Future<RecoveryDirectoryLease?> _borrow(
    String selection,
    String prepareMethod,
    String closeMethod, {
    bool forCleanup = false,
  }) async {
    final scope = await channel.invokeMapMethod<String, dynamic>(
      prepareMethod,
      {'selection': selection},
    );
    if (scope == null) {
      if (forCleanup) throw _invalidScope();
      return null;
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
        await channel.invokeMethod<bool>(closeMethod, {
          'registration': registration,
        });
      } catch (_) {
        // The exact source may already have been retired.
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
