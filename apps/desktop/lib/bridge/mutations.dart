import 'package:flutter/services.dart';

import '../platform/safe_write_access.dart';
import '../src/rust/api.dart' as frb;
import 'editing_state.dart';
import 'safe_save.dart';

PlatformException _invalid() =>
    PlatformException(code: 'core_1', message: '修改参数无效，请重新打开后重试');
PlatformException _revoked() =>
    PlatformException(code: 'core_4', message: '修改操作已失效，请重新解锁密码库');
const _maximum = 0x7fffffffffffffff;

Future<frb.BridgeSaveState> mutateVaultEntries(
  BridgeUnlockState session,
  List<frb.BridgeEntryMutation> operations, {
  required SafeWriteAccess access,
  int? expectedRevision,
  required bool Function() isCurrent,
  bool Function()? isCommandCurrent,
}) => _submitMutation(
  session,
  access: access,
  expectedRevision: expectedRevision,
  isCurrent: isCurrent,
  isCommandCurrent: isCommandCurrent,
  run: (scope, revision, policy) => frb.mutateEntries(
    request: scope.request,
    expectedRevision: revision,
    operations: operations,
    policy: policy,
  ),
);

Future<frb.BridgeSaveState> mutateVaultEntryContent(
  BridgeUnlockState session,
  frb.BridgeEntryContentMutation mutation, {
  required SafeWriteAccess access,
  required int expectedRevision,
  required bool Function() isCurrent,
  bool Function()? isCommandCurrent,
}) => _submitMutation(
  session,
  access: access,
  expectedRevision: expectedRevision,
  isCurrent: isCurrent,
  isCommandCurrent: isCommandCurrent,
  run: (scope, revision, policy) => frb.mutateEntryContent(
    request: scope.request,
    expectedRevision: revision,
    mutation: mutation,
    policy: policy,
  ),
);

Future<frb.BridgeSaveState> emptyVaultRecycleBin(
  BridgeUnlockState session, {
  required SafeWriteAccess access,
  int? expectedRevision,
  required bool Function() isCurrent,
  bool Function()? isCommandCurrent,
}) => _submitMutation(
  session,
  access: access,
  expectedRevision: expectedRevision,
  isCurrent: isCurrent,
  isCommandCurrent: isCommandCurrent,
  run: (scope, revision, policy) => frb.emptyRecycleBin(
    request: scope.request,
    expectedRevision: revision,
    policy: policy,
  ),
);

Future<frb.BridgeSaveState> mutateVaultGroup(
  BridgeUnlockState session,
  frb.BridgeGroupMutation mutation, {
  required SafeWriteAccess access,
  int? expectedRevision,
  required bool Function() isCurrent,
  bool Function()? isCommandCurrent,
}) => _submitMutation(
  session,
  access: access,
  expectedRevision: expectedRevision,
  isCurrent: isCurrent,
  isCommandCurrent: isCommandCurrent,
  run: (scope, revision, policy) => frb.mutateGroup(
    request: scope.request,
    expectedRevision: revision,
    mutation: mutation,
    policy: policy,
  ),
);

Future<frb.BridgeSaveState> mutateVaultMetadata(
  BridgeUnlockState session,
  frb.BridgeVaultMetadataMutation mutation, {
  required SafeWriteAccess access,
  required int expectedRevision,
  required bool Function() isCurrent,
  bool Function()? isCommandCurrent,
}) => _submitMutation(
  session,
  access: access,
  expectedRevision: expectedRevision,
  isCurrent: isCurrent,
  isCommandCurrent: isCommandCurrent,
  run: (scope, revision, policy) => frb.mutateMetadata(
    request: scope.request,
    expectedRevision: revision,
    mutation: mutation,
    policy: policy,
  ),
);

Future<frb.BridgeSaveState> _submitMutation(
  BridgeUnlockState session, {
  required SafeWriteAccess access,
  required int? expectedRevision,
  required bool Function() isCurrent,
  required bool Function()? isCommandCurrent,
  required Future<frb.BridgeSaveState> Function(
    SafeWriteScope, BigInt, frb.BridgeSafeSavePolicy,
  ) run,
}) async {
  bool canDispatch() => isCurrent() && (isCommandCurrent?.call() ?? true);
  if (!canDispatch()) throw _revoked();
  final scope = await prepareSafeWriteScope(
    session,
    isCurrent: canDispatch,
    access: access,
  );
  BigInt revision;
  if (expectedRevision != null) {
    if (expectedRevision < 0) throw _invalid();
    revision = BigInt.from(expectedRevision);
  } else {
    try {
      final state = await frb.queryVaultSettings(
        hostHandle: BigInt.from(session.host),
        sessionHandle: BigInt.from(session.handle),
        epoch: BigInt.from(session.epoch),
      );
      if (state.epoch != BigInt.from(session.epoch) ||
          state.revision < BigInt.zero ||
          state.revision > BigInt.from(_maximum))
        throw _invalid();
      revision = state.revision;
    } on UnimplementedError {
      rethrow;
    } catch (_) {
      throw PlatformException(
        code: 'mutation_unavailable',
        message: '无法确认当前密码库状态，请重新打开后重试',
      );
    }
  }
  if (!canDispatch()) throw _revoked();
  final policy = await readSafeWritePolicy(access, canDispatch);
  if (!canDispatch()) throw _revoked();
  final frb.BridgeSaveState state;
  try {
    state = await run(scope, revision, policy);
  } on frb.BridgeSaveError catch (error) {
    final stable = saveError(error);
    throw PlatformException(
      code: stable.code,
      message: switch (error) {
        frb.BridgeSaveError.storageUnavailable => '无法保留修改，请检查空间与权限后重试',
        frb.BridgeSaveError.conflict => '密码库状态已改变，请刷新后重试；如文件在外部更改，请先处理保存冲突',
        frb.BridgeSaveError.internal => '无法完成修改，请重新打开密码库核对',
        _ => stable.message,
      },
    );
  } on UnimplementedError {
    rethrow;
  } on PlatformException {
    rethrow;
  } catch (_) {
    throw PlatformException(
      code: 'mutation_unconfirmed',
      message: '无法确认修改结果，请重新打开密码库核对',
    );
  }
  // Once Rust accepts the mutation, only retiring the session can discard
  // the receipt. A closed dialog still prevents a subsequent save.
  if (!isCurrent()) throw _revoked();
  if (state.epoch != BigInt.from(session.epoch) ||
      state.phase != frb.BridgeSavePhase.dirty ||
      state.revision != revision + BigInt.one ||
      state.revision > BigInt.from(_maximum) ||
      state.savedRevision < BigInt.zero ||
      state.savedRevision >= state.revision) {
    throw PlatformException(
      code: 'mutation_unconfirmed',
      message: '无法确认修改结果，请重新打开密码库核对',
    );
  }
  return state;
}
