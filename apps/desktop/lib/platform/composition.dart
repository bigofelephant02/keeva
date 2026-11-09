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

PlatformServices createPlatformServices(
  TargetPlatform platform, {
  bool nativeWindowChrome = true,
  bool useMacosSecureInput = true,
}) {
  if (platform == TargetPlatform.android) {
    return PlatformServices(
      capabilities: {
        PlatformCapability.coreRuntime,
        PlatformCapability.documentEntry,
        PlatformCapability.documentCreation,
      },
      locations: UnsupportedLocations(),
      systemLockEvents: _sessionLockChannel.receiveBroadcastStream(),
      runtime: AndroidDocumentRuntime(),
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
        PlatformCapability.documentEntry,
        PlatformCapability.documentCreation,
      },
      locations: UnsupportedLocations(),
      systemLockEvents: _sessionLockChannel.receiveBroadcastStream(),
      runtime: LinuxDocumentRuntime(),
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
        if (nativeWindowChrome) ...{
          PlatformCapability.nativeWindowChrome,
          PlatformCapability.systemAppMenu,
        },
        PlatformCapability.vaultLocations,
        PlatformCapability.recentLocations,
        PlatformCapability.coreRuntime,
      },
      locations: const MacosVaultLocations(MethodChannel('dev.keeplune/core')),
      runtime: MacosCoreRuntime(),
      vaultUnlockAccess: const ChannelVaultUnlockAccess(
        MethodChannel('dev.keeplune/core'),
      ),
      editingAuthorizationAccess: const ChannelEditingAuthorizationAccess(
        MethodChannel('dev.keeplune/core'),
      ),
      recoveryReadAccess: const ChannelRecoveryDirectoryAccess(
        MethodChannel('dev.keeplune/core'),
      ).borrowRead,
      recoveryCleanupAccess: const ChannelRecoveryDirectoryAccess(
        MethodChannel('dev.keeplune/core'),
      ).borrowCleanup,
      recoveryDiscardAccess: const RecoveryDiscardAccess(
        MethodChannel('dev.keeplune/core'),
      ),
      recoveryCopyAccess: const ChannelRecoveryCopyAccess(
        MethodChannel('dev.keeplune/core'),
      ),
      readQuickUnlockContext: (selection) =>
          const MethodChannel('dev.keeplune/core').invokeMapMethod<String, dynamic>(
            'quickUnlockContext', {'selection': selection},
          ),
      useMetaForShortcuts: true,
      workspaceWindow: window,
      systemLockEvents: window.systemLockEvents,
      secureInput: useMacosSecureInput ? MacosSecureInputAccess(clipboard) : null,
      totpQrImages: (
        select: () => const MethodChannel('dev.keeplune/core')
            .invokeMethod<String>('selectTotpQrImage'),
        paste: () => const MethodChannel('dev.keeplune/core')
            .invokeMethod<String>('pasteTotpQrImage'),
      ),
      safeWriteAccess: macosSafeWriteAccess,
      vaultCreationAccess: const ChannelVaultCreationAccess(
        MethodChannel('dev.keeplune/core'),
      ),
      sessionCopyAccess: const ChannelSessionCopyAccess(
        MethodChannel('dev.keeplune/core'),
      ),
      attachmentExportAccess: const ChannelAttachmentExportAccess(
        MethodChannel('dev.keeplune/core'),
      ),
      websiteLauncher: const MacosWebsiteLauncher(
        MethodChannel('dev.keeplune/core'),
      ),
      clipboard: clipboard,
      vaultNavigationStore: const ChannelVaultNavigationStore(
        MethodChannel('dev.keeplune/core'),
      ),
      entryMetadataStore: const PlatformEntryMetadataStore(
        MethodChannel('dev.keeplune/core'),
      ),
      openPreferencesWindow: () => const MethodChannel('dev.keeplune/core')
          .invokeMethod<void>('showSettingsWindow'),
      preferences: const ChannelPreferenceStorage(
        MethodChannel('dev.keeplune/core'),
      ),
    );
  }
  return PlatformServices(
    capabilities: {},
    locations: UnsupportedLocations(),
    runtime: UnsupportedRuntime(),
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
