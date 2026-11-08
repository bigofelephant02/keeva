import 'package:flutter/services.dart';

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

class ChannelBackupReadAccess implements BackupReadAccess {
  const ChannelBackupReadAccess(this.channel);

  final MethodChannel channel;

  @override
  Future<BackupReadScope?> open({
    required String? selection,
    required BridgeUnlockState? session,
  }) async {
    final identity = await channel.invokeMapMethod<String, dynamic>(
      'backupReadScopeIdentity',
      {
        'selection': selection,
        'handle': session?.handle,
        'epoch': session?.epoch,
      },
    );
    return BackupReadScope.parse(identity, session);
  }

  @override
  Future<void> close(BackupReadScope scope) async {
    await channel.invokeMethod<bool>('closeBackupReadScope', {
      'registration': scope.request.registration.toInt(),
    });
  }
}
