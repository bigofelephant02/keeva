import 'package:flutter/services.dart';

import '../src/rust/api.dart' as frb;
import '../platform/contracts.dart'
    show QuickUnlockContext, ReadQuickUnlockContext;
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
    if (error == frb.BridgeQuickUnlockError.uncertain)
      return PlatformException(
        code: 'quick_unlock_unconfirmed',
        message: '无法确认快速解锁状态，请查看当前设置。',
      );
    if ({
      frb.BridgeQuickUnlockError.locked,
      frb.BridgeQuickUnlockError.invalidHandle,
      frb.BridgeQuickUnlockError.staleEpoch,
    }.contains(error))
      return PlatformException(code: 'core_4', message: '密码库已锁定或切换，请重新解锁。');
  }
  return PlatformException(
    code: 'quick_unlock',
    message: '暂时无法使用生物识别，请使用主密码解锁。',
  );
}

void _current(bool Function() current) {
  if (!current()) throw PlatformException(code: 'core_4');
}

Future<QuickVaultStatus> queryQuickUnlock({
  required ReadQuickUnlockContext readContext,
  required String selection,
  required BridgeUnlockState? session,
  required bool Function() isCurrent,
}) async {
  _current(isCurrent);
  final context = await readContext(selection);
  _current(isCurrent);
  if (context.selection != selection) throw PlatformException(code: 'core_4');
  if (session != null &&
      (session.host != context.host || session.selection != selection))
    throw PlatformException(code: 'core_4');
  try {
    final state = await frb.queryVaultQuickUnlock(
      hostHandle: BigInt.from(context.host),
      sourceHandle: BigInt.from(context.source),
      sessionHandle: session == null ? null : BigInt.from(session.handle),
      epoch: session == null ? null : BigInt.from(session.epoch),
    );
    _current(isCurrent);
    if (state.host != BigInt.from(context.host) ||
        state.source != BigInt.from(context.source))
      throw PlatformException(code: 'core_4');
    return QuickVaultStatus(state, context.available);
  } on UnimplementedError {
    rethrow;
  } catch (error) {
    throw quickUnlockError(error);
  }
}

Future<frb.BridgeQuickUnlockState> configureQuickUnlock({
  required QuickUnlockContext context,
  required BridgeUnlockState session,
  required bool enabled,
  required int operation,
  String? presentation,
  required bool Function() isCurrent,
}) async {
  _current(isCurrent);
  if (session.host != context.host || session.selection != context.selection) {
    throw PlatformException(code: 'core_4');
  }
  try {
    final state = await frb.configureVaultQuickUnlock(
      hostHandle: BigInt.from(context.host),
      sourceHandle: BigInt.from(context.source),
      sessionHandle: BigInt.from(session.handle),
      epoch: BigInt.from(session.epoch),
      operation: BigInt.from(operation),
      enabled: enabled,
      authenticatorAvailable: context.available,
      presentation: presentation,
    );
    _current(isCurrent);
    return state;
  } on UnimplementedError {
    rethrow;
  } catch (error) {
    throw quickUnlockError(error);
  }
}

Future<void> cancelQuickUnlock(
  QuickUnlockContext context,
  int operation,
) async {
  try {
    await frb.cancelVaultQuickUnlock(
      hostHandle: BigInt.from(context.host),
      sourceHandle: BigInt.from(context.source),
      operation: BigInt.from(operation),
    );
  } on UnimplementedError {
    rethrow;
  } catch (error) {
    throw quickUnlockError(error);
  }
}
