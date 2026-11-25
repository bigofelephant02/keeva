import 'package:flutter/widgets.dart' show Widget, ValueChanged;

import '../application/action_registry.dart' show AppCommand;
import 'secure_input_access.dart';
import 'editing_authorization_access.dart';
import 'vault_navigation_store.dart';
import '../bridge/local_entry_metadata.dart';
import '../src/rust/api.dart' show BridgeRecentSource, BridgeWindowLockEvent;
import 'vault_creation_access.dart';
import 'attachment_export_access.dart';
import 'safe_write_access.dart';
import 'preference_storage.dart';
import 'backup_location_access.dart';
import 'content_actions.dart';
import 'quick_unlock_presentation.dart';
import 'vault_unlock_access.dart';
import 'recovery_directory_access.dart';

export 'content_actions.dart' show TotpQrImages;

/// UI integration for the host drag surface.
typedef TotpQrDropTarget = Widget Function(
  ValueChanged<Future<String?> Function()> onImage,
);

/// Platform-independent contracts. Never expose bookmarks, URIs, passwords or
/// native handles to widgets. Selection identifiers are opaque, not file paths.
class PlatformFailure implements Exception {
  const PlatformFailure(this.code, this.message, {this.details});
  const PlatformFailure.reselectVault([String message = vaultReselectionMessage])
    : this('file_access', message, details: const {'canReselect': true});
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
  });
  final String selection, name;

  static VaultLocation? parse(Object? raw) {
    if (raw is! Map) return null;
    final selection = raw['selection'];
    final name = raw['name'];
    if (selection is! String || selection.isEmpty ||
        name is! String || name.isEmpty) {
      return null;
    }
    return VaultLocation(
      selection: selection,
      name: name,
    );
  }
}

/// A file grant that must be committed before the window can use it.
abstract class PreparedVaultLocation extends VaultLocation {
  const PreparedVaultLocation({required super.selection, required super.name});

  Future<void> adopt();
}

/// True confirms release. False confirms the exact selection is already absent.
/// A failed or unconfirmed platform cleanup must surface as a channel error.
void confirmSelectionRelease(Object? reply) {
  if (reply is! bool) {
    throw const PlatformFailure('invalid', '无法确认文件授权是否已释放');
  }
}

abstract interface class VaultSelectionAccess<T extends VaultLocation> {
  /// Null means user cancellation.
  Future<T?> choose({String? currentSelection});
  Future<T> reopen(String id, {String? currentSelection});

  /// Release access to the exact selection without deleting user files.
  /// An already retired selection is treated as released.
  /// A cleanup failure is reported as an exception.
  Future<void> release(String selection);
}

typedef RecentVaultLocation = ({
  String? format,
  String id,
  String filename,
  String? title,
  String? directory,
  bool current,
  bool readOnly,
});

typedef VaultFileReference = ({
  String? title,
  String? format,
  String reference,
  String filename,
  String? directory,
  bool readOnly,
});

/// Opaque access reference for an already accepted file. The host may retain a
/// system grant here. List membership and ordering belong to the shared store.
abstract interface class VaultFileReferenceAccess {
  Future<VaultFileReference> retainFileReference(String selection, {String? expectedReference});
  Future<List<VaultFileReference>> legacyFileReferences();
}

abstract interface class VaultRecentHistory {
  Future<List<VaultFileReference>> read();
  Future<void> remove(String reference);
  Future<VaultFileReference> remember(VaultLocation selection, {String? format, BridgeRecentSource? source});
}

VaultFileReference decodeVaultFileReference(Object? raw) {
  if (raw case {
    'reference': final String reference,
    'filename': final String filename,
  } when reference.isNotEmpty && filename.isNotEmpty) {
    final map = raw as Map;
    final directory = map['directory'];
    if (directory != null && directory is! String) {
      throw const PlatformFailure('invalid', '无法读取密码库文件位置。');
    }
    return (
      reference: reference,
      filename: filename,
      directory: directory as String?,
      readOnly: map['readOnly'] == true,
      title: null,
      format: null,
    );
  }
  throw const PlatformFailure('invalid', '无法读取密码库文件位置。');
}

