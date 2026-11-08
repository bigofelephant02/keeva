import 'dart:async';

import 'vault_workspace_page.dart';
import '../entry_theme.dart';
import '../keelune_theme.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import '../adaptive_page_surface.dart';
import '../vault_switch_menu.dart';
import '../recent_vault_picker.dart';
import 'action_registry.dart';
import 'document_vaults.dart';
import 'vault_access_page.dart';
import 'window_navigation.dart';

String vaultDisplayName(String value) {
  final label = value.replaceFirst(RegExp(r'\.kdbx$', caseSensitive: false), '');
  return label.isEmpty ? '密码库' : label;
}

/// Shared entry presentation. The injected use case owns all work and state.
class VaultEntryPage extends StatefulWidget {
  const VaultEntryPage({
    super.key,
    required this.createUseCase,
    this.canCreate = true,
    this.systemLockEvents,
  });
  final bool canCreate;
  final Stream<Object?>? systemLockEvents;
  final VaultEntryUseCase Function() createUseCase;
  @override
  State<VaultEntryPage> createState() => _VaultEntryPageState();
}

class _VaultEntryPageState extends State<VaultEntryPage>
    with WidgetsBindingObserver {
  late final VaultEntryUseCase model = widget.createUseCase();
  final workspaceNavigator = GlobalKey<NavigatorState>();
  final title = TextEditingController(text: '我的密码库');
  final password = TextEditingController();
  final confirmation = TextEditingController();
  bool creating = false, obscure = true;
  Object? authentication;
  bool restoring = true;
  String? validation;
  StreamSubscription<Object?>? systemLockSubscription;
  @override
  void initState() {
    super.initState();
    model.addListener(changed);
    systemLockSubscription = widget.systemLockEvents?.listen(
      (_) => revokeForSystemEvent(cancelFileWork: true),
      onError: (Object _) {},
    );
    model.loadRecent(restoreOnStartup: true).whenComplete(() {
      if (mounted) setState(() => restoring = false);
    });
    WidgetsBinding.instance.addObserver(this);
  }

  void changed() {
    if (mounted) setState(() {});
  }

  void revokeForSystemEvent({bool cancelFileWork = false}) {
    if (!mounted) return;
    final shouldLock = model.unlocked ||
        authentication != null ||
        (cancelFileWork && (model.busy || restoring));
    authentication = null;
    if (shouldLock) model.lock();
    password.clear();
    confirmation.clear();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached) {
      revokeForSystemEvent(cancelFileWork: true);
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      // Opening the system document picker can temporarily hide this page.
      revokeForSystemEvent();
    }
  }

  @override
  void dispose() {
    unawaited(systemLockSubscription?.cancel());
    WidgetsBinding.instance.removeObserver(this);
    model.removeListener(changed);
    model.dispose();
    title.dispose();
    password.dispose();
    confirmation.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    setState(() => validation = null);
    if (creating && title.text.trim().isEmpty) {
      setState(() => validation = '请输入密码库名称');
      return;
    }
    if (password.text.isEmpty) {
      setState(() => validation = '请输入主密码');
      return;
    }
    if (creating && password.text != confirmation.text) {
      setState(() => validation = '两次输入的密码不一致');
      return;
    }
    if (creating) {
      final done = await model.create(title.text, password.text);
      if (!mounted) return;
      if (done) {
        password.clear();
        confirmation.clear();
        setState(() => creating = false);
      }
    } else {
      final attempt = Object();
      authentication = attempt;
      try {
        await model.unlock(password.text);
        if (mounted && identical(authentication, attempt) && model.unlocked) {
          password.clear();
        }
      } finally {
        if (identical(authentication, attempt)) authentication = null;
      }
    }
  }

  void back() {
    if (model.busy) return;
    password.clear();
    confirmation.clear();
    validation = null;
    if (creating) {
      setState(() => creating = false);
    }
  }

  bool get canChangeVault => mounted && !model.busy;

  late final commands = ActionRegistry({
    AppCommand.open: CommandBinding(
      enabled: () => canChangeVault,
      execute: () async {
        back();
        await model.open();
      },
    ),
    AppCommand.openRecent: CommandBinding(
      enabled: () => canChangeVault,
      execute: switchVault,
    ),
    AppCommand.closeVault: CommandBinding(
      enabled: () => canChangeVault && model.name != null,
      execute: () async {
        back();
        await model.close();
      },
    ),
    AppCommand.newVault: CommandBinding(
      enabled: () => canChangeVault && widget.canCreate,
      execute: () {
        back();
        setState(() => creating = true);
      },
    ),
    AppCommand.lock: CommandBinding(
      enabled: () => mounted && model.unlocked,
      execute: model.lock,
    ),
  })
    ..registerArgument(
      selectRecentVaultCommand,
      ArgumentBinding<String>(
        enabled: (id) => canChangeVault && id.isNotEmpty,
        execute: (id) async {
          back();
          await model.openRecent(id);
        },
      ),
    )
    ..registerArgument(
      forgetRecentVaultCommand,
      ArgumentBinding<String>(
        enabled: (id) => canChangeVault && id.isNotEmpty,
        execute: model.forgetRecent,
      ),
    );

  Future<void> switchVault() async {
    final access = model.workspace;
    final choice = await showDialog<RecentVaultChoice>(
      context: workspaceNavigator.currentContext ?? context,
      useRootNavigator: false,
      builder: (_) => RecentVaultPicker(
        vaults: [for (final item in model.recent) (id: item.id, name: item.name)],
        failed: model.recentError != null,
        allowOpen: true,
        allowCreate: widget.canCreate,
        allowForget: true,
      ),
    );
    if (!mounted || !identical(access, model.workspace) || choice == null) return;
    if (choice.chooseFile) {
      await commands.invoke(AppCommand.open);
    } else if (choice.create) {
      await commands.invoke(AppCommand.newVault);
    } else if (choice.retry) {
      await model.loadRecent();
      if (mounted && identical(access, model.workspace)) {
        await commands.invoke(AppCommand.openRecent);
      }
    } else if (choice.id case final id?) {
      await commands.invokeArgument(
        choice.forget ? forgetRecentVaultCommand : selectRecentVaultCommand,
        id,
      );
    }
  }

  Widget accessPage() => VaultAccessPage(
    state: VaultAccessState(
      hasRecords: model.recent.isNotEmpty,
      hasSelection: model.name != null,
      loading: restoring,
      recordsUnavailable: model.recentError != null,
    ),
    busy: model.busy,
    onOpen: commands.callback(AppCommand.open),
    showCreate: widget.canCreate,
    onCreate: commands.callback(AppCommand.newVault),
    onRetry: model.busy ? null : model.loadRecent,
    onUnlock: model.busy || model.name == null ? null : submit,
    passwordFeedback: validation,
    feedback: validation == null && model.error != null
        ? KNotice(model.error!, kind: KNoticeKind.error)
        : null,
    selector: VaultSwitchMenu(
      name: model.name ?? model.recent.firstOrNull?.name ?? '密码库',
      enabled: !model.busy,
      canSwitch: true,
      canClose: false,
      canCreate: widget.canCreate,
      showCreate: widget.canCreate,
      recent: model.recent,
      onOpenRecent: (id) => unawaited(
        commands.invokeArgument(selectRecentVaultCommand, id),
      ),
      onForgetRecent: (id) => unawaited(
        commands.invokeArgument(forgetRecentVaultCommand, id),
      ),
      onSelected: (action) => unawaited(commands.invoke(switch (action) {
        VaultMenuAction.switchVault => AppCommand.open,
        VaultMenuAction.createVault => AppCommand.newVault,
        VaultMenuAction.closeVault => AppCommand.closeVault,
      })),
    ),
    passwordField: Semantics(
      label: '主密码',
      child: KTextInput(
        textAlignVertical: TextAlignVertical.center,
        controller: password,
        enabled: !model.busy && model.name != null,
        obscureText: obscure,
        autocorrect: false,
        enableSuggestions: false,
        enableIMEPersonalizedLearning: false,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) {
          if (!creating && !model.busy) submit();
        },
        onChanged: (_) {
          if (validation != null) setState(() => validation = null);
        },
        decoration: InputDecoration(
          suffixIcon: KIconButton(
            tooltip: obscure ? '显示主密码' : '隐藏主密码',
            onPressed: model.busy ? null : () => setState(() => obscure = !obscure),
            icon: Icon(
              obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined,
            ),
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final d = entryDesign(context);
    final welcome = !creating && model.name == null;
    final theme = model.unlocked
        ? KeepluneTheme.workspace(context)
        : d.theme();
    return Theme(
      data: theme,
      child: PopScope(
        canPop: !creating && !model.busy,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) back();
        },
        child: AdaptivePageSurface(
          color: theme.colorScheme.surface,
          child: Column(
            children: [
              if (!welcome && creating)
                Row(
                  children: [
                    KIconButton(
                      tooltip: creating ? '取消' : '切换密码库',
                      onPressed: model.busy ? null : creating ? back : switchVault,
                      icon: Icon(creating ? Icons.arrow_back : Icons.folder_open),
                    ),
                    const Spacer(),
                    if (model.unlocked)
                      KIconButton(
                        tooltip: '锁定',
                        onPressed: model.lock,
                        icon: const Icon(Icons.lock_outline),
                      ),
                  ],
                ),
              Expanded(
                child: !creating && !model.unlocked
                    ? accessPage()
                    : !creating && model.unlocked
                    ? NavigatorPopHandler(
                        onPopWithResult: (_) => workspaceNavigator.currentState?.maybePop(),
                        child: Navigator(key: workspaceNavigator, onGenerateRoute: (_) => MaterialPageRoute<void>(
                          builder: (_) => ProviderScope(
                            overrides: [
                              windowNavigationProvider.overrideWith(
                                WindowNavigationController.new,
                              ),
                            ],
                            child: VaultWorkspacePage(
                              access: model.workspace!,
                              name: vaultDisplayName(model.name ?? '密码库'),
                              windowCommands: commands,
                            ),
                          ),
                        )),
                      )
                    : LayoutBuilder(
                        builder: (context, bounds) => SingleChildScrollView(
                          padding: const EdgeInsets.all(24),
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              minHeight: (bounds.maxHeight - 48).clamp(
                                0,
                                double.infinity,
                              ),
                            ),
                            child: Center(
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 360,
                                ),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Center(
                                      child: Image.asset(
                                        'branding/keeplune-mark.png',
                                        width: 64,
                                        height: 64,
                                      ),
                                    ),
                                    const SizedBox(height: 24),
                                    Text(
                                      '新建密码库',
                                      textAlign: TextAlign.center,
                                      style: d.typography.pageTitle,
                                    ),
                                    const SizedBox(height: 12),
                                    const SizedBox(height: 24),
                                    if (creating) ...[
                                      const EntryFieldLabel('密码库名称'),
                                      KTextInput(
                                        style: d.typography.body,
                                        textAlignVertical:
                                            TextAlignVertical.center,
                                        controller: title,
                                        enabled: !model.busy,
                                        decoration: const InputDecoration(),
                                      ),
                                      const SizedBox(height: 16),
                                    ],
                                    const EntryFieldLabel('主密码'),
                                    KTextInput(
                                      style: d.typography.body,
                                      textAlignVertical:
                                          TextAlignVertical.center,
                                      controller: password,
                                      enabled: !model.busy,
                                      obscureText: obscure,
                                      autocorrect: false,
                                      enableSuggestions: false,
                                      enableIMEPersonalizedLearning: false,
                                      onSubmitted: (_) {
                                        if (!creating && !model.busy) submit();
                                      },
                                      decoration: InputDecoration(
                                        suffixIcon: KIconButton(
                                          tooltip: obscure ? '显示主密码' : '隐藏主密码',
                                          onPressed: () => setState(
                                            () => obscure = !obscure,
                                          ),
                                          icon: Icon(
                                            obscure
                                                ? Icons.visibility_outlined
                                                : Icons.visibility_off_outlined,
                                          ),
                                        ),
                                      ),
                                    ),
                                    if (creating) ...[
                                      const SizedBox(height: 16),
                                      const EntryFieldLabel('确认主密码'),
                                      KTextInput(
                                        style: d.typography.body,
                                        textAlignVertical:
                                            TextAlignVertical.center,
                                        controller: confirmation,
                                        enabled: !model.busy,
                                        obscureText: obscure,
                                        autocorrect: false,
                                        enableSuggestions: false,
                                        enableIMEPersonalizedLearning: false,
                                        decoration: const InputDecoration(),
                                      ),
                                    ],
                                    if (validation ?? model.error
                                        case final String error)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 12),
                                        child: Text(
                                          error,
                                          style: d.typography.body.copyWith(
                                            color: d.theme().colorScheme.error,
                                          ),
                                        ),
                                      ),
                                    if (creating) ...[
                                      const SizedBox(height: 12),
                                      Text(
                                        '主密码无法找回，请妥善保管。',
                                        style: d.typography.caption.copyWith(
                                          color: d.secondary,
                                        ),
                                      ),
                                    ],
                                    const SizedBox(height: 24),
                                    KButton(
                                      '创建',
                                      busy: model.busy,
                                      kind: KButtonKind.primary,
                                      onPressed: model.busy ? null : submit,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
