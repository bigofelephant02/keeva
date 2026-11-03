import '../entry_theme.dart';

import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import '../adaptive_page_surface.dart';
import '../welcome_page.dart';
import 'document_vaults.dart';

String vaultDisplayName(String value) {
  final label = value.replaceFirst(RegExp(r'\.kdbx$', caseSensitive: false), '');
  return label.isEmpty ? '密码库' : label;
}

/// Shared entry presentation. The injected use case owns all work and state.
class VaultEntryPage extends StatefulWidget {
  const VaultEntryPage({super.key, required this.createUseCase});
  final VaultEntryUseCase Function() createUseCase;
  @override
  State<VaultEntryPage> createState() => _VaultEntryPageState();
}

class _VaultEntryPageState extends State<VaultEntryPage>
    with WidgetsBindingObserver {
  late final VaultEntryUseCase model = widget.createUseCase();
  final title = TextEditingController(text: '我的密码库');
  final password = TextEditingController();
  final confirmation = TextEditingController();
  bool creating = false, obscure = true, authenticating = false;
  bool restoring = true;
  String? validation;
  @override
  void initState() {
    super.initState();
    model.addListener(changed);
    model.loadRecent().whenComplete(() {
      if (mounted) setState(() => restoring = false);
    });
    WidgetsBinding.instance.addObserver(this);
  }

  void changed() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused &&
        (model.unlocked || authenticating)) {
      model.lock();
      password.clear();
      confirmation.clear();
    }
  }

  @override
  void dispose() {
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
    final choice = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (sheet) => EntryTheme(child: SingleChildScrollView(
        child: Padding(padding: const EdgeInsets.all(20), child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('切换密码库', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 16),
            for (final record in model.recent)
              ListTile(
                leading: Icon(record.name == model.name ? Icons.check : Icons.folder_outlined),
                title: Text(vaultDisplayName(record.name)),
                onTap: () => Navigator.pop(sheet, 'recent:${record.id}'),
                trailing: IconButton(tooltip: '移除记录', icon: const Icon(Icons.close, size: 18),
                  onPressed: () => Navigator.pop(sheet, 'forget:${record.id}')),
              ),
            const Divider(),
            ListTile(leading: const Icon(Icons.folder_open), title: const Text('打开其他密码库…'),
              onTap: () => Navigator.pop(sheet, 'open')),
            ListTile(leading: const Icon(Icons.add), title: const Text('新建密码库…'),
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
    return Theme(
      data: d.theme(),
      child: PopScope(
        canPop: !creating && !model.busy,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) back();
        },
        child: AdaptivePageSurface(
          color: d.surface,
          child: Column(
            children: [
              if (!welcome && (creating || model.unlocked))
                Row(
                  children: [
                    IconButton(
                      tooltip: creating ? '取消' : '切换密码库',
                      onPressed: model.busy ? null : creating ? back : switchVault,
                      icon: Icon(creating ? Icons.arrow_back : Icons.folder_open),
                    ),
                    const Spacer(),
                    if (model.unlocked)
                      IconButton(
                        tooltip: '锁定',
                        onPressed: model.lock,
                        icon: const Icon(Icons.lock_outline),
                      ),
                  ],
                ),
              Expanded(
                child: restoring
                    ? const Center(child: CircularProgressIndicator())
                    : model.name == null && model.recentError != null
                    ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('无法读取密码库记录，请重试。', style: d.typography.body),
                          const SizedBox(height: 16),
                          KButton('重试', onPressed: model.busy ? null : model.loadRecent),
                        ],
                      )))
                    : welcome
                    ? Stack(
                        children: [
                          WelcomePage(
                            recent: model.recent,
                            recentError: model.recentError,
                            onRetryRecent: model.loadRecent,
                            onOpenRecent: model.busy
                                ? null
                                : (id) => model.openRecent(id),
                            onForgetRecent: model.busy
                                ? null
                                : model.forgetRecent,
                            onOpen: model.busy ? null : () => model.open(),
                            onCreate: model.busy
                                ? null
                                : () => setState(() {
                                    creating = true;
                                    validation = null;
                                  }),
                          ),
                          if (model.error != null)
                            Align(
                              alignment: Alignment.bottomCenter,
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: Text(
                                  model.error!,
                                  style: d.typography.body.copyWith(
                                    color: d.theme().colorScheme.error,
                                  ),
                                ),
                              ),
                            ),
                          if (model.busy)
                            const Center(child: CircularProgressIndicator()),
                        ],
                      )
                    : model.unlocked
                    ? Column(
                        children: [
                          Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              vaultDisplayName(model.name!),
                              style: d.typography.pageTitle,
                            ),
                          ),
                          Text(
                            '只读',
                            style: d.typography.body.copyWith(
                              color: d.secondary,
                            ),
                          ),
                          Expanded(
                            child: model.entries.isEmpty
                                ? Center(
                                    child: Text(
                                      '暂无条目',
                                      style: d.typography.body.copyWith(
                                        color: d.secondary,
                                      ),
                                    ),
                                  )
                                : ListView.builder(
                                    itemCount: model.entries.length,
                                    itemBuilder: (_, i) => ListTile(
                                      leading: const Icon(Icons.key_outlined),
                                      title: Text(
                                        model.entries[i].title,
                                        style: d.typography.body,
                                      ),
                                    ),
                                  ),
                          ),
                        ],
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
                                      creating ? '新建密码库' : '解锁密码库',
                                      textAlign: TextAlign.center,
                                      style: d.typography.pageTitle,
                                    ),
                                    const SizedBox(height: 12),
                                    if (!creating)
                                      Center(child: ConstrainedBox(
                                        constraints: const BoxConstraints(maxWidth: 256),
                                        child: IntrinsicWidth(child: TextButton(
                                          onPressed: model.busy ? null : switchVault,
                                          style: TextButton.styleFrom(
                                            foregroundColor: d.secondary,
                                            disabledForegroundColor: d.disabled,
                                            textStyle: d.typography.control,
                                            alignment: Alignment.center,
                                            minimumSize: Size(64, d.metrics.target),
                                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                          ),
                                          child: Row(mainAxisSize: MainAxisSize.min,
                                            mainAxisAlignment: MainAxisAlignment.center,
                                            children: [
                                              Flexible(child: Text(vaultDisplayName(model.name!),
                                                maxLines: 1, softWrap: false,
                                                textWidthBasis: TextWidthBasis.longestLine,
                                                overflow: TextOverflow.ellipsis)),
                                              const SizedBox(width: 6),
                                              const Icon(Icons.expand_more, size: 18),
                                            ],
                                          ),
                                        )),
                                      )),
                                    const SizedBox(height: 24),
                                    if (creating) ...[
                                      const EntryFieldLabel('密码库名称'),
                                      TextField(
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
                                    TextField(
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
                                        suffixIcon: IconButton(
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
                                      TextField(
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
                                      creating ? '创建' : '解锁',
                                      busy: model.busy,
                                      kind: KButtonKind.primary,
                                      onPressed: model.busy ? null : submit,
                                    ),
                                    if (!creating) ...[
                                      const SizedBox(height: 12),
                                      KButton(
                                        '切换密码库',
                                        onPressed: model.busy
                                            ? null
                                            : () {
                                                password.clear();
                                                model.open();
                                              },
                                      ),
                                    ],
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
