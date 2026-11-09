import 'dart:async';

import '../vault_creation_fields.dart';
import '../vault_name_label.dart';

import 'package:flutter/material.dart';

import 'vault_session_surface.dart';
import 'action_registry.dart';
import 'document_vaults.dart';
import 'vault_access_page.dart';
import 'vault_open_flow.dart';

/// Selection and lifecycle inputs supplied to the shared vault window.
class VaultEntryPresentation {
  const VaultEntryPresentation({
    required this.commands,
    required this.access,
    required this.busy,
    required this.canOpenSettings,
    required this.notices,
    required this.onWindowEvent,
  });

  final ActionRegistry commands;
  final VaultAccessPresentation access;
  String get title => access.vaultTitle ?? vaultFileLabel(access.name ?? '密码库');
  final bool busy, canOpenSettings;
  final List<Widget> notices;
  final ValueChanged<VaultWindowEvent> onWindowEvent;
}

/// Owns document entry interaction for the lifetime of the shared window.
class VaultEntryInteraction {
  VaultEntryInteraction({
    required this.model,
    required this.context,
    required this.password,
    required this.changed,
    required this.canCreate,
  });

  final VaultEntryUseCase model;
  final BuildContext context;
  final TextEditingController password;
  final VoidCallback changed;
  final bool canCreate;
  final creationDialog = VaultCreationDialogFlow();
  bool creating = false;
  Object? authentication;
  bool _disposed = false;
  bool get mounted => !_disposed && context.mounted;
  bool get canPop => !creating && !model.busy;

  void start() {
    model.addListener(changed);
    unawaited(model.restoreStartup());
  }

  void revokeSession({bool cancelFileWork = false}) {
    if (!mounted) return;
    final shouldLock = model.unlocked ||
        authentication != null ||
        (cancelFileWork && (model.busy || model.restoring || creating));
    authentication = null;
    if (shouldLock) model.lock();
    password.clear();
    if (shouldLock) creationDialog.close();
  }

  void handleWindowEvent(VaultWindowEvent event) {
    revokeSession(cancelFileWork: event != VaultWindowEvent.background);
  }

  void dispose() {
    _disposed = true;
    model.removeListener(changed);
    model.dispose();
    creationDialog.close(afterFrame: true);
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
      mounted && !model.busy && !creating;
  bool get canOpenSettings => !model.restoring && canChangeVault;

  Future<void> createVault() async {
    back();
    creating = true;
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
      creating = false;
      if (mounted) changed();
    }
  }

  late final commands = ActionRegistry(vaultEntryCommands(
    canChangeSelection: () => canChangeVault,
    open: () {
      back();
      return model.open();
    },
    hasOpenFeedback: () => model.error != null,
    canCreate: () => canCreate,
    create: createVault,
    canLock: () => mounted && (model.unlocked || model.busy),
    lock: () => revokeSession(cancelFileWork: true),
  ));

  VaultAccessPresentation get access => VaultAccessPresentation(
    selection: model.selectedSource,
    name: model.name,
    vaultTitle: model.vaultTitle,
    restoring: model.restoring,
    busy: model.busy,
    error: creating ? null : model.error,
    canReselect: model.canReselect,
    password: password,
    unlock: submit,
    showCreate: canCreate,
  );

  VaultEntryPresentation get presentation => VaultEntryPresentation(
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
    onWindowEvent: handleWindowEvent,
    access: access,
  );
}
