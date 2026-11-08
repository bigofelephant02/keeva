import 'package:flutter/services.dart';

import '../src/rust/api.dart' as frb;

const _platform = MethodChannel('dev.keeplune/core');
const _maxInteger = 0x7fffffffffffffff;
bool _identity(Object? value) =>
    value is int && value > 0 && value <= _maxInteger;

PlatformException _stale() =>
    PlatformException(code: 'core_4', message: '操作已失效，请重新打开密码库');
PlatformException _unavailable() => PlatformException(
  code: 'recovery_unavailable',
  message: '暂时无法检查此前保留的修改，请重新打开密码库后重试',
);

/// Native supplies only a refreshed source and private-directory capability.
/// A failed inspection must never be interpreted as "no recovery record".
Future<int> readRecoveryState({
  required String? selection,
  required bool Function() isCurrent,
}) async {
  if (selection == null || !isCurrent()) throw _stale();
  Map<String, dynamic>? scope;
  try {
    scope = await _platform.invokeMapMethod<String, dynamic>(
      'prepareRecoveryReadScope',
      {'selection': selection},
    );
  } catch (_) {
    throw _unavailable();
  }
  if (!isCurrent()) {
    if (_identity(scope?['registration'])) {
      await _close(scope!['registration'] as int);
    }
    throw _stale();
  }
  // No app-private location: the existing platform open result explicitly
  // explains read-only access. This is not a failed Rust record inspection.
  if (scope == null) return 0;
  if (!_identity(scope['registration'])) throw _unavailable();
  final registration = scope['registration'] as int;
  try {
    if (scope['selection'] != selection ||
        !_identity(scope['host']) ||
        !_identity(scope['source'])) {
      throw _stale();
    }
    final host = scope['host'] as int, source = scope['source'] as int;
    return await queryRecoveryDisposition(
      host: BigInt.from(host),
      source: BigInt.from(source),
      registration: BigInt.from(registration),
      isCurrent: isCurrent,
    );
  } finally {
    await _close(registration);
  }
}

Future<int> queryRecoveryDisposition({
  required BigInt host,
  required BigInt source,
  required BigInt registration,
  required bool Function() isCurrent,
}) async {
  if (!isCurrent()) throw _stale();
  frb.BridgeRecoveryState result;
  try {
    result = await frb.queryRecoveryState(
      hostHandle: host,
      sourceHandle: source,
      registration: registration,
    );
  } on frb.BridgeRecoveryStateError catch (error) {
    throw switch (error) {
      frb.BridgeRecoveryStateError.invalidHandle ||
      frb.BridgeRecoveryStateError.locked ||
      frb.BridgeRecoveryStateError.staleEpoch => _stale(),
      _ => _unavailable(),
    };
  } catch (_) {
    throw _unavailable();
  }
  if (!isCurrent()) throw _stale();
  if (result.host != host ||
      result.source != source ||
      result.registration != registration ||
      result.sourceEpoch <= BigInt.zero ||
      result.sourceEpoch > BigInt.from(_maxInteger)) {
    throw _unavailable();
  }
  return switch (result.disposition) {
    frb.BridgeRecoveryDisposition.none => 0,
    frb.BridgeRecoveryDisposition.unsaved => 1,
    frb.BridgeRecoveryDisposition.alreadySaved => 2,
    frb.BridgeRecoveryDisposition.conflict => 3,
  };
}

Future<void> _close(int registration) async {
  try {
    await _platform.invokeMethod<bool>('closeRecoveryReadScope', {
      'registration': registration,
    });
  } catch (_) {
    // A source reset may already have closed this exact registration.
  }
}
