import 'dart:async';

import 'vault_workspace_page.dart';
import '../vault_creation_fields.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'vault_session_surface.dart';
import '../recent_vault_picker.dart';
import '../platform/composition.dart';
import '../bridge/vault_unlock.dart' show invalidVaultPassword;
import 'app_preferences.dart';
import 'action_registry.dart';
import 'document_vaults.dart';
import 'draft_dialogs.dart';
import 'vault_access_page.dart';
import 'vault_open_flow.dart';
import 'vault_workspace_access.dart';
import 'window_navigation.dart';

String vaultDisplayName(String value) {
  final label = value.replaceFirst(RegExp(r'\.kdbx$', caseSensitive: false), '');
  return label.isEmpty ? '密码库' : label;
}

/// Shared entry presentation. The injected use case owns all work and state.
class VaultEntryPage extends ConsumerStatefulWidget {
  const VaultEntryPage({
    super.key,
    required this.createUseCase,
    this.canCreate = true,
    this.useMetaForShortcuts = false,
    this.systemLockEvents,
    this.windowNavigation,
  });
  final bool canCreate, useMetaForShortcuts;
  final Stream<Object?>? systemLockEvents;
  final WindowNavigationController? windowNavigation;
  final VaultEntryUseCase Function() createUseCase;
  @override
  ConsumerState<VaultEntryPage> createState() => _VaultEntryPageState();
}

class _VaultEntryPageState extends ConsumerState<VaultEntryPage> {
  late final VaultEntryUseCase model = widget.createUseCase();
  var workspaceNavigator = GlobalKey<NavigatorState>();
  VaultWorkspaceAccess? shownWorkspace;
  final password = TextEditingController();
  final creationDialogs = DraftDialogs();
  final recentPicker = RecentVaultPickerFlow();
  bool creating = false, obscure = true;
  Object? authentication;
  bool restoring = true, preferencesOpen = false;
  String? validation;
  bool hidePasswordError = false;

  bool get showPasswordError => !hidePasswordError && model.error == invalidVaultPassword;
  @override
  void initState() {
    super.initState();
    model.addListener(changed);
    model.loadRecent(restoreOnStartup: true).whenComplete(() {
      if (mounted) setState(() => restoring = false);
    });
  }

  void changed() {
    if (!mounted) return;
    final workspace = model.workspace;
    if (!identical(shownWorkspace, workspace)) {
      widget.windowNavigation?.resetSession();
      shownWorkspace = workspace;
      workspaceNavigator = GlobalKey<NavigatorState>();
    }
    setState(() {});
  }

  void revokeSession({bool cancelFileWork = false}) {
    if (!mounted) return;
    final shouldLock = model.unlocked ||
        authentication != null ||
        (cancelFileWork && (model.busy || restoring || creating));
    authentication = null;
    if (shouldLock) model.lock();
    password.clear();
    if (shouldLock) creationDialogs.close();
  }

  @override
  void dispose() {
    model.removeListener(changed);
    model.dispose();
    password.dispose();
    creationDialogs.close(afterFrame: true);
    super.dispose();
  }

  Future<void> submit() async {
    setState(() {
      validation = null;
      hidePasswordError = false;
    });
    if (password.text.isEmpty) {
      setState(() => validation = '请输入主密码');
      return;
    }
    final attempt = Object();
    authentication = attempt;
    final secret = password.text;
    password.clear();
    try {
      await model.unlock(secret);
    } finally {
      if (identical(authentication, attempt)) authentication = null;
    }
  }

  void back() {
    if (model.busy) return;
    password.clear();
    validation = null;
  }

  bool get canChangeVault =>
      mounted && !model.busy && !creating && !recentPicker.isOpen;

  Future<void> createVault() async {
    back();
    setState(() => creating = true);
    final title = TextEditingController(text: '我的密码库');
    final secret = TextEditingController();
    final confirmation = TextEditingController();
    var saving = false, hidden = true, checkDestination = false;
    String? problem;
    try {
      await creationDialogs.show<void>(
        context,
        (_) => StatefulBuilder(
          builder: (dialog, update) {
            Future<void> create() async {
              final error = validateVaultCreation(title.text, secret.text, confirmation.text);
              if (error != null) {
                update(() => problem = error);
                return;
              }
              update(() {
                saving = true;
                problem = null;
              });
              final outcome = await model.create(title.text, secret.text);
              if (!mounted || !dialog.mounted || ModalRoute.of(dialog)?.isActive != true) return;
              if (outcome == VaultCreationOutcome.opened) {
                creationDialogs.close();
                return;
              }
              if (outcome == VaultCreationOutcome.checkDestination) {
                secret.clear();
                confirmation.clear();
              }
              update(() {
                saving = false;
                checkDestination = outcome == VaultCreationOutcome.checkDestination;
                problem = model.error;
              });
            }

            return VaultCreationDialog(
              fields: VaultCreationFields(
                title: title,
                password: secret,
                confirmation: confirmation,
                enabled: !saving && !checkDestination,
                obscurePassword: hidden,
                onTogglePassword: () => update(() => hidden = !hidden),
              ),
              error: problem,
              busy: saving,
              closeLabel: checkDestination ? '关闭' : '取消',
              onClose: () => Navigator.pop(dialog),
              onSubmit: checkDestination ? null : create,
            );
          },
        ),
      );
    } finally {
      for (final controller in [title, secret, confirmation]) {
        controller.clear();
        controller.dispose();
      }
      if (mounted) setState(() => creating = false);
    }
  }

