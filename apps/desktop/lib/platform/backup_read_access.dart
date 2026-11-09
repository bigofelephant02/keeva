import '../bridge/backup_browser.dart';
import '../bridge/editing_state.dart';

/// The host lends read authority for the selected vault's backups.
/// Rust owns the listing and verification performed with that authority.
abstract interface class BackupReadAccess {
  Future<BackupReadScope?> open({
    required String? selection,
    required BridgeUnlockState? session,
  });

  Future<void> close(BackupReadScope scope);
}
