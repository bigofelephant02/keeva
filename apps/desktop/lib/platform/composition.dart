import 'protected_clipboard.dart';
import 'vault_navigation_store.dart';
import 'channel_entry_metadata.dart';
import 'directory_entry_metadata.dart';
import 'vault_creation_access.dart';
import 'session_copy_access.dart';
import 'attachment_export_access.dart';
import 'preference_storage.dart';
import 'safe_write_access.dart';
import 'content_actions.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'contracts.dart';
import 'core_runtime.dart';
import 'android_documents.dart';
import 'linux_documents.dart';
import 'macos_services.dart';
import 'macos_secure_input.dart';
import 'secure_input_access.dart';
import 'vault_unlock_access.dart';
import 'editing_authorization_access.dart';
import 'recovery_directory_access.dart';
import 'recovery_discard_access.dart';
import 'recovery_copy_access.dart';

const _sessionLockChannel = EventChannel('dev.keeplune/session-lock');

/// The only platform selection point for these ports. Tests override this
/// provider with synthetic implementations, not production channel mocks.
final platformServicesProvider = Provider<PlatformServices>(
  (ref) => createPlatformServices(defaultTargetPlatform),
);

final sharedCoreRuntimeProvider = Provider<SharedCoreRuntime>(
  (ref) => SharedCoreRuntime(ref.watch(platformServicesProvider).runtime),
);

Future<String> _entryMetadataDirectory(MethodChannel channel) async {
  final path = await channel.invokeMethod<String>('entryMetadataDirectory');
  if (path == null || path.isEmpty) throw PlatformException(code: 'metadata_unavailable');
  return path;
}

PlatformServices createPlatformServices(TargetPlatform platform) {
  if (platform == TargetPlatform.android) {
    return PlatformServices(
      capabilities: {
        PlatformCapability.coreRuntime,
        PlatformCapability.documentCreation,
      },
      locations: UnsupportedLocations(),
      systemLockEvents: _sessionLockChannel.receiveBroadcastStream(),
      runtime: AndroidDocumentRuntime(),
      secureInput: UnsupportedSecureInput(platform.name),
      documentFiles: const AndroidDocumentFiles(),
      websiteLauncher: const ChannelWebsiteLauncher(
        MethodChannel('dev.keeplune/content'),
      ),
      clipboard: ClipboardRelay.forTransport(
        const ChannelSensitiveClipboard(MethodChannel('dev.keeplune/content')),
      ),
      documentEntryMetadata: DirectoryEntryMetadataAccess(
        () => _entryMetadataDirectory(const MethodChannel('dev.keeplune/content')),
      ),
      preferences: const ChannelPreferenceStorage(
        MethodChannel('dev.keeplune/content'),
      ),
    );
  }
  if (platform == TargetPlatform.linux) {
    return PlatformServices(
      capabilities: {
        PlatformCapability.coreRuntime,
        PlatformCapability.documentCreation,
      },
      locations: UnsupportedLocations(),
      systemLockEvents: _sessionLockChannel.receiveBroadcastStream(),
      runtime: LinuxDocumentRuntime(),
      secureInput: UnsupportedSecureInput(platform.name),
      documentFiles: const LinuxDocumentFiles(),
      paneWidthStorage: const LinuxWorkspacePaneWidths(),
      vaultCreationAccess: const ChannelVaultCreationAccess(
        MethodChannel('dev.keeplune/linux-documents'),
      ),
      attachmentExportAccess: const ChannelAttachmentExportAccess(
        MethodChannel('dev.keeplune/linux-documents'),
      ),
      websiteLauncher: const ChannelWebsiteLauncher(
        MethodChannel('dev.keeplune/content'),
      ),
      clipboard: ClipboardRelay.forTransport(
        const ChannelSensitiveClipboard(MethodChannel('dev.keeplune/content')),
      ),
      documentEntryMetadata: DirectoryEntryMetadataAccess(
        () => _entryMetadataDirectory(const MethodChannel('dev.keeplune/linux-documents')),
      ),
      preferences: const JsonPreferenceStorage(
        MethodChannel('dev.keeplune/linux-documents'),
      ),
    );
  }
  if (platform == TargetPlatform.macOS) {
    const channel = MethodChannel('dev.keeplune/core');
    final window = MacosWorkspaceWindow(channel);
    final clipboard = ClipboardRelay(channel);
    return PlatformServices(
      capabilities: {
        PlatformCapability.systemAppMenu,
        PlatformCapability.coreRuntime,
      },
      locations: const MacosVaultLocations(channel),
      runtime: MacosCoreRuntime(),
      vaultUnlockAccess: const ChannelVaultUnlockAccess(channel),
      editingAuthorizationAccess: const ChannelEditingAuthorizationAccess(channel),
      recoveryReadAccess: const ChannelRecoveryDirectoryAccess(channel).borrowRead,
      recoveryCleanupAccess: const ChannelRecoveryDirectoryAccess(channel).borrowCleanup,
      recoveryDiscardAccess: const RecoveryDiscardAccess(channel),
      recoveryCopyAccess: const ChannelRecoveryCopyAccess(channel),
      readQuickUnlockContext: (selection) =>
          channel.invokeMapMethod<String, dynamic>(
            'quickUnlockContext', {'selection': selection},
          ),
      useMetaForShortcuts: true,
      workspaceWindow: window,
      paneWidthStorage: window,
      systemLockEvents: window.systemLockEvents,
      secureInput: MacosSecureInputAccess(clipboard),
      totpQrImages: (
        select: () => channel.invokeMethod<String>('selectTotpQrImage'),
        paste: () => channel.invokeMethod<String>('pasteTotpQrImage'),
      ),
      safeWriteAccess: macosSafeWriteAccess,
      vaultCreationAccess: const ChannelVaultCreationAccess(channel),
      sessionCopyAccess: const ChannelSessionCopyAccess(channel),
      attachmentExportAccess: const ChannelAttachmentExportAccess(channel),
      websiteLauncher: const MacosWebsiteLauncher(channel),
      clipboard: clipboard,
      vaultNavigationStore: const ChannelVaultNavigationStore(channel),
      entryMetadataStore: const PlatformEntryMetadataStore(channel),
      openPreferencesWindow: () => channel.invokeMethod<void>('showSettingsWindow'),
      preferences: const ChannelPreferenceStorage(channel),
    );
  }
  return PlatformServices(
    capabilities: {},
    locations: UnsupportedLocations(),
    runtime: UnsupportedRuntime(),
    secureInput: UnsupportedSecureInput(platform.name),
  );
}

Never unavailable() =>
    throw const PlatformFailure('unsupported', '当前平台暂不支持此操作');

class UnsupportedRuntime implements CoreRuntime {
  @override
  Future<void> initialize() async => unavailable();
}

class UnsupportedLocations implements VaultLocations {
  @override
  Future<VaultLocation?> choose({required String? currentSelection}) async =>
      unavailable();
  @override
  Future<VaultLocation> reopen(
    String id, {
    required String? currentSelection,
  }) async => unavailable();
  @override
  Future<VaultLocation> reload(String selection) async => unavailable();
  @override
  Future<bool> close(String selection) async => unavailable();
  @override
  Future<List<RecentLocation>> recent() async => unavailable();
}
