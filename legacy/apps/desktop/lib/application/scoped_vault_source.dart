import 'package:flutter/services.dart' show PlatformException;

import '../bridge/vault_unlock.dart' show revokePlatformVaultUnlock;
import '../platform/contracts.dart' show PlatformServices, VaultLocation;
import '../platform/vault_creation_access.dart' show requireVaultCreationAccess;
import 'vault_creation_form_session.dart';
import 'vault_entry_binding.dart';
import 'vault_open_flow.dart';
import 'window_session.dart';

VaultEntryBinding bindScopedVaultEntry({
  required VaultOpenFlow<VaultLocation> opening,
  required WindowSessionController session,
  required PlatformServices Function() services,
  required bool Function() isWindowActive,
  required void Function() revokePresentation,
  required Future<PublishedVaultUnlock?> Function(String) unlock,
  required void Function(PlatformException) onCreationFailure,
}) => (
  opening: opening,
  busy: () => false,
  feedback: () => null,
  unlock: (password) async {
    await unlock(password);
  },
  unlockQuick: null,
  quickUnlockContext: null,
  prepareCreation: () async {
    final access = requireVaultCreationAccess(services().vaultCreationAccess);
    if (opening.opening) return null;
    return bindVaultCreationForm(
      access: access,
      openFlow: opening,
      session: session,
      isWindowActive: isWindowActive,
      onAdopted: unlock,
      onFailure: onCreationFailure,
    );
  },
  retirement: (
    retire: ({required retainSelection}) {
      session.retireSession(
        retainSelection: retainSelection,
        revokeCapabilities: revokePresentation,
      );
      return null;
    },
    confirmHost: () => services().revokeScopedVaultSessions(),
    readLockedRecovery: () => services().recoveryReadAccess,
  ),
  retireDocumentForClose: () async =>
      await services().workspaceWindow?.retireSourceForClose() == true,
  listen: null,
  dispose: null,
);

PreparedUnlockSource bindScopedUnlockSource({
  required PlatformServices services,
  required bool Function() isCurrent,
  required VaultAuthentication authenticate,
  required VaultAuthentication? authenticateRecovery,
  required Future<bool> Function(String, bool Function()) authorizeRecovery,
  required UnlockedWorkspaceFactory bindWorkspace,
}) => (
  isCurrent: isCurrent,
  readRecovery: services.recoveryReadAccess,
  cleanupRecovery: services.recoveryCleanupAccess,
  prepareQuickMetadata: null,
  rejectUnlock: (receipt) => revokePlatformVaultUnlock(
    services.requireVaultUnlockAccess().presentation,
    receipt,
  ),
  bindWriter: (receipt, _) {
    final makeWriteAccess = services.safeWriteAccess;
    if (receipt.writer == null ||
        !receipt.session.editable ||
        makeWriteAccess == null) {
      return null;
    }
    return makeWriteAccess;
  },
  bindWorkspace: bindWorkspace,
  authenticate: (selection, current, {required allowWriter}) =>
      authenticate(selection, current),
  authenticateRecovery: authenticateRecovery,
  authorizeRecovery: authorizeRecovery,
);
