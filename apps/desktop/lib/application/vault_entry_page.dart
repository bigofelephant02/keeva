import 'dart:async';

import '../vault_creation_fields.dart';
import '../vault_name_label.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'vault_session_surface.dart';
import 'action_registry.dart';
import 'document_vaults.dart';
import 'vault_access_page.dart';
import 'vault_workspace_access.dart';
import 'window_navigation.dart';

typedef VaultEntryWindowBuilder = Widget Function(VaultEntryPresentation entry);

/// Selection and lifecycle inputs supplied to the shared vault window.
class VaultEntryPresentation {
  const VaultEntryPresentation({
    this.surfaceKey,
    required this.commands,
    required this.access,
    required this.workspaceKey,
    required this.title,
    required this.busy,
    required this.canOpenSettings,
    required this.notices,
    required this.onLock,
    this.onBackground,
    required this.onDetach,
  });

  final GlobalKey<VaultSessionSurfaceState>? surfaceKey;
  final ActionRegistry commands;
  final VaultAccessPresentation access;
  final Key workspaceKey;
  final String title;
  final bool busy, canOpenSettings;
  final List<Widget> notices;
  final VoidCallback onLock, onDetach;
  final VoidCallback? onBackground;
}

/// Shared entry presentation. The injected use case owns all work and state.
class VaultEntryPage extends ConsumerStatefulWidget {
  const VaultEntryPage({
    super.key,
    required this.createUseCase,
    this.canCreate = true,
    required this.buildWindow,
  });
  final bool canCreate;
  final VaultEntryUseCase Function() createUseCase;
  final VaultEntryWindowBuilder buildWindow;
  @override
  ConsumerState<VaultEntryPage> createState() => _VaultEntryPageState();
}

class _VaultEntryPageState extends ConsumerState<VaultEntryPage> {
  late final VaultEntryUseCase model = widget.createUseCase();
  final surfaceKey = GlobalKey<VaultSessionSurfaceState>();
  VaultWorkspaceAccess? shownWorkspace;
  final password = TextEditingController();
  final creationDialog = VaultCreationDialogFlow();
  bool creating = false;
  Object? authentication;
  @override
  void initState() {
    super.initState();
    model.addListener(changed);
    unawaited(model.restoreStartup());
  }

  void changed() {
    if (!mounted) return;
    final workspace = model.workspace;
    if (!identical(shownWorkspace, workspace)) {
      ref.read(windowNavigationProvider.notifier).resetSession();
      shownWorkspace = workspace;
    }
    setState(() {});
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

  @override
  void dispose() {
    model.removeListener(changed);
    model.dispose();
    password.dispose();
    creationDialog.close(afterFrame: true);
    super.dispose();
  }

  Future<void> submit(String secret) async {
    final attempt = Object();
    authentication = attempt;
    try {
      await model.unlock(secret);
    } finally {
      if (identical(authentication, attempt)) authentication = null;
    }
  }

  void back() {
    if (model.busy) return;
    password.clear();
  }

  bool get canChangeVault =>
      mounted && !model.busy && !creating;

  Future<void> createVault() async {
    back();
    setState(() => creating = true);
    try {
      await creationDialog.show<bool>(context, (dialog, title, password) async {
        final outcome = await model.create(title, password);
        if (!mounted || !dialog.mounted || ModalRoute.of(dialog)?.isActive != true) {
          return null;
        }
        if (outcome == VaultCreationOutcome.opened) {
          return const VaultCreationCompleted(true);
        }
        return VaultCreationNeedsInput(VaultCreationFormResult(
          error: model.error,
          step: switch (outcome) {
            VaultCreationOutcome.retrySameDestination => VaultCreationFormStep.retry,
            VaultCreationOutcome.selectAnother => VaultCreationFormStep.chooseAnother,
            VaultCreationOutcome.checkDestination => VaultCreationFormStep.checkDestination,
            _ => VaultCreationFormStep.create,
          },
        ));
      });
    } finally {
      model.cancelCreation();
      if (mounted) setState(() => creating = false);
    }
  }

  late final commands = ActionRegistry({
    AppCommand.open: CommandBinding(
      enabled: () => canChangeVault,
      execute: () async {
        back();
        await model.open();
      },
    ),
    AppCommand.newVault: CommandBinding(
      enabled: () => canChangeVault && widget.canCreate,
      execute: createVault,
    ),
    AppCommand.lock: CommandBinding(
      enabled: () => mounted && (model.unlocked || model.busy),
      execute: () => revokeSession(cancelFileWork: true),
    ),
  });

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
    showCreate: widget.canCreate,
  );

  @override
  Widget build(BuildContext context) {
    final workspace = model.workspace;
    final name = model.vaultTitle ?? vaultFileLabel(model.name ?? '密码库');
    return PopScope(
      canPop: !creating && !model.busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) back();
      },
      child: widget.buildWindow(VaultEntryPresentation(
        surfaceKey: surfaceKey,
        commands: commands,
        busy: model.busy,
        canOpenSettings: !model.restoring && canChangeVault,
        title: name,
        workspaceKey: ObjectKey(workspace),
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
        onLock: () => revokeSession(cancelFileWork: true),
        onBackground: revokeSession,
        onDetach: () => revokeSession(cancelFileWork: true),
        access: access,
      )),
    );
  }
}
