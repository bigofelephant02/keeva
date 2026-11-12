import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:keeplune/platform/composition.dart';
import 'package:keeplune/platform/contracts.dart';
import 'package:keeplune/platform/secure_input_access.dart';

import 'synthetic_recent_history.dart';

const coreChannel = MethodChannel('dev.keeplune/core');

/// Exercises macOS channel adapters in widget tests without native views or menus.
PlatformServices syntheticMacosHost() {
  final host = createPlatformServices(TargetPlatform.macOS);
  return PlatformServices(
    vaultFiles: host.vaultFiles,
    recentHistory: SyntheticRecentHistory(() async {
      final raw = await coreChannel.invokeMethod<List<Object?>>('syntheticRecentFiles');
      if (raw != null) return decodeLegacyVaultReferences(raw);
      try {
        final id = await coreChannel.invokeMethod<String>('syntheticLastOpened');
        return id == null ? [] : [syntheticFileReference(id, 'synthetic.kdbx')];
      } on PlatformException catch (error) {
        throw PlatformFailure(error.code, error.message ?? '暂时无法读取上次打开的密码库。');
      }
    }, onRemember: (id) async {
      await coreChannel.invokeMethod<Object>('syntheticRemember', {'selection': id});
    }),
    runtime: host.runtime,
    vaultUnlockAccess: host.vaultUnlockAccess,
    editingAuthorizationAccess: host.editingAuthorizationAccess,
    recoveryReadAccess: host.recoveryReadAccess,
    recoveryCleanupAccess: host.recoveryCleanupAccess,
    readQuickUnlockContext: host.readQuickUnlockContext,
    clipboard: host.clipboard,
    websiteLauncher: host.websiteLauncher,
    totpQrImages: host.totpQrImages,
    preferences: host.preferences,
    settingsPresentation: host.settingsPresentation,
    safeWriteAccess: host.safeWriteAccess,
    attachmentExportAccess: host.attachmentExportAccess,
    vaultCreationAccess: host.vaultCreationAccess,
    entryMetadataStore: host.entryMetadataStore,
    vaultNavigationStore: host.vaultNavigationStore,
    secureInput: const SyntheticSecureInput(),
    systemLockEvents: host.systemLockEvents,
    paneWidthStorage: host.paneWidthStorage,
    workspaceWindow: host.workspaceWindow,
    applicationExit: host.applicationExit,
    revokeVaultSessions: host.revokeVaultSessions,
    useMetaForShortcuts: host.useMetaForShortcuts,
  );
}

/// Keeps widget tests independent of a native platform view.
class SyntheticSecureInput implements SecureInputAccess {
  const SyntheticSecureInput();

  @override
  Widget concealedField(TextField field, {required String label}) => field;

  @override
  bool hasFocus(BuildContext context) => false;
}
