import '../entry_theme.dart';

import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import '../adaptive_page_surface.dart';
import '../welcome_page.dart';
import 'document_vaults.dart';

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
  String? validation;
  @override
  void initState() {
    super.initState();
    model.addListener(changed);
    model.loadRecent();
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
    } else {
      model.close();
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
        canPop: welcome && !model.busy,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) back();
        },
        child: AdaptivePageSurface(
          color: d.surface,
          child: Column(
            children: [
              if (!welcome)
                Row(
                  children: [
                    IconButton(
                      tooltip: creating ? '取消' : '关闭密码库',
                      onPressed: model.busy ? null : back,
                      icon: const Icon(Icons.arrow_back),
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
                child: welcome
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
                              model.name!,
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
                                      Text(
                                        model.name!,
                                        textAlign: TextAlign.center,
                                        style: d.typography.body.copyWith(
                                          color: d.secondary,
                                        ),
                                      ),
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