List<VaultFileReference> decodeLegacyVaultReferences(Object? raw) {
  if (raw is! List) {
    throw const PlatformFailure('invalid', '无法读取以前打开的密码库。');
  }
  return raw.map(decodeVaultFileReference).toList(growable: false);
}

abstract interface class CoreRuntime {
  Future<void> initialize();
}

typedef QuickUnlockContext = ({int host, int source, String selection, bool available});
typedef ReadQuickUnlockContext = Future<QuickUnlockContext> Function(String selection);

typedef WorkspacePaneWidths = ({double sidebar, double entries});

abstract interface class WorkspacePaneWidthStorage {
  Future<WorkspacePaneWidths?> readPaneWidths();
  Future<void> writePaneWidths(WorkspacePaneWidths widths);
}

typedef WindowPreferenceSave = ({
  Map<String, dynamic> preferences,
  String presentation,
  String operation,
});

typedef WindowActivity = ({String selection, int handle, int epoch});

enum WindowTextAction { copy, cut, selectAll }

typedef WindowCommandContext = ({
  String? selection,
  int? handle,
  int? epoch,
  int? entryActionStamp,
});

typedef WorkspaceWindowPresentation = ({
  String? selection,
  ({int handle, int epoch})? session,
  bool blocked,
  bool documentEdited,
  String? vaultName,
  Set<AppCommand> commandAvailability,
  QuickUnlockPresentation quickUnlock,
  int entryActionStamp,
  String undoTitle,
  String redoTitle,
});

/// Native window integration. The workspace owns command decisions and state.
abstract interface class WorkspaceWindow {
  Stream<WindowActivity> get inputActivity;
  Future<void> present(WorkspaceWindowPresentation state);
  Future<bool> retireSourceForClose();
  /// The returned callback detaches only this registration.
  void Function() handleEvents({
    void Function(WindowTextAction action, String clipboardContext)? onTextAction,
    void Function()? onClipboardContextChanged,
    Future<void> Function(AppCommand, WindowCommandContext?)? onCommand,
    void Function(String selection, bool preserveTransfer)? onSourceInvalidated,
    Future<bool> Function(bool conflictExit, WindowCommandContext context)? onCloseRequested,
  });
}

abstract interface class SettingsWindowRequests {
  void Function() handleRequests({
    required Future<Map<String, dynamic>> Function(WindowPreferenceSave) savePreferences,
    required bool Function(bool enabled, String presentation) changeQuickUnlock,
    required void Function() refreshQuickUnlock,
  });
}

class SettingsPresentation {
  const SettingsPresentation.inline() : openWindow = null;
  const SettingsPresentation.window(Future<void> Function() open)
    : openWindow = open;

  final Future<void> Function()? openWindow;
}

