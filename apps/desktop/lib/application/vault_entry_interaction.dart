import '../bridge/vault_creation.dart' show VaultCreationAttempt, nextVaultCreationOutcome;
import '../platform/contracts.dart' show VaultLocation;
import '../platform/vault_creation_access.dart' show VaultCreationAccess;
import '../vault_creation_fields.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'document_vaults.dart';
import 'vault_open_flow.dart';

/// Owns document entry interaction for the lifetime of the shared window.
class VaultEntryInteraction {
  VaultEntryInteraction({
    required this.model,
    required this.context,
    required this.password,
    required this.creationDialog,
    required this.isCreating,
    required this.changed,
  });

  final VaultEntryUseCase model;
  final BuildContext context;
  final TextEditingController password;
  final VoidCallback changed;
  final VaultCreationDialogFlow creationDialog;
  final bool Function() isCreating;
  bool _disposed = false;
  bool get mounted => !_disposed && context.mounted;
  bool get canPop => !isCreating() && !model.busy;

  void listen() => model.addListener(changed);

  void revokeSession({required bool passwordPending}) {
    if (!mounted) return;
    final shouldLock = passwordPending || model.unlocked || model.busy ||
        model.restoring || isCreating();
    try {
      if (shouldLock) model.lock();
    } finally {
      password.clear();
      if (shouldLock) creationDialog.close();
    }
  }

  void dispose() {
    _disposed = true;
    model.removeListener(changed);
    model.dispose();
  }

  void back() {
    if (model.busy) return;
    password.clear();
  }

  bool get canChangeVault =>
      mounted && !model.busy && !isCreating();
  bool get canOpenSettings => !model.restoring && canChangeVault;
  bool get canLock => mounted && (model.unlocked || model.busy);
}

/// Runs creation for a window whose existing host owns the selected source.
Future<void> runScopedVaultCreation({
  required Future<void> Function(VaultCreationSubmit) showForm,
  required VaultCreationAccess access,
  required VaultOpenFlow<VaultLocation> openFlow,
  required bool Function() isCurrent,
  required Future<void> Function(String password) onAdopted,
  required ValueChanged<PlatformException> onFailure,
}) async {
  final originalSelection = openFlow.currentSelection;
  final creation = VaultCreationAttempt(
    access: access,
    selection: originalSelection,
    isCurrent: () => isCurrent() && openFlow.currentSelection == originalSelection,
  );

  try {
    await showForm((title, password, formCurrent) async {
      final submission = await creation.submit(
        title: title,
        password: password,
        canOpen: formCurrent,
      );
      final location = submission.location;
      if (location == null) {
        if (!isCurrent() || !formCurrent()) return null;
        return (outcome: submission.outcome, error: submission.message);
      }
      final selection = location.selection;
      bool current() {
        if (!isCurrent() || !formCurrent()) return false;
        final selected = openFlow.currentSelection;
        // The scoped host may retire the old selection before publishing the new one.
        return selected == null || selected == originalSelection || selected == selection;
      }
      final bool adopted;
      try {
        adopted = await openFlow.adoptCreated(
          location,
          resolve: (created) async => created,
          isCurrent: current,
          finishTransfer: creation.close,
          afterAdoption: (_) => onAdopted(password),
        );
      } on PlatformException catch (failure) {
        if (!current()) return null;
        return (
          outcome: nextVaultCreationOutcome(creation, failure: failure),
          error: failure.message ?? '无法打开新建的密码库。',
        );
      }
      return adopted && formCurrent()
          ? (outcome: VaultCreationOutcome.opened, error: null)
          : null;
    });
  } finally {
    try {
      await creation.close();
    } on PlatformException catch (failure) {
      if (isCurrent()) onFailure(failure);
    }
  }
}
