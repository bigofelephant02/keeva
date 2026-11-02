import 'dart:async';

import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

class SamplePages extends StatefulWidget {
  const SamplePages({super.key});
  @override
  State<SamplePages> createState() => _SamplePagesState();
}

class _SamplePagesState extends State<SamplePages> {
  final master = TextEditingController();
  final title = TextEditingController(text: 'Northwind');
  final username = TextEditingController(text: 'design@example.invalid');
  final password = TextEditingController(text: 'demo-password');
  final website = TextEditingController(
    text: 'https://northwind.example.invalid',
  );
  final notes = TextEditingController(text: '团队共享服务账号。');
  int page = 1, unlockScenario = 0;
  bool masterVisible = false,
      passwordVisible = false,
      unlockError = false,
      favorite = false,
      showList = true;
  String? copied;
  Timer? copyTimer;
  List<String> saved = [
    'Northwind',
    'design@example.invalid',
    'demo-password',
    'https://northwind.example.invalid',
    '团队共享服务账号。',
  ];
  late final records = <List<String>>[
    saved,
    ['家庭网络', 'home', 'sample-network-only', '', '客厅路由器。'],
    [
      '工作邮箱',
      'work@example.invalid',
      'sample-mail-only',
      'https://mail.example.invalid',
      '',
    ],
  ];
  final favorites = <int>{0};
  int selectedEntry = 0;
  bool onlyFavorites = false;
  String query = '';
  IconData entryIcon(int index) => switch (index) {
    1 => Icons.wifi_outlined,
    2 => Icons.mail_outline,
    _ => Icons.language_outlined,
  };
  void selectEntry(int index) => setState(() {
    selectedEntry = index;
    saved = records[index];
    for (var i = 0; i < editors.length; i++) editors[i].text = saved[i];
    favorite = favorites.contains(index);
    passwordVisible = false;
    copied = null;
    showList = false;
  });

  List<TextEditingController> get editors => [
    title,
    username,
    password,
    website,
    notes,
  ];

  @override
  void dispose() {
    copyTimer?.cancel();
    for (final controller in [master, ...editors]) {
      controller.clear();
      controller.dispose();
    }
    super.dispose();
  }

  void copy(String name) {
    copyTimer?.cancel();
    setState(() => copied = name);
    copyTimer = Timer(KMotion.copied, () {
      if (mounted) setState(() => copied = null);
    });
  }

