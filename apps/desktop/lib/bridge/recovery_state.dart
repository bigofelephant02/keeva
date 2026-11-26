import '../src/rust/api.dart' as frb;
import '../platform/recovery_directory_access.dart';
import 'scoped_recovery.dart';

typedef VaultRecoveryStatus = frb.BridgeRecoveryDisposition;

enum VaultUnlockRoute { ordinary, resumeSubmittedSave }

Future<void> retireSavedRecoveryForUnlock({
  required String selection,
  required RecoveryDirectoryAccess? access,
  required bool Function() isCurrent,
}) async {
  await scopedRecovery(
    frb.BridgeRecoveryDirectoryTask.retireForUnlock,
    selection,
    access,
    isCurrent,
  );
}

Future<VaultRecoveryStatus> readRecoveryState({
  required String? selection,
  required RecoveryDirectoryAccess? access,
  required bool Function() isCurrent,
}) async => (await scopedRecovery(
  frb.BridgeRecoveryDirectoryTask.inspect,
  selection,
  access,
  isCurrent,
))!;
