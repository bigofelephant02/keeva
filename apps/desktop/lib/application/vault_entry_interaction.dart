import 'dart:async';

import '../vault_creation_fields.dart';
import '../vault_name_label.dart';

import 'package:flutter/material.dart';

import 'vault_session_surface.dart';
import 'action_registry.dart';
import 'document_vaults.dart';
import 'vault_access_page.dart';

/// Selection and lifecycle inputs supplied to the shared vault window.
class VaultEntryPresentation {
  const VaultEntryPresentation({
    required this.commands,
    required this.access,
    required this.busy,
    required this.canOpenSettings,
    required this.notices,
    this.onWindowEvent,
  });

  final ActionRegistry commands;
  final VaultAccessPresentation access;
  String get title => access.vaultTitle ?? vaultFileLabel(access.name ?? '密码库');
  final bool busy, canOpenSettings;
  final List<Widget> notices;
  final ValueChanged<VaultWindowEvent>? onWindowEvent;
}

/// Owns document entry interaction for the lifetime of the shared window.
class VaultEntryInteraction {
  VaultEntryInteraction({
    required this.model,
    required this.context,
    required this.password,
    required this.creationDialog,
    required this.isCreating,
    required this.setCreating,
    required this.changed,
    required this.canCreate,
  });

  final VaultEntryUseCase model;
  final BuildContext context;
  final TextEditingController password;
  final VoidCallback changed;
  final bool canCreate;
  final VaultCreationDialogFlow creationDialog;
  final bool Function() isCreating;
  final ValueChanged<bool> setCreating;
  Object? authentication;
  bool _disposed = false;
  bool get mounted => !_disposed && context.mounted;
  bool get canPop => !isCreating() && !model.busy;

  void start() {
    model.addListener(changed);
    unawaited(model.restoreStartup());
  }

  void revokeSession({required bool cancelFileWork}) {
    if (!mounted) return;
    final shouldLock = model.unlocked ||
        authentication != null ||
        (cancelFileWork && (model.busy || model.restoring || isCreating()));
    authentication = null;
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

  Future<void> submit(String secret) async {
    final attempt = Object();
    authentication = attempt;
    try {
      await model.unlock(secret);
    } finally {
      if (mounted && identical(authentication, attempt)) {
        authentication = null;
        if (model.unlocked) password.clear();
      }
    }
  }

  void back() {
    if (model.busy) return;
    password.clear();
  }

  bool get canChangeVault =>
      mounted && !model.busy && !isCreating();
  bool get canOpenSettings => !model.restoring && canChangeVault;
  bool get canLock => mounted && (model.unlocked || model.busy);

  Future<bool> open() {
    back();
    return model.open();
  }

  Future<void> createVault() async {
    back();
    setCreating(true);
    changed();
    try {
      await creationDialog.show<bool>(context, (dialog, title, password) async {
        final outcome = await model.create(title, password);
        if (!mounted || !dialog.mounted || ModalRoute.of(dialog)?.isActive != true) {
          return null;
        }
        if (outcome == VaultCreationOutcome.opened) {
          return const VaultCreationCompleted(true);
        }
        return VaultCreationNeedsInput(
          VaultCreationFormResult.fromOutcome(outcome, error: model.error),
        );
      });
    } finally {
      model.cancelCreation();
      setCreating(false);
      if (mounted) changed();
    }
  }

  VaultAccessPresentation get access => VaultAccessPresentation(
    selection: model.selectedSource,
    name: model.name,
    vaultTitle: model.vaultTitle,
    restoring: model.restoring,
    busy: model.busy,
    error: isCreating() ? null : model.error,
    canReselect: model.canReselect,
    password: password,
    unlock: submit,
    showCreate: canCreate,
  );

  VaultEntryPresentation presentation(ActionRegistry commands) => VaultEntryPresentation(
    commands: commands,
    busy: model.busy,
    canOpenSettings: canOpenSettings,
    notices: [
      if (model.error case final message?)
        VaultWorkspaceNotice(
          message,
          key: const Key('error'),
          error: true,
          actions: [
            if (model.canReselect)
              (
                label: '重新选择密码库',
                run: commands.callback(AppCommand.open),
              ),
          ],
        ),
    ],
    access: access,
  );
}
