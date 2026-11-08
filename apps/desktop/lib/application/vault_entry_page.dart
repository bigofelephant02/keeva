import 'dart:async';

import 'vault_workspace_page.dart';
import '../entry_theme.dart';
import '../keelune_theme.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import '../adaptive_page_surface.dart';
import '../vault_switch_menu.dart';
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
  bool creating = false, obscure = true, authenticating = false;
  bool restoring = true;
  String? validation;
  StreamSubscription<Object?>? systemLockSubscription;
  @override
  void initState() {
    super.initState();
    model.addListener(changed);
    systemLockSubscription = widget.systemLockEvents?.listen(
      (_) => revokeForSystemEvent(),
      onError: (Object _) {},
    );
    model.loadRecent().whenComplete(() {
      if (mounted) setState(() => restoring = false);
    });
    WidgetsBinding.instance.addObserver(this);
  }

  void changed() {
    if (mounted) setState(() {});
  }

  void revokeForSystemEvent() {
    if (!mounted) return;
    if (model.unlocked || authenticating) model.lock();
    password.clear();
    confirmation.clear();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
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
      authenticating = true;
      await model.unlock(password.text);
      authenticating = false;
      if (mounted && model.unlocked) password.clear();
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

  Future<void> switchVault() async {
    if (model.busy) return;
    final d = entryDesign(context);
    final choice = await showKSheet<String>(
      context: context,
      useSafeArea: true,
      backgroundColor: d.elevated,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      isScrollControlled: true,
      builder: (sheet) => EntryTheme(child: SingleChildScrollView(
        child: Padding(padding: const EdgeInsets.all(20), child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('密码库', style: d.typography.section),
            const SizedBox(height: 16),
            for (final record in model.recent)
              KItem(
                leading: Icon(record.name == model.name ? Icons.check : Icons.folder_outlined),
                title: Text(vaultDisplayName(record.name), maxLines: 1, overflow: TextOverflow.ellipsis, style: d.typography.body),
                onTap: () => Navigator.pop(sheet, 'recent:${record.id}'),
                trailing: KIconButton(tooltip: '移除记录', icon: const Icon(Icons.close, size: 18),
                  onPressed: () => Navigator.pop(sheet, 'forget:${record.id}')),
              ),
            const Divider(),
            KItem(leading: const Icon(Icons.folder_open), title: Text('打开其他密码库…', style: d.typography.body),
              onTap: () => Navigator.pop(sheet, 'open')),
            if (widget.canCreate)
              KItem(leading: const Icon(Icons.add), title: Text('新建密码库…', style: d.typography.body),
                onTap: () => Navigator.pop(sheet, 'create')),
          ],
        )),
      )),
    );
    if (!mounted || choice == null) return;
    password.clear(); confirmation.clear();
    setState(() => validation = null);
    if (choice == 'create') {
      setState(() => creating = true);
    } else if (choice == 'open') {
      await model.open();
    } else if (choice.startsWith('recent:')) {
      await model.openRecent(choice.substring(7));
    } else if (choice.startsWith('forget:')) {
      await model.forgetRecent(choice.substring(7));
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
    onOpen: model.busy ? null : () => model.open(),
    showCreate: widget.canCreate,
    onCreate: model.busy
        ? null
        : () => setState(() {
            creating = true;
            validation = null;
          }),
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
      onOpenRecent: (id) {
        back();
        model.openRecent(id);
      },
      onForgetRecent: model.forgetRecent,
      onSelected: (action) {
        back();
        switch (action) {
          case VaultMenuAction.switchVault:
            model.open();
          case VaultMenuAction.createVault:
            setState(() => creating = true);
          case VaultMenuAction.closeVault:
            model.close();
        }
      },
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
    final d = KDesign(
      profile: switch (Theme.of(context).platform) {
        TargetPlatform.android => KProfile.android,
        TargetPlatform.iOS => KProfile.ios,
        _ => KProfile.desktop,
      },
      brightness: Theme.of(context).brightness,
    );
    final welcome = !creating && model.name == null;
    final theme = model.unlocked ? KeepluneTheme.workspace(context) : d.theme();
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
                              onSwitch: switchVault,
                              onLock: model.lock,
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
