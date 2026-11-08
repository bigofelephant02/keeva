import 'package:flutter/services.dart';

typedef RecoveryReadAccess = Future<RecoveryReadLease?> Function(String selection);

/// The platform lends access only for the exact source being inspected.
class RecoveryReadLease {
  const RecoveryReadLease({
    required this.host,
    required this.source,
    required this.registration,
    required this.release,
  });

  final BigInt host, source, registration;
  final Future<void> Function() release;
}

class ChannelRecoveryReadAccess {
  const ChannelRecoveryReadAccess(this.channel);

  final MethodChannel channel;

  Future<RecoveryReadLease?> borrow(String selection) async {
    final scope = await channel.invokeMapMethod<String, dynamic>(
      'prepareRecoveryReadScope',
      {'selection': selection},
    );
    if (scope == null) return null;
    final registration = scope['registration'];
    final host = scope['host'], source = scope['source'];
    if (!_positive(registration)) throw PlatformException(code: 'recovery_unavailable');
    Future<void> release() async {
      try {
        await channel.invokeMethod<bool>('closeRecoveryReadScope', {
          'registration': registration,
        });
      } catch (_) {
        // The exact source may already have been retired.
      }
    }
    if (scope['selection'] != selection || !_positive(host) || !_positive(source)) {
      await release();
      throw PlatformException(code: 'core_4', message: '操作已失效，请重新打开密码库');
    }
    return RecoveryReadLease(
      host: BigInt.from(host as int),
      source: BigInt.from(source as int),
      registration: BigInt.from(registration as int),
      release: release,
    );
  }

  bool _positive(Object? value) =>
      value is int && value > 0 && value <= 0x7fffffffffffffff;
}
