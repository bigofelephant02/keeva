import 'directory_entry_metadata.dart';
import 'secure_input_access.dart';
import 'editing_authorization_access.dart';
import 'vault_navigation_store.dart';
import '../bridge/local_entry_metadata.dart';
import 'vault_creation_access.dart';
import 'session_copy_access.dart';
import 'attachment_export_access.dart';
import 'document_publication.dart';
import 'safe_write_access.dart';
import 'preference_storage.dart';
import 'content_actions.dart';
import 'document_files.dart';
import 'vault_unlock_access.dart';
import 'recovery_directory_access.dart';
import 'recovery_discard_access.dart';
import 'recovery_copy_access.dart';

/// Platform-independent contracts. Never expose bookmarks, URIs, passwords or
/// native handles to widgets. Selection identifiers are opaque, not file paths.
enum PlatformCapability {
  coreRuntime,
  systemAppMenu,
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
    this.readOnlyNotice,
  });
  final String selection, name;
  final String? readOnlyNotice;

  static VaultLocation? parse(Object? raw) {
    if (raw is! Map) return null;
    final selection = raw['selection'];
    final name = raw['name'];
    final notice = raw['readOnlyNotice'];
    if (selection is! String || selection.isEmpty ||
        name is! String || name.isEmpty ||
        (notice != null && notice is! String)) {
      return null;
    }
    return VaultLocation(
      selection: selection,
      name: name,
      readOnlyNotice: notice as String?,
    );
  }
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


  /// Must compare the exact selection. False means it was already replaced.
  /// Release access only: never delete a vault, recovery record or key.
  Future<bool> close(String selection);
  Future<List<RecentLocation>> recent();

  /// Forget list membership only, not files or recovery metadata.
}

abstract interface class CoreRuntime {
  Future<void> initialize();
}

typedef TotpQrImages = ({
  Future<String?> Function() select,
  Future<String?> Function() paste,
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
    this.editingAuthorizationAccess,
    this.recoveryReadAccess,
    this.recoveryCleanupAccess,
    this.recoveryDiscardAccess,
    this.recoveryCopyAccess,
    this.readQuickUnlockContext,
    this.clipboard,
    this.websiteLauncher,
    this.totpQrImages,
    this.secureInput,
    this.preferences,
    this.openPreferencesWindow,
    this.documentPublication,
    this.safeWriteAccess,
    this.documentRecoverySaveAccess,
    this.documentEditingSaveAccess,
    this.attachmentExportAccess,
    this.vaultCreationAccess,
    this.sessionCopyAccess,
    this.documentEntryMetadata,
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
  final EditingAuthorizationAccess? editingAuthorizationAccess;
  final RecoveryDirectoryAccess? recoveryReadAccess;
  final RecoveryDirectoryAccess? recoveryCleanupAccess;
  final RecoveryDiscardAccess? recoveryDiscardAccess;
  final RecoveryCopyAccess? recoveryCopyAccess;
  final Future<Map<String, dynamic>?> Function(String selection)? readQuickUnlockContext;
  final SensitiveClipboard? clipboard;
  final EntryWebsiteLauncher? websiteLauncher;
  final TotpQrImages? totpQrImages;
  final SecureInputAccess? secureInput;
  final PreferenceStorage? preferences;
  final Future<void> Function()? openPreferencesWindow;
  final DocumentPublication? documentPublication;
  final SafeWriteAccess? safeWriteAccess;
  final DocumentSaveAccessFactory? documentRecoverySaveAccess;
  final DocumentSaveAccessFactory? documentEditingSaveAccess;
  final AttachmentExportAccess? attachmentExportAccess;
  final VaultCreationAccess? vaultCreationAccess;
  final SessionCopyAccess? sessionCopyAccess;
  final DocumentEntryMetadataAccess? documentEntryMetadata;
  final EntryMetadataStore? entryMetadataStore;
  final VaultNavigationStore? vaultNavigationStore;
  final Stream<Object?>? systemLockEvents;
  final WorkspaceWindow? workspaceWindow;
  final WorkspacePaneWidthStorage? paneWidthStorage;
  final bool useMetaForShortcuts;
  bool supports(PlatformCapability capability) =>
      capabilities.contains(capability);
}
