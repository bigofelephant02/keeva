import 'dart:async';

import '../vault_creation_fields.dart';
import '../vault_name_label.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'vault_session_surface.dart';
import '../recent_vault_picker.dart';
import '../platform/composition.dart';
import 'app_preferences.dart';
import 'action_registry.dart';
import 'document_vaults.dart';
import 'vault_access_page.dart';
import 'vault_open_flow.dart';
import 'vault_workspace_access.dart';
import 'window_navigation.dart';

typedef VaultEntryWindowBuilder = Widget Function(VaultEntryPresentation entry);

/// Selection and lifecycle inputs supplied by a document session to the window.
class VaultEntryPresentation {
  const VaultEntryPresentation({
    required this.surfaceKey,
    required this.commands,
    required this.accessPage,
    required this.workspace,
    required this.title,
    required this.busy,
    required this.notices,
    required this.useMetaForShortcuts,
    required this.systemLockEvents,
    required this.idleLockAfter,
    required this.onLock,
    required this.onBackground,
  });

  final GlobalKey<VaultSessionSurfaceState> surfaceKey;
  final ActionRegistry commands;
  final WidgetBuilder accessPage;
  final VaultWorkspaceAccess? workspace;
  final String title;
  final bool busy, useMetaForShortcuts;
  final List<Widget> notices;
  final Stream<Object?>? systemLockEvents;
  final Duration? idleLockAfter;
  final VoidCallback onLock, onBackground;
}

/// Shared entry presentation. The injected use case owns all work and state.
class VaultEntryPage extends ConsumerStatefulWidget {
  const VaultEntryPage({
    super.key,
    required this.createUseCase,
    this.canCreate = true,
    this.useMetaForShortcuts = false,
    this.systemLockEvents,
    this.idleLockAfter,
    required this.buildWindow,
  });
  final bool canCreate, useMetaForShortcuts;
  final Stream<Object?>? systemLockEvents;
  final Duration? idleLockAfter;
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
  final recentPicker = RecentVaultPickerFlow();
  bool creating = false;
  Object? authentication;
  bool preferencesOpen = false;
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

  Widget accessPage() => lockedVaultPage(
    commands: commands,
    recent: model.recent,
    recentError: model.recentError,
    selection: model.selectedSource,
    name: model.name,
    vaultTitle: model.vaultTitle,
    restoring: model.restoring,
    busy: model.busy,
    error: creating ? null : model.error,
    canReselect: model.canReselect,
    password: password,
    unlock: submit,
    retry: model.loadRecent,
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
        useMetaForShortcuts: widget.useMetaForShortcuts,
        busy: model.busy,
        title: name,
        workspace: workspace,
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
        systemLockEvents: widget.systemLockEvents,
        idleLockAfter: widget.idleLockAfter,
        onLock: () => revokeSession(cancelFileWork: true),
        onBackground: revokeSession,
        accessPage: (_) => accessPage(),
      )),
    );
  }
}
