import 'protected_clipboard.dart';
import 'vault_navigation_store.dart';
import 'channel_entry_metadata.dart';
import 'directory_entry_metadata.dart';
import 'vault_creation_access.dart';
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
import 'session_lock_events.dart';

const _sessionLockChannel = MethodChannel('dev.keeplune/session-lock');

/// The only platform selection point for these ports. Tests override this
/// provider with synthetic implementations, not production channel mocks.
final platformServicesProvider = Provider<PlatformServices>(
  (ref) => createPlatformServices(defaultTargetPlatform),
);

final sharedCoreRuntimeProvider = Provider<SharedCoreRuntime>(
  (ref) => SharedCoreRuntime(ref.watch(platformServicesProvider).runtime),
);

Future<String> _entryMetadataDirectory(MethodChannel channel) async {
  final String? path;
  try {
    path = await channel.invokeMethod<String>('entryMetadataDirectory');
  } on MissingPluginException {
    // TODO: Provide private metadata storage when bringing up each host.
    throw UnimplementedError('Entry metadata directory is not registered for this host');
  }
  if (path == null || path.isEmpty) throw PlatformException(code: 'metadata_unavailable');
  return path;
}

PlatformServices createPlatformServices(TargetPlatform platform) {
  if (platform == TargetPlatform.android) {
    return PlatformServices(
      capabilities: {
        PlatformCapability.coreRuntime,
      },
      locations: UnsupportedLocations(),
      systemLockEvents: receiveSessionLockEvents(_sessionLockChannel),
      runtime: AndroidDocumentRuntime(),
      secureInput: UnsupportedSecureInput(platform.name),
      documentFiles: const AndroidDocumentFiles(),
      // TODO: Bind a Rust-controlled writer once SAF supports the required
      // conditional publication and recovery guarantees for this provider.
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
      },
      locations: UnsupportedLocations(),
      systemLockEvents: receiveSessionLockEvents(_sessionLockChannel),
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
      readQuickUnlockContext: (selection) => readMacosQuickUnlockContext(channel, selection),
      useMetaForShortcuts: true,
      workspaceWindow: window,
      applicationExit: () => requestMacosApplicationExit(channel),
      paneWidthStorage: window,
      systemLockEvents: window.systemLockEvents,
      secureInput: MacosSecureInputAccess(clipboard),
      totpQrImages: macosTotpQrImages(channel),
      safeWriteAccess: (readPolicy) => MacosSafeWriteAccess(channel, readPolicy),
      vaultCreationAccess: const ChannelVaultCreationAccess(channel),
      attachmentExportAccess: const ChannelAttachmentExportAccess(channel),
      websiteLauncher: const ChannelWebsiteLauncher(channel),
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
  Never _unsupported() {
    // TODO: Provide vault location access on hosts that use scoped selections.
    throw UnimplementedError('VaultLocations is not configured for this host');
  }

  @override
  Future<VaultLocation?> choose({required String? currentSelection}) async =>
      _unsupported();
  @override
  Future<VaultLocation> reopen(
    String id, {
    required String? currentSelection,
  }) async => _unsupported();
  @override
  Future<void> rememberOpened(String selection) async => _unsupported();
  @override
  Future<bool> close(String selection) async => _unsupported();
  @override
  Future<RecentLocation?> lastOpened() async => _unsupported();
}