  Future<void> openPreferences() async {
    setState(() => preferencesOpen = true);
    try {
      await openWorkspacePreferences(
        context: context,
        ref: ref,
        backupActions: const {},
        isCurrent: () => mounted && !model.unlocked,
        showRestoreNavigation:
            ref.read(platformServicesProvider).entryMetadataDirectory != null,
        showBackupOptions:
            ref.read(platformServicesProvider).documentEditingSaveAccess != null,
      );
    } finally {
      if (mounted) setState(() => preferencesOpen = false);
    }
  }

  late final commands = ActionRegistry({
    AppCommand.settings: CommandBinding(
      enabled: () => mounted && !restoring && !model.unlocked &&
          !preferencesOpen && canChangeVault &&
          ref.read(platformServicesProvider).preferences != null,
      execute: openPreferences,
    ),
    AppCommand.open: CommandBinding(
      enabled: () => canChangeVault,
      execute: () async {
        back();
        await model.open();
      },
    ),
    AppCommand.clearRecent: CommandBinding(
      enabled: () => canChangeVault && model.recent.isNotEmpty,
      execute: model.clearRecent,
    ),
    AppCommand.openRecent: CommandBinding(
      enabled: () => canChangeVault,
      execute: switchVault,
    ),
    AppCommand.closeVault: CommandBinding(
      enabled: () => canChangeVault && model.name != null,
      execute: () async {
        back();
        await model.close(finishSubmittedChanges: true);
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
  })
    ..registerRecentVaultCommands(
      enabled: () => canChangeVault,
      select: (id) async {
        back();
        await model.openRecent(id);
      },
      forget: model.forgetRecent,
    );

  Future<void> switchVault() async {
    final access = model.workspace;
    bool isCurrent() => mounted && identical(access, model.workspace);
    await recentPicker.run(
      context: workspaceNavigator.currentContext ?? context,
      commands: commands,
      useRootNavigator: false,
      records: () => model.recent,
      unavailable: () => model.recentError != null,
      refresh: model.loadRecent,
      isCurrent: isCurrent,
      onOpenChanged: (_) {
        if (mounted) setState(() {});
      },
    );
  }

  Widget accessPage() => VaultAccessPage.forSession(
    state: VaultAccessState(
      hasRecords: model.recent.isNotEmpty,
      hasSelection: model.name != null,
      loading: restoring,
      recordsUnavailable: model.recentError != null,
    ),
    busy: model.busy,
    showCreate: widget.canCreate,
    onRetry: model.busy ? null : model.loadRecent,
    onUnlock: model.busy || model.name == null ? null : submit,
    passwordError: validation ?? (showPasswordError ? model.error : null),
    feedback: validation != null || model.error == invalidVaultPassword
        ? null
        : vaultAccessNotice(
            error: model.error,
            reselect: model.canReselect ? commands.callback(AppCommand.open) : null,
          ),
    commands: commands,
    recent: model.recent,
    name: model.name,
    canSwitchSelection: !model.busy,
    password: password,
    obscurePassword: obscure,
    onPasswordVisibilityChanged: () => setState(() => obscure = !obscure),
    onPasswordChanged: (_) {
      if (validation != null || showPasswordError) {
        setState(() {
          validation = null;
          hidePasswordError = true;
        });
      }
    },
  );

  @override
  Widget build(BuildContext context) {
    final workspace = model.workspace;
    return PopScope(
      canPop: !creating && !model.busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) back();
      },
      child: VaultSessionSurface(
        commands: commands,
        useMetaForShortcuts: widget.useMetaForShortcuts,
        workspaceHandlesShortcuts: true,
        workspaceBusy: model.busy,
        workspaceNotices: [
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
        systemLockEvents: widget.systemLockEvents,
        onSystemLock: () => revokeSession(cancelFileWork: true),
        onDetach: () => revokeSession(cancelFileWork: true),
        // The system picker can briefly hide the app without ending file work.
        onBackground: revokeSession,
        accessPage: (_) => accessPage(),
        workspace: workspace == null
            ? null
            : NavigatorPopHandler(
                enabled: !model.busy,
                onPopWithResult: (_) =>
                    workspaceNavigator.currentState?.maybePop(),
                child: Navigator(
                  key: workspaceNavigator,
                  onGenerateRoute: (_) => MaterialPageRoute<void>(
                    builder: (_) {
                      final page = VaultWorkspacePage(
                        access: workspace,
                        name: vaultDisplayName(model.name ?? '密码库'),
                        windowCommands: commands,
                      );
                      if (widget.windowNavigation != null) return page;
                      return ProviderScope(
                        overrides: [
                          windowNavigationProvider.overrideWith(
                            WindowNavigationController.new,
                          ),
                        ],
                        child: page,
                      );
                    },
                  ),
                ),
              ),
      ),
    );
  }
}
