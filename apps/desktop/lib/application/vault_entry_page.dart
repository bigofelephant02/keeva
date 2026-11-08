import 'dart:async';

import 'vault_workspace_page.dart';
import '../vault_creation_fields.dart';
import '../vault_name_label.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'vault_session_surface.dart';
import '../recent_vault_picker.dart';
import '../platform/composition.dart';
import '../bridge/vault_unlock.dart' show invalidVaultPassword;
import 'app_preferences.dart';
import 'action_registry.dart';
import 'document_vaults.dart';
import 'vault_access_page.dart';
import 'vault_open_flow.dart';
import 'vault_workspace_access.dart';
import 'window_navigation.dart';

typedef UnlockedVaultBuilder = Widget Function(
  VaultWorkspaceAccess access,
  String name,
  ActionRegistry commands,
);

/// Shared entry presentation. The injected use case owns all work and state.
class VaultEntryPage extends ConsumerStatefulWidget {
  const VaultEntryPage({
    super.key,
    required this.createUseCase,
    this.canCreate = true,
    this.useMetaForShortcuts = false,
    this.systemLockEvents,
    this.idleLockAfter,
    this.buildWorkspace,
  });
  final bool canCreate, useMetaForShortcuts;
  final Stream<Object?>? systemLockEvents;
  final Duration? idleLockAfter;
  final VaultEntryUseCase Function() createUseCase;
  final UnlockedVaultBuilder? buildWorkspace;
  @override
  ConsumerState<VaultEntryPage> createState() => _VaultEntryPageState();
}

class _VaultEntryPageState extends ConsumerState<VaultEntryPage> {
  late final VaultEntryUseCase model = widget.createUseCase();
  final surfaceKey = GlobalKey<VaultSessionSurfaceState>();
  VaultWorkspaceAccess? shownWorkspace;
  final password = TextEditingController();
  final creationDialog = VaultCreationDialogFlow();
  final recentPicker = RecentVaultPickerFlow();
  bool creating = false;
  Object? authentication;
  bool preferencesOpen = false;
  bool get showPasswordError => model.error == invalidVaultPassword;
  @override
  void initState() {
    super.initState();
    model.addListener(changed);
    unawaited(model.loadRecent(restoreOnStartup: true));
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
      mounted && !model.busy && !creating && !recentPicker.isOpen;

  Future<void> createVault() async {
    back();
    setState(() => creating = true);
    try {
      await creationDialog.show<void>(context, (dialog, title, password) async {
        final outcome = await model.create(title, password);
        if (!mounted || !dialog.mounted || ModalRoute.of(dialog)?.isActive != true) {
          return null;
        }
        if (outcome == VaultCreationOutcome.opened) {
          creationDialog.close();
          return null;
        }
        return VaultCreationFormResult(
          error: model.error,
          fieldsEditable: outcome != VaultCreationOutcome.retrySameDestination,
          submitLabel: switch (outcome) {
            VaultCreationOutcome.retrySameDestination => '重试',
            VaultCreationOutcome.selectAnother => '选择其他位置',
            _ => '创建',
          },
          destinationNeedsCheck: outcome == VaultCreationOutcome.checkDestination,
        );
      });
    } finally {
      model.cancelCreation();
      if (mounted) setState(() => creating = false);
    }
  }

  Future<void> openPreferences() {
    final services = ref.read(platformServicesProvider);
    return runAppPreferences(
      context: context,
      ref: ref,
      commands: commands,
      isCurrent: () => mounted && !model.unlocked,
      onOpenChanged: (open) {
        if (mounted) setState(() => preferencesOpen = open);
      },
      showRestoreNavigation: services.entryMetadataDirectory != null,
      showBackupOptions: services.documentEditingSaveAccess != null,
    );
  }

  late final commands = ActionRegistry({
    AppCommand.settings: CommandBinding(
      enabled: () => mounted && !model.restoring && !model.unlocked &&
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
      showPicker: switchVault,
      clear: model.clearRecent,
      hasReadableRecords: () => model.recent.isNotEmpty && model.recentError == null,
    );

  Future<void> switchVault() async {
    final access = model.workspace;
    bool isCurrent() => mounted && identical(access, model.workspace);
    await recentPicker.run(
      context: surfaceKey.currentState?.workspaceRouteContext ?? context,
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
      loading: model.restoring,
      recordsUnavailable: model.recentError != null,
    ),
    busy: model.busy,
    showCreate: widget.canCreate,
    onRetry: model.busy ? null : model.loadRecent,
    onUnlock: model.busy || model.name == null ? null : submit,
    passwordError: showPasswordError ? model.error : null,
    feedback: showPasswordError
        ? null
        : vaultAccessNotice(
            error: model.error,
            reselect: model.canReselect ? commands.callback(AppCommand.open) : null,
          ),
    commands: commands,
    recent: model.recent,
    name: model.name,
    vaultTitle: model.vaultTitle,
    selection: model.selectedSource,
    canSwitchSelection: !model.busy,
    password: password,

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
      child: VaultSessionSurface(
        key: surfaceKey,
        commands: commands,
        useMetaForShortcuts: widget.useMetaForShortcuts,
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
        idleLockAfter: widget.idleLockAfter,
        onSystemLock: () => revokeSession(cancelFileWork: true),
        onDetach: () => revokeSession(cancelFileWork: true),
        // The system picker can briefly hide the app without ending file work.
        onBackground: revokeSession,
        accessPage: (_) => accessPage(),
        workspaceSessionKey: workspace == null ? null : ObjectKey(workspace),
        workspace: workspace == null
            ? null
            : widget.buildWorkspace?.call(workspace, name, commands) ??
                VaultWorkspacePage(
                  access: workspace,
                  name: name,
                  windowCommands: commands,
                ),
      ),
    );
  }
}
