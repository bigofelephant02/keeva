import 'package:flutter/services.dart';

import '../src/rust/api.dart' as frb;
import 'editing_state.dart';

class QuickVaultStatus {
  const QuickVaultStatus(this.state, this.available);
  final frb.BridgeQuickUnlockState state;
  final bool available;
  int get host => state.host.toInt();
  int get source => state.source.toInt();
}

PlatformException quickUnlockError(Object error) {
  if (error is PlatformException) return error;
  if (error is frb.BridgeQuickUnlockError) {
    if (error == frb.BridgeQuickUnlockError.cancelled)
      return PlatformException(code: 'cancelled');
    if ({
      frb.BridgeQuickUnlockError.locked,
      frb.BridgeQuickUnlockError.invalidHandle,
      frb.BridgeQuickUnlockError.staleEpoch,
    }.contains(error))
      return PlatformException(code: 'core_4', message: '密码库已锁定或切换，请重新解锁。');
  }
  return PlatformException(
    code: 'quick_unlock',
    message: '暂时无法使用 Touch ID，请使用主密码解锁。',
  );
}

void _current(bool Function() current) {
  if (!current()) throw PlatformException(code: 'core_4');
}

Future<QuickVaultStatus> queryQuickUnlock({
  required MethodChannel channel,
  required String selection,
  required Map<String, dynamic>? session,
  required bool Function() isCurrent,
}) async {
  _current(isCurrent);
  final raw = await channel.invokeMapMethod<String, dynamic>(
    'quickUnlockContext',
    {'selection': selection},
  );
  _current(isCurrent);
  bool positive(Object? value) =>
      value is int && value > 0 && value <= 0x7fffffffffffffff;
  if (raw == null ||
      !positive(raw['host']) ||
      !positive(raw['source']) ||
      raw['selection'] != selection ||
      raw['available'] is! bool)
    throw PlatformException(code: 'core_4');
  final reference = BridgeUnlockState.parse(session);
  if (session != null &&
      (reference == null ||
          reference.host != raw['host'] ||
          reference.selection != selection))
    throw PlatformException(code: 'core_4');
  try {
    final state = await frb.queryVaultQuickUnlock(
      hostHandle: BigInt.from(raw['host'] as int),
      sourceHandle: BigInt.from(raw['source'] as int),
      sessionHandle: reference == null ? null : BigInt.from(reference.handle),
      epoch: reference == null ? null : BigInt.from(reference.epoch),
    );
    _current(isCurrent);
    if (state.host != BigInt.from(raw['host'] as int) ||
        state.source != BigInt.from(raw['source'] as int))
      throw PlatformException(code: 'core_4');
    return QuickVaultStatus(state, raw['available'] as bool);
  } catch (error) {
    throw quickUnlockError(error);
  }
}

Future<void> configureQuickUnlock({
  required QuickVaultStatus status,
  required BridgeUnlockState session,
  required bool enabled,
  required int operation,
  required bool Function() isCurrent,
}) async {
  _current(isCurrent);
  if (session.host != status.host) throw PlatformException(code: 'core_4');
  try {
    final state = enabled
        ? await frb.enableVaultQuickUnlock(
            hostHandle: BigInt.from(status.host),
            sourceHandle: BigInt.from(status.source),
            sessionHandle: BigInt.from(session.handle),
            epoch: BigInt.from(session.epoch),
            operation: BigInt.from(operation),
          )
        : await frb.disableVaultQuickUnlock(
            hostHandle: BigInt.from(status.host),
            sourceHandle: BigInt.from(status.source),
            sessionHandle: BigInt.from(session.handle),
            epoch: BigInt.from(session.epoch),
            operation: BigInt.from(operation),
          );
    _current(isCurrent);
    if (state.host != BigInt.from(status.host) ||
        state.source != BigInt.from(status.source) ||
        state.enabled != enabled)
      throw PlatformException(
        code: 'quick_unlock',
        message: '暂时无法确认快速解锁状态，请稍后重试。',
      );
  } catch (error) {
    throw quickUnlockError(error);
  }
}

Future<void> cancelQuickUnlock(QuickVaultStatus status, int operation) async {
  try {
    await frb.cancelVaultQuickUnlock(
      hostHandle: BigInt.from(status.host),
      sourceHandle: BigInt.from(status.source),
      operation: BigInt.from(operation),
    );
  } catch (_) {
    // Native lock/source revocation also owns cancellation of its exact work.
  }
}
