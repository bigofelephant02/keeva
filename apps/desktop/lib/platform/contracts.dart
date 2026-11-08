import 'package:flutter/widgets.dart';

import 'vault_navigation_store.dart';
import '../bridge/local_entry_metadata.dart';
import 'manual_backup_access.dart';
import 'vault_creation_access.dart';
import 'session_copy_access.dart';
import 'attachment_export_access.dart';
import 'backup_read_access.dart';
import 'document_publication.dart';
import 'safe_write_access.dart';
import 'preference_storage.dart';
import 'content_actions.dart';
import 'document_files.dart';
import 'vault_unlock_access.dart';
import 'recovery_directory_access.dart';
import 'recovery_discard_access.dart';
import 'recovery_copy_access.dart';
import 'recovery_catalog_access.dart';

/// Platform-independent contracts. Never expose bookmarks, URIs, passwords or
/// native handles to widgets. Selection identifiers are opaque, not file paths.
enum PlatformCapability {
  vaultLocations,
  recentLocations,
  coreRuntime,
  documentEntry,
  documentCreation,
  nativeWindowChrome,
}

class PlatformFailure implements Exception {
  const PlatformFailure(this.code, this.message, {this.details});
  final String code;
  final String message;
  final Object? details;

  bool get canReselect => vaultAccessCanReselect(code, details);
}

const vaultReselectionMessage = '文件访问已失效，请重新选择密码库。';

bool vaultAccessCanReselect(String code, Object? details) =>
    code == 'file_access' && details is Map && details['canReselect'] == true;

class VaultLocation {
  const VaultLocation({
    required this.selection,
    required this.name,
    required this.recovery,
    this.readOnlyNotice,
  });
  final String selection, name;
  // Compatibility projection supplied by existing Rust-backed host; not a
  // platform decision about recovery eligibility.
  final int recovery;
  final String? readOnlyNotice;
}

class RecentLocation {
  const RecentLocation({required this.id, required this.name});
  final String id, name;
}

abstract interface class VaultLocations {
  /// Null means user cancellation, never a successful empty selection.
  Future<VaultLocation?> choose({required String? currentSelection});
  Future<VaultLocation> reopen(String id, {required String? currentSelection});

  Future<VaultLocation> reload(String selection);

  Future<VaultLocation?> selectRecovery(String id, {required String? currentSelection});

  /// Must compare the exact selection. False means it was already replaced.
  /// Release access only: never delete a vault, recovery record or key.
  Future<bool> close(String selection);
  Future<List<RecentLocation>> recent();

  /// Forget list membership only, not files or recovery metadata.
  Future<void> clearRecent();
  Future<bool> forgetRecent(String id);
}

abstract interface class CoreRuntime {
  Future<void> initialize();
}

typedef TotpQrImages = ({
  Future<String?> Function() select,
  Future<String?> Function() paste,
  Widget Function(ValueChanged<int>)? dropTarget,
});

typedef WorkspacePaneWidths = ({double sidebar, double entries});

abstract interface class WorkspacePaneWidthStorage {
  Future<WorkspacePaneWidths?> readPaneWidths();
  Future<void> writePaneWidths(WorkspacePaneWidths widths);
}

/// Native window integration. The workspace owns command decisions and state.
abstract interface class WorkspaceWindow implements WorkspacePaneWidthStorage {
  Stream<Object?> get systemLockEvents;
  Future<void> revokeSession();
  Future<void> present(Map<String, Object?> state);
  void handleEvents(Future<Object?> Function(String, Object?)? handler);
}

class PlatformServices {
  PlatformServices({
    required Set<PlatformCapability> capabilities,
    required this.locations,
    required this.runtime,
    this.documentFiles,
    this.vaultUnlockAccess,
    this.recoveryReadAccess,
    this.recoveryCleanupAccess,
    this.recoveryDiscardAccess,
    this.recoveryCopyAccess,
    this.recoveryCatalogAccess,
    this.readQuickUnlockContext,
    this.clipboard,
    this.websiteLauncher,
    this.totpQrImages,
    this.preferences,
    this.openPreferencesWindow,
    this.documentPublication,
    this.safeWriteAccess,
    this.documentRecoverySaveAccess,
    this.documentEditingSaveAccess,
    this.backupReadAccess,
    this.documentBackupReadAccess,
    this.manualBackupAccess,
    this.attachmentExportAccess,
    this.vaultCreationAccess,
    this.sessionCopyAccess,
    this.entryMetadataDirectory,
    this.entryMetadataStore,
    this.vaultNavigationStore,
    this.systemLockEvents,
    this.workspaceWindow,
    this.paneWidthStorage,
    this.useMetaForShortcuts = false,
  }) : capabilities = Set.unmodifiable(capabilities);
  final Set<PlatformCapability> capabilities;
  final VaultLocations locations;
  final CoreRuntime runtime;
  final DocumentFiles? documentFiles;
  final VaultUnlockAccess? vaultUnlockAccess;
  final RecoveryDirectoryAccess? recoveryReadAccess;
  final RecoveryDirectoryAccess? recoveryCleanupAccess;
  final RecoveryDiscardAccess? recoveryDiscardAccess;
  final RecoveryCopyAccess? recoveryCopyAccess;
  final RecoveryCatalogAccess? recoveryCatalogAccess;
  final Future<Map<String, dynamic>?> Function(String selection)? readQuickUnlockContext;
  final SensitiveClipboard? clipboard;
  final EntryWebsiteLauncher? websiteLauncher;
  final TotpQrImages? totpQrImages;
  final PreferenceStorage? preferences;
  final Future<void> Function()? openPreferencesWindow;
  final DocumentPublication? documentPublication;
  final SafeWriteAccess? safeWriteAccess;
  final DocumentSaveAccessFactory? documentRecoverySaveAccess;
  final DocumentSaveAccessFactory? documentEditingSaveAccess;
  final BackupReadAccess? backupReadAccess;
  final BackupReadAccess Function(int source)? documentBackupReadAccess;
  final ManualBackupAccess? manualBackupAccess;
  final AttachmentExportAccess? attachmentExportAccess;
  final VaultCreationAccess? vaultCreationAccess;
  final SessionCopyAccess? sessionCopyAccess;
  final Future<String> Function()? entryMetadataDirectory;
  final EntryMetadataStore? entryMetadataStore;
  final ChannelVaultNavigationStore? vaultNavigationStore;
  final Stream<Object?>? systemLockEvents;
  final WorkspaceWindow? workspaceWindow;
  final WorkspacePaneWidthStorage? paneWidthStorage;
  final bool useMetaForShortcuts;
  bool supports(PlatformCapability capability) =>
      capabilities.contains(capability);
}
