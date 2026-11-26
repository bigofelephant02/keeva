import '../platform/recovery_directory_access.dart';
import '../src/rust/api.dart' as frb;
import 'scoped_recovery.dart';

Future<void> cleanupSavedRecovery({
  required String? selection,
  required RecoveryDirectoryAccess? access,
  required bool Function() isCurrent,
}) async {
  await scopedRecovery(
    frb.BridgeRecoveryDirectoryTask.cleanup,
    selection,
    access,
    isCurrent,
  );
}