class PlatformServices {
  PlatformServices({
    this.hasSystemAppMenu = false,
    this.vaultFiles,
    this.runtime,
    this.recentHistory,
    this.vaultUnlockAccess,
    this.editingAuthorizationAccess,
    this.recoveryReadAccess,
    this.recoveryCleanupAccess,
    this.readQuickUnlockContext,
    this.clipboard,
    this.websiteLauncher,
    this.totpQrImages,
    this.totpQrDropTarget,
    this.secureInput,
    this.preferences,
    this.backupLocationAccess,
    this.settingsWindowRequests,
    this.settingsPresentation = const SettingsPresentation.inline(),
    this.safeWriteAccess,
    this.documentRecoverySaveAccess,
    this.documentEditingSaveAccess,
    this.attachmentExportAccess,
    this.vaultCreationAccess,
    this.entryMetadataStore,
    this.vaultNavigationStore,
    this.systemLockEvents,
    this.workspaceWindow,
    this.applicationExit,
    this.revokeVaultSessions,
    this.paneWidthStorage,
    this.useMetaForShortcuts = false,
  });
  final bool hasSystemAppMenu;
  final VaultSelectionAccess<VaultLocation>? vaultFiles;
  final CoreRuntime? runtime;
  final VaultRecentHistory? recentHistory;
  final VaultUnlockAccess? vaultUnlockAccess;
  final EditingAuthorizationAccess? editingAuthorizationAccess;
  final RecoveryDirectoryAccess? recoveryReadAccess;
  final RecoveryDirectoryAccess? recoveryCleanupAccess;
  final ReadQuickUnlockContext? readQuickUnlockContext;
  final GuardedSensitiveClipboard? clipboard;
  final EntryWebsiteLauncher? websiteLauncher;
  final TotpQrImages? totpQrImages;
  final TotpQrDropTarget? totpQrDropTarget;
  final SecureInputAccess? secureInput;
  final PreferenceReader? preferences;
  final BackupLocationAccess? backupLocationAccess;
  final SettingsPresentation settingsPresentation;
  final SettingsWindowRequests? settingsWindowRequests;
  final SessionSaveAccessFactory? safeWriteAccess;
  final DocumentSaveAccessFactory? documentRecoverySaveAccess;
  final DocumentSaveAccessFactory? documentEditingSaveAccess;
  final AttachmentExportAccess? attachmentExportAccess;
  final VaultCreationAccess? vaultCreationAccess;
  final EntryMetadataStore? entryMetadataStore;
  final VaultNavigationStore? vaultNavigationStore;
  final Stream<BridgeWindowLockEvent>? systemLockEvents;
  final WorkspaceWindow? workspaceWindow;
  final Future<void> Function()? applicationExit;
  final Future<void> Function()? revokeVaultSessions;
  final WorkspacePaneWidthStorage? paneWidthStorage;
  final bool useMetaForShortcuts;

  WorkspaceWindow? get windowForPresentation {
    final window = workspaceWindow;
    if (window == null && hasSystemAppMenu) {
      // TODO: Bind system menu commands and window events in the host adapter.
      throw UnimplementedError('System menu window integration is not configured');
    }
    return window;
  }

  PreferenceReader requirePreferenceReader() {
    final reader = preferences;
    if (reader != null) return reader;
    // TODO: Supply persistent preference reads when bringing up each host.
    throw UnimplementedError('PreferenceReader is not configured for this host');
  }

  PreferenceStorage requirePreferenceStorage() {
    final storage = preferences;
    if (storage is! PreferenceStorage) {
      // TODO: Supply persistent preference storage when bringing up each host.
      throw UnimplementedError('PreferenceStorage is not configured for this host');
    }
    return storage;
  }

  ReadQuickUnlockContext requireQuickUnlockContext() {
    final read = readQuickUnlockContext;
    if (read != null) return read;
    // TODO: Supply biometric context when bringing up quick unlock on each host.
    throw UnimplementedError('Quick unlock context is not configured for this host');
  }

  TotpQrImages requireTotpQrImages() {
    final images = totpQrImages;
    if (images != null) return images;
    // TODO: Provide QR image selection and clipboard access on remaining hosts.
    throw UnimplementedError('TOTP QR image access is not configured for this host');
  }

  VaultUnlockAccess requireVaultUnlockAccess() {
    final access = vaultUnlockAccess;
    if (access == null) {
      // TODO: Supply scoped unlock access when bringing up each host.
      throw UnimplementedError('VaultUnlockAccess is not configured for this host');
    }
    return access;
  }

  VaultSelectionAccess<VaultLocation> requireVaultFiles() {
    final access = vaultFiles;
    if (access == null) {
      // TODO: Supply scoped vault file selection when bringing up this host.
      throw UnimplementedError('VaultSelectionAccess is not configured for this host');
    }
    return access;
  }

  Future<void> revokeScopedVaultSessions() async {
    final revoke = revokeVaultSessions;
    if (revoke == null) {
      // TODO: Register revocation for hosts that lend scoped vault files.
      throw UnimplementedError('Scoped vault session revocation is not configured');
    }
    await revoke();
  }

  CoreRuntime requireCoreRuntime() {
    final access = runtime;
    if (access == null) {
      // TODO: Register the Rust runtime when bringing up this host.
      throw UnimplementedError('Keelune core runtime is not implemented for this host');
    }
    return access;
  }
}
