import 'package:flutter/services.dart';

import '../bridge/editing_state.dart';
import '../bridge/session_write_state.dart';
import '../src/rust/api.dart' show BridgeSessionWriteState;

/// Bind backup operations to one clean Rust revision. A host that can publish
/// pending changes supplies its existing authorization and save operations.
Future<BigInt?> prepareBackupSession({
  required BridgeUnlockState session,
  required bool Function() isCurrent,
  Future<bool> Function()? authorize,
  Future<void> Function(BigInt revision)? save,
}) async {
  if (!isCurrent()) return null;
  Future<BridgeSessionWriteState> read() =>
      readSessionWriteState(session, isCurrent: isCurrent);
  final state = await read();
  if (!isCurrent()) return null;
  if (state.needsRecovery) {
    throw PlatformException(
      code: 'core_14',
      message: '请重新打开密码库以完成上次保存，再使用备份。',
    );
  }
  final revision = state.revision;
  if (!state.dirty) return revision;
  if (save == null) {
    throw PlatformException(code: 'backup', message: '请先保存当前密码库，再使用备份。');
  }
  final changed = PlatformException(
    code: 'core_10',
    message: '密码库状态已改变，请重新确认备份操作。',
  );
  if (!state.canSave) {
    if (authorize == null || !await authorize() || !isCurrent()) return null;
    final authorized = await read();
    if (!isCurrent()) return null;
    if (authorized.needsRecovery || authorized.revision != revision ||
        !authorized.canSave) throw changed;
  }
  await save(revision);
  if (!isCurrent()) return null;
  final saved = await read();
  if (!isCurrent()) return null;
  if (saved.dirty || saved.needsRecovery || saved.revision != revision) throw changed;
  return revision;
}
