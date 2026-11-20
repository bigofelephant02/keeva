import 'dart:io';
import 'dart:convert';

import 'rust_pane_widths.dart';

import 'protected_clipboard.dart';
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
import 'rust_recent_vaults.dart';
import 'rust_workspace_metadata.dart';
import 'document_files.dart';
import 'linux_documents.dart';
import 'windows_documents.dart';
import 'windows_backup_location.dart';
import 'backup_location_access.dart';
import 'macos_services.dart';
import 'macos_qr_drop.dart';
import 'macos_secure_input.dart';
import 'secure_input_access.dart';
import 'session_lock_events.dart';
import 'vault_unlock_access.dart';
import 'editing_authorization_access.dart';
import 'recovery_directory_access.dart';

const _sessionLockChannel = MethodChannel('dev.keeplune/session-lock');
const _contentChannel = MethodChannel('dev.keeplune/content');
const _linuxDocumentChannel = MethodChannel('dev.keeplune/linux-documents');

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

Future<String> _entryMetadataDirectory(MethodChannel channel) async {
  try {
    return await _privateMetadataDirectory(channel, 'entryMetadataDirectory');
  } on PlatformFailure catch (error) {
    throw PlatformException(
      code: error.code,
      message: error.message,
      details: error.details,
    );
  }
}

PlatformServices _documentServices({
  required TargetPlatform platform,
  required CoreRuntime runtime,
  required DocumentFiles files,
  required VaultRecentHistory recentHistory,
  required MethodChannel metadataChannel,
  required PreferenceReader preferences,
  Future<void> Function(Map<String, dynamic>)? publishPreferences,
  Future<String?> Function()? legacyPaneWidths,
  BackupLocationAccess? backupLocation,
  VaultCreationAccess? creation,
  DocumentSaveAccessFactory? documentWriter,
  EditingAuthorizationAccess? editingAuthorization,
  AttachmentExportAccess? attachmentExport,
  WorkspaceWindow? workspaceWindow,
  Future<void> Function()? applicationExit,
  bool protectedClipboardAvailable = false,
  bool systemLockEventsAvailable = false,
  SecureInputAccess? secureInput,
}) {
  final metadata = RustWorkspaceMetadata(
    () => _entryMetadataDirectory(metadataChannel),
  );
  final clipboard = platform == TargetPlatform.windows
      ? ClipboardRelay(_contentChannel)
      : protectedClipboardAvailable
          ? ClipboardRelay.forTransport(const ChannelSensitiveClipboard(_contentChannel))
          : null;
  return PlatformServices(
    settingsPresentation: const SettingsPresentation.inline(),
    backupLocationAccess: backupLocation,
    runtime: runtime,
    secureInput: secureInput ?? UnsupportedSecureInput(platform.name),
    systemLockEvents: systemLockEventsAvailable
        ? receiveSessionLockEvents(_sessionLockChannel)
        : null,
    vaultFiles: files,
    recentHistory: recentHistory,
    websiteLauncher: const ChannelWebsiteLauncher(_contentChannel),
    clipboard: clipboard,
    entryMetadataStore: metadata,
    vaultNavigationStore: metadata,
    preferences: RustPreferenceStorage(
      directory: () => _entryMetadataDirectory(metadataChannel),
      legacy: preferences,
      clearClipboard: clipboard?.clearOwned,
      publish: publishPreferences,
    ),
    paneWidthStorage: RustPaneWidths(
      directory: () => _entryMetadataDirectory(metadataChannel),
      legacy: legacyPaneWidths,
    ),
    totpQrImages: platform == TargetPlatform.windows
          // TODO(Windows, Android): Provide native QR image drop transport.
        ? channelTotpQrImages(_contentChannel)
        : null,
    vaultCreationAccess: creation,
    documentEditingSaveAccess: documentWriter,
    editingAuthorizationAccess: editingAuthorization,
    documentRecoverySaveAccess: documentWriter,
    attachmentExportAccess: attachmentExport,
    workspaceWindow: workspaceWindow,
    applicationExit: applicationExit,
  );
}

