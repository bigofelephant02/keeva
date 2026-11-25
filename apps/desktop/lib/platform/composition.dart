import 'dart:convert';

import 'rust_pane_widths.dart';

import 'protected_clipboard.dart';
import 'vault_creation_access.dart';
import 'attachment_export_access.dart';
import 'preference_storage.dart';
import 'safe_write_access.dart';
import 'content_actions.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show ExternalLibrary;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'contracts.dart';
import 'core_runtime.dart';
import 'rust_recent_vaults.dart';
import 'rust_workspace_metadata.dart';
import 'macos_services.dart';
import 'macos_qr_drop.dart';
import 'macos_secure_input.dart';
import 'secure_input_access.dart';
import 'session_lock_events.dart';
import 'settings_window_access.dart';
import 'vault_unlock_access.dart';
import 'editing_authorization_access.dart';
import 'recovery_directory_access.dart';
import '../application/platform_error_text.dart';
import 'capabilities.dart';
import 'frb_effect_core.dart';

const _sessionLockChannel = MethodChannel('dev.keeplune/session-lock');

/// The only platform selection point for these ports. Tests override this
/// provider with synthetic implementations, not production channel mocks.
final platformServicesProvider = Provider<PlatformServices>(
  (ref) => createPlatformServices(defaultTargetPlatform),
);

final sharedCoreRuntimeProvider = Provider<SharedCoreRuntime>(
  (ref) => SharedCoreRuntime(
    ref.watch(platformServicesProvider).requireCoreRuntime(),
  ),
);

Future<String> _privateMetadataDirectory(
  MethodChannel channel,
  String method,
) async {
  final String? path;
  try {
    path = await channel.invokeMethod<String>(method);
  } on MissingPluginException {
    // TODO: Provide private metadata storage when bringing up each host.
    throw UnimplementedError(
      'Entry metadata directory is not registered for this host',
    );
  } on PlatformException catch (error) {
    throw PlatformFailure(error.code, '无法访问应用存储。');
  }
  if (path == null || path.isEmpty) {
    throw const PlatformFailure('metadata_unavailable', '无法访问应用存储。');
  }
  return path;
}

PlatformServices createPlatformServices(TargetPlatform platform) {
  if (platform == TargetPlatform.macOS) {
    const channel = CopyingMethodChannel('dev.keeplune/core');
    final window = MacosWorkspaceWindow(channel);
    final clipboard = ClipboardRelay(channel);
    const files = MacosVaultLocations(channel);
    final metadata = RustWorkspaceMetadata(
      () => _privateMetadataDirectory(channel, 'vaultMetadataDirectory'),
      legacy: channel,
    );
    return PlatformServices(
      hasSystemAppMenu: true,
      vaultFiles: files,
      recentHistory: RustRecentVaults(
        directory: () =>
            _privateMetadataDirectory(channel, 'vaultMetadataDirectory'),
        files: files,
        recentSource: files.identifyRecentSource,
        releaseFileReference: files.releaseFileReference,
      ),
      runtime: const MacosCoreRuntime(channel),
      vaultUnlockAccess: const ChannelVaultUnlockAccess(channel).ports,
      editingAuthorizationAccess: const ChannelEditingAuthorizationAccess(
        channel,
      ),
      recoveryReadAccess: const ChannelRecoveryDirectoryAccess(channel)
          .borrowRead,
      recoveryCleanupAccess: const ChannelRecoveryDirectoryAccess(channel)
          .borrowCleanup,
      readQuickUnlockContext: (selection) =>
          readMacosQuickUnlockContext(channel, selection),
      useMetaForShortcuts: true,
      workspaceWindow: window,
      settingsWindowRequests: window,
      applicationExit: () => requestMacosApplicationExit(channel),
      revokeVaultSessions: () => revokeMacosVaultSessions(channel),
      paneWidthStorage: RustPaneWidths(
        directory: () =>
            _privateMetadataDirectory(channel, 'vaultMetadataDirectory'),
        legacy: () async =>
            jsonEncode(await channel.invokeMethod<Object>('windowPaneWidths')),
      ),
      systemLockEvents: receiveSessionLockEvents(_sessionLockChannel),
      secureInput: MacosSecureInputAccess(clipboard),
      totpQrImages: channelTotpQrImages(channel),
      totpQrDropTarget: MacosQrDropTarget.new,
      safeWriteAccess: () => MacosSafeWriteAccess(channel),
      vaultCreationAccess: ChannelVaultCreationAccess(
        channel,
        bindLocation: files.prepareCandidate,
      ),
      attachmentExportAccess: const ChannelAttachmentExportAccess(channel),
      websiteLauncher: EffectWebsiteLauncher(
        EffectExecutor(FrbEffectCore(), MacosCapabilities()),
      ),
      clipboard: clipboard,
      vaultNavigationStore: metadata,
      entryMetadataStore: metadata,
      settingsPresentation: SettingsPresentation.window(
        () => openMacosPreferencesWindow(channel),
      ),
      preferences: RustPreferenceStorage(
        directory: () =>
            _privateMetadataDirectory(channel, 'vaultMetadataDirectory'),
        legacy: const ChannelPreferenceReader(channel),
        clearClipboard: clipboard.clearOwned,
        clearLegacyNavigation: () async {
          final accepted = await channel.invokeMethod<bool>('clearLegacyNavigation');
          if (accepted != true) throw PlatformException(code: 'preferences');
        },
        publish: (preferences) async {
          final accepted = await channel.invokeMethod<bool>('applyPreferencesPresentation', preferences);
          if (accepted != true) throw PlatformException(code: 'preferences');
        },
      ),
    );
  }
  // TODO(Windows, Linux, Android): Implement and assemble the platform ports.
  return PlatformServices(secureInput: UnsupportedSecureInput(platform.name));
}


// The settings engine is launched by the native window host.
({SettingsWindowAccess access, Future<void> Function() initializeRuntime})
createSettingsWindowServices() => (
  access: const ChannelSettingsWindowAccess(),
  initializeRuntime: () => initializeRustRuntime(
    ExternalLibrary.process(iKnowHowToUseIt: true),
  ),
);