  Future<void> cancelEdit() async {
    final changed = editors.asMap().entries.any(
      (e) => e.value.text != saved[e.key],
    );
    if (changed) {
      final discard = await showDialog<bool>(
        context: context,
        useRootNavigator: false,
        barrierDismissible: false,
        builder: (_) => const KConfirmDialog(
          title: '放弃未保存的修改？',
          message: '这次编辑尚未保存。',
          confirmLabel: '放弃修改',
          danger: true,
        ),
      );
      if (!mounted || discard != true) return;
    }
    for (final entry in editors.asMap().entries) {
      entry.value.text = saved[entry.key];
    }
    setState(() {
      page = 1;
      passwordVisible = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final d = KDesign.of(context);
    return Scaffold(
      backgroundColor: d.surface,
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: switch (page) {
          0 => unlock(context),
          1 => detail(context),
          _ => editor(context),
        },
      ),
    );
  }

  Widget unlock(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => SingleChildScrollView(
      padding: const EdgeInsets.all(KSpace.xl),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: (constraints.maxHeight - 48).clamp(0, double.infinity),
        ),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: KLayout.authMax),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Center(
                  child: Image.asset(
                    'assets/keeplune-mark.png',
                    width: 72,
                    height: 72,
                  ),
                ),
                const SizedBox(height: 24),
                Text(
                  '解锁密码库',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 8),
                Text(
                  '个人密码库',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: KSpace.sectionGap),
                if (unlockScenario == 2) ...[
                  const KNotice('文件访问已失效，请重新选择密码库。', kind: KNoticeKind.error),
                  const SizedBox(height: 16),
                  KButton(
                    '重新选择密码库',
                    kind: KButtonKind.primary,
                    onPressed: () => setState(() {
                      unlockScenario = 1;
                      unlockError = false;
                    }),
                  ),
                ] else ...[
                  KField(
                    label: '主密码',
                    controller: master,
                    obscure: !masterVisible,
                    error: unlockError ? '无法解锁，请检查主密码。' : null,
                    help: unlockError ? null : ' ',
                    inputAction: TextInputAction.done,
                    onChanged: (_) {
                      if (unlockError) setState(() => unlockError = false);
                    },
                    onSubmitted: (_) => unlockAction(),
                    trailing: KIconAction(
                      icon: masterVisible
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      label: masterVisible ? '隐藏密码' : '显示密码',
                      onPressed: () =>
                          setState(() => masterVisible = !masterVisible),
                    ),
                  ),
                  const SizedBox(height: 16),
                  KButton(
                    '解锁',
                    kind: KButtonKind.primary,
                    onPressed: unlockAction,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );

  void unlockAction() => setState(() {
    if (unlockScenario == 1) {
      unlockError = true;
    } else {
      page = 1;
      master.clear();
    }
  });

  Widget sampleList(BuildContext context) {
    final visible = records.asMap().entries.where(
      (entry) =>
          (!onlyFavorites || favorites.contains(entry.key)) &&
          '${entry.value[0]} ${entry.value[1]}'.toLowerCase().contains(
            query.toLowerCase(),
          ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.all(KSpace.lg),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  onlyFavorites ? '收藏' : '所有条目',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              KIconAction(
                icon: onlyFavorites ? Icons.star : Icons.star_outline,
                label: onlyFavorites ? '显示所有条目' : '只看收藏',
                selected: onlyFavorites,
                onPressed: () => setState(() => onlyFavorites = !onlyFavorites),
              ),
              KIconAction(
                icon: Icons.lock_outline,
                label: '锁定',
                onPressed: () => setState(() {
                  page = 0;
                  master.clear();
                }),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: TextFormField(
            initialValue: query,
            decoration: const InputDecoration(
              hintText: '搜索',
              prefixIcon: Icon(Icons.search, size: 18),
            ),
            onChanged: (value) => setState(() => query = value),
          ),
        ),
        const Divider(),
        Expanded(
          child: visible.isEmpty
              ? Center(
                  child: Text(
                    '没有匹配条目',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(8),
                  children: [
                    for (final entry in visible)
                      KListRow(
                        icon: entryIcon(entry.key),
                        title: entry.value[0],
                        subtitle: entry.value[1],
                        selected: selectedEntry == entry.key,
                        onTap: () => selectEntry(entry.key),
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget detail(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final d = KDesign.of(context);
      if (showList && constraints.maxWidth < KLayout.medium)
        return sampleList(context);
      return Row(
        children: [
          if (constraints.maxWidth >= KLayout.expanded) ...[
            SizedBox(
              width: KLayout.sidebar,
              child: ColoredBox(
                color: d.navigation,
                child: ListView(
                  padding: const EdgeInsets.all(KSpace.md),
                  children: [
                    Text(
                      '个人密码库',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 20),
                    KListRow(
                      title: '所有条目',
                      icon: Icons.grid_view_outlined,
                      selected: !onlyFavorites,
                      onTap: () => setState(() => onlyFavorites = false),
                    ),
                    KListRow(
                      title: '收藏',
                      icon: Icons.star_outline,
                      selected: onlyFavorites,
                      onTap: () => setState(() => onlyFavorites = true),
                    ),
                  ],
                ),
              ),
            ),
            const VerticalDivider(width: 1),
          ],
          if (constraints.maxWidth >= KLayout.medium) ...[
            SizedBox(width: KLayout.entryList, child: sampleList(context)),
            const VerticalDivider(width: 1),
          ],
          Expanded(
            child: ListView(
              padding: EdgeInsets.all(KDesign.of(context).metrics.pageInset),
              children: [
                if (constraints.maxWidth < KLayout.medium)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: KButton(
                      '所有条目',
                      icon: d.profile == KProfile.ios
                          ? Icons.chevron_left
                          : Icons.arrow_back,
                      kind: KButtonKind.quiet,
                      onPressed: () => setState(() => showList = true),
                    ),
                  ),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 12,
                  runSpacing: 12,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 48,
                          height: 48,
                          decoration: ShapeDecoration(
                            color: d.secondaryContainer,
                            shape: RoundedSuperellipseBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          child: Icon(
                            entryIcon(selectedEntry),
                            color: d.onSecondaryContainer,
                            size: 24,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Flexible(
                          child: Text(
                            saved.first,
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                        ),
                      ],
                    ),
                    Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        KIconAction(
                          icon: favorites.contains(selectedEntry)
                              ? Icons.star
                              : Icons.star_outline,
                          label: favorites.contains(selectedEntry)
                              ? '取消收藏'
                              : '收藏',
                          selected: favorites.contains(selectedEntry),
                          onPressed: () => setState(() {
                            favorite = !favorites.contains(selectedEntry);
                            if (favorite) {
                              favorites.add(selectedEntry);
                            } else {
                              favorites.remove(selectedEntry);
                            }
                          }),
                        ),
                        KButton(
                          '编辑',
                          kind: KButtonKind.tonal,
                          icon: Icons.edit_outlined,
                          onPressed: () => setState(() => page = 2),
                        ),
                      ],
                    ),
                  ],
                ),

                const SizedBox(height: KSpace.sectionGap),
                detailField(context, '用户名', saved[1]),
                detailField(
                  context,
                  '密码',
                  passwordVisible ? saved[2] : '••••••••••••',
                  sensitive: true,
                ),
                if (saved[3].isNotEmpty) detailField(context, '网址', saved[3]),
                const SizedBox(height: 8),
                if (saved[4].isNotEmpty) ...[
                  Text('备注', style: Theme.of(context).textTheme.bodySmall),
                  const SizedBox(height: 8),
                  SelectableText(saved[4]),
                ],
                const SizedBox(height: 24),
                const Divider(),
                const SizedBox(height: 12),
                Text(
                  '最近修改 · 今天 09:41',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ],
      );
    },
  );

  Widget detailField(
    BuildContext context,
    String label,
    String value, {
    bool sensitive = false,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 4),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: SelectableText(
                value,
                style: sensitive ? KDesign.of(context).typography.code : null,
              ),
            ),
            if (sensitive)
              KIconAction(
                icon: passwordVisible
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
                label: passwordVisible ? '隐藏密码' : '显示密码',
                onPressed: () =>
                    setState(() => passwordVisible = !passwordVisible),
              ),
            KIconAction(
              icon: copied == label ? Icons.check : Icons.copy_outlined,
              label: copied == label ? '已复制' : '复制$label',
              onPressed: () => copy(label),
            ),
          ],
        ),
      ],
    ),
  );

  Widget editorField(
    BuildContext context,
    String label,
    TextEditingController controller, {
    bool secret = false,
    int lines = 1,
    TextInputType? type,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: KSpace.fieldGap),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final horizontal =
            !KDesign.of(context).profile.touch &&
            constraints.maxWidth >= KLayout.inlineLabels;
        final field = KField(
          label: horizontal ? '' : label,
          controller: controller,
          lines: lines,
          obscure: secret && !passwordVisible,
          keyboardType: type,
          inputAction: lines == 1
              ? TextInputAction.next
              : TextInputAction.newline,
          trailing: secret
              ? KIconAction(
                  icon: passwordVisible
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  label: '显示或隐藏密码',
                  onPressed: () =>
                      setState(() => passwordVisible = !passwordVisible),
                )
              : null,
        );
        return horizontal
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: KLayout.labelWidth,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(label),
                    ),
                  ),
                  Expanded(child: field),
                ],
              )
            : field;
      },
    ),
  );

  Widget editor(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: KLayout.editorMax),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 12),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '编辑条目',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
          ),
          const Divider(),
          Expanded(
            child: ListView(
              padding: EdgeInsets.all(KDesign.of(context).metrics.pageInset),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: [
                editorField(context, '标题', title),
                Text('登录信息', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 16),
                editorField(
                  context,
                  '用户名',
                  username,
                  type: TextInputType.emailAddress,
                ),
                editorField(context, '密码', password, secret: true),
                editorField(context, '网址', website, type: TextInputType.url),
                const SizedBox(height: 8),
                editorField(context, '备注', notes, lines: 4),
              ],
            ),
          ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.all(KSpace.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    KButton('取消', onPressed: cancelEdit),
                    KButton(
                      '完成',
                      kind: KButtonKind.primary,
                      onPressed: () => setState(() {
                        saved = editors.map((e) => e.text).toList();
                        records[selectedEntry] = saved;
                        page = 1;
                        passwordVisible = false;
                      }),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