PlatformServices createPlatformServices(TargetPlatform platform) {
  if (platform == TargetPlatform.windows) {
    const files = WindowsDocumentFiles();
    const channel = WindowsDocumentFiles.channel;
    const window = MethodChannel('dev.keeplune/window');
    return _documentServices(
      platform: platform,
      runtime: DynamicRustRuntime(() => File(Platform.resolvedExecutable)
          .parent.uri.resolve('vault_native.dll').toFilePath()),
      files: files,
      secureInput: const WindowsSecureInputAccess(),
      recentHistory: RustRecentVaults(
        directory: () => _privateMetadataDirectory(channel, 'entryMetadataDirectory'),
        files: files,
      ),
      creation: const ChannelVaultCreationAccess(channel),
      editingAuthorization: WindowsEditingAuthorizationAccess(files),
      backupLocation: WindowsBackupLocationAccess(
        directory: () => _entryMetadataDirectory(channel),
      ),
      documentWriter: (writer, policy) =>
          ChannelSafeWriteAccess(channel, policy, expectedWriter: writer),
      attachmentExport: const ChannelAttachmentExportAccess(channel),
      systemLockEventsAvailable: true,
      workspaceWindow: ChannelWorkspaceWindow(window),
      applicationExit: () => window.invokeMethod<void>('requestApplicationExit'),
      metadataChannel: channel,
      preferences: const JsonPreferenceReader(channel),
      publishPreferences: (preferences) async {
        final accepted = await window.invokeMethod<bool>('applyAppearance', preferences['appearance']);
        if (accepted != true) throw PlatformException(code: 'appearance_unavailable');
      },
    );
  }
  if (platform == TargetPlatform.android) {
    // TODO: Bind a Rust-controlled writer once SAF supports conditional publication and recovery.
    const files = AndroidDocumentFiles();
    return _documentServices(
      platform: platform,
      runtime: DynamicRustRuntime(() => 'libvault_native.so'),
      files: files,
      recentHistory: RustRecentVaults(
        directory: () => _privateMetadataDirectory(
          _contentChannel,
          'vaultMetadataDirectory',
        ),
        files: files,
        identifyFileReference: files.identifyFileReference,
        releaseFileReference: files.releaseFileReference,
      ),
      // TODO(Android): Rebind native secure input when its revocable clipboard
      // context and direct system lock retirement are available.
      metadataChannel: _contentChannel,
      preferences: const JsonPreferenceReader(_contentChannel),
    );
  }
  if (platform == TargetPlatform.linux) {
    const files = LinuxDocumentFiles();
    return _documentServices(
      platform: platform,
      runtime: DynamicRustRuntime(
        () =>
            File(Platform.resolvedExecutable).parent.uri
                .resolve('lib/libvault_native.so')
                .toFilePath(),
      ),
      files: files,
      recentHistory: RustRecentVaults(
        directory: () => _privateMetadataDirectory(
          _linuxDocumentChannel,
          'entryMetadataDirectory',
        ),
        files: files,
      ),
      metadataChannel: _linuxDocumentChannel,
      protectedClipboardAvailable: true,
      systemLockEventsAvailable: true,
      preferences: const JsonPreferenceReader(_linuxDocumentChannel),
      legacyPaneWidths: () =>
          _linuxDocumentChannel.invokeMethod<String>('readPaneWidths'),
      creation: const ChannelVaultCreationAccess(_linuxDocumentChannel),
      attachmentExport: const ChannelAttachmentExportAccess(
        _linuxDocumentChannel,
      ),
    );
  }
  if (platform == TargetPlatform.macOS) {
    const channel = MethodChannel('dev.keeplune/core');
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
        identifyFileReference: files.identifyFileReference,
        releaseFileReference: files.releaseFileReference,
      ),
      runtime: const MacosCoreRuntime(channel),
      vaultUnlockAccess: const ChannelVaultUnlockAccess(channel),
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
      applicationExit: () => requestMacosApplicationExit(channel),
      revokeVaultSessions: () => revokeMacosVaultSessions(channel),
      paneWidthStorage: RustPaneWidths(
        directory: () =>
            _privateMetadataDirectory(channel, 'vaultMetadataDirectory'),
        legacy: () async =>
            jsonEncode(await channel.invokeMethod<Object>('windowPaneWidths')),
      ),
      systemLockEvents: window.systemLockEvents,
      secureInput: MacosSecureInputAccess(clipboard),
      totpQrImages: channelTotpQrImages(channel, dropTarget: MacosQrDropTarget.new),
      safeWriteAccess: (readPolicy) =>
          MacosSafeWriteAccess(channel, readPolicy),
      vaultCreationAccess: ChannelVaultCreationAccess(
        channel,
        bindLocation: files.prepareCandidate,
      ),
      attachmentExportAccess: const ChannelAttachmentExportAccess(channel),
      websiteLauncher: const ChannelWebsiteLauncher(channel),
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
  return PlatformServices(secureInput: UnsupportedSecureInput(platform.name));
}
