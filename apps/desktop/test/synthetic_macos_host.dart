import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:keeplune/platform/composition.dart';
import 'package:keeplune/platform/contracts.dart';
import 'package:keeplune/platform/secure_input_access.dart';

const coreChannel = MethodChannel('dev.keeplune/core');

/// Exercises macOS channel adapters in widget tests without native views or menus.
PlatformServices syntheticMacosHost() {
  final host = createPlatformServices(TargetPlatform.macOS);
  return PlatformServices(
    capabilities: {
      ...host.capabilities.where(
        (value) => value != PlatformCapability.systemAppMenu,
      ),
    },
    locations: host.locations,
    runtime: host.runtime,
    vaultUnlockAccess: host.vaultUnlockAccess,
    editingAuthorizationAccess: host.editingAuthorizationAccess,
    recoveryReadAccess: host.recoveryReadAccess,
    recoveryCleanupAccess: host.recoveryCleanupAccess,
    recoveryDiscardAccess: host.recoveryDiscardAccess,
    recoveryCopyAccess: host.recoveryCopyAccess,
    readQuickUnlockContext: host.readQuickUnlockContext,
    clipboard: host.clipboard,
    websiteLauncher: host.websiteLauncher,
    totpQrImages: host.totpQrImages,
    preferences: host.preferences,
    openPreferencesWindow: host.openPreferencesWindow,
    safeWriteAccess: host.safeWriteAccess,
    attachmentExportAccess: host.attachmentExportAccess,
    vaultCreationAccess: host.vaultCreationAccess,
    sessionCopyAccess: host.sessionCopyAccess,
    entryMetadataStore: host.entryMetadataStore,
    vaultNavigationStore: host.vaultNavigationStore,
    secureInput: const SyntheticSecureInput(),
    systemLockEvents: host.systemLockEvents,
    paneWidthStorage: host.paneWidthStorage,
    workspaceWindow: host.workspaceWindow,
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
