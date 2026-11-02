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
  final notes = TextEditingController(text: '这是用于讨论设计的虚构条目，不连接密码库。');
  int page = 1, unlockScenario = 0;
  bool masterVisible = false,
      passwordVisible = false,
      unlockError = false,
      favorite = false,
      showList = false;
  String? copied;
  Timer? copyTimer;
  List<String> saved = [
    'Northwind',
    'design@example.invalid',
    'demo-password',
    'https://northwind.example.invalid',
    '这是用于讨论设计的虚构条目，不连接密码库。',
  ];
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
        child: Column(
          children: [
            Container(
              color: d.background,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('样板', style: Theme.of(context).textTheme.bodySmall),
                  for (final entry in const ['解锁', '详情', '编辑'].asMap().entries)
                    KButton(
                      entry.value,
                      kind: page == entry.key
                          ? KButtonKind.primary
                          : KButtonKind.quiet,
                      onPressed: () => setState(() {
                        page = entry.key;
                        showList = false;
                      }),
                    ),
                  if (page == 0)
                    DropdownButtonHideUnderline(
                      child: DropdownButton<int>(
                        value: unlockScenario,
                        isDense: true,
                        items: const [
                          DropdownMenuItem(value: 0, child: Text('正常情境')),
                          DropdownMenuItem(value: 1, child: Text('密码错误情境')),
                          DropdownMenuItem(value: 2, child: Text('文件失效情境')),
                        ],
                        onChanged: (v) => setState(() {
                          unlockScenario = v!;
                          unlockError = false;
                        }),
                      ),
                    ),
                ],
              ),
            ),
            const Divider(),
            Expanded(
              child: switch (page) {
                0 => unlock(context),
                1 => detail(context),
                _ => editor(context),
              },
            ),
          ],
        ),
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

  Widget sampleList(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.all(KSpace.lg),
        child: Text('所有条目', style: Theme.of(context).textTheme.titleMedium),
      ),
      const Divider(),
      Expanded(
        child: ListView(
          padding: const EdgeInsets.all(6),
          children: [
            for (final name in [saved.first, '家庭网络', '安全笔记', '旅行证件'])
              KListRow(
                title: name,
                subtitle: name == saved.first ? saved[1] : '个人密码库',
                selected: name == saved.first,
                onTap: () => setState(() => showList = false),
              ),
          ],
        ),
      ),
    ],
  );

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
                      selected: true,
                      onTap: () {},
                    ),
                    KListRow(
                      title: '收藏',
                      icon: Icons.star_outline,
                      onTap: () {},
                    ),
                    KListRow(title: '最近使用', icon: Icons.schedule, onTap: () {}),
                    const SizedBox(height: 20),
                    Text('分组', style: Theme.of(context).textTheme.bodySmall),
                    KListRow(
                      title: '个人',
                      icon: Icons.folder_outlined,
                      onTap: () {},
                    ),
                    KListRow(
                      title: '工作',
                      icon: Icons.folder_outlined,
                      onTap: () {},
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
                        Icon(Icons.key_outlined, color: d.accent),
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
                          icon: favorite ? Icons.star : Icons.star_outline,
                          label: favorite ? '取消收藏' : '收藏',
                          selected: favorite,
                          onPressed: () => setState(() => favorite = !favorite),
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
                const SizedBox(height: 8),
                Text('个人 / 登录账号', style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: KSpace.sectionGap),
                detailField(context, '用户名', saved[1]),
                detailField(
                  context,
                  '密码',
                  passwordVisible ? saved[2] : '••••••••••••',
                  sensitive: true,
                ),
                detailField(context, '网址', saved[3]),
                const SizedBox(height: 8),
                Text('备注', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                SelectableText(saved[4]),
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
        if (copied == label)
          Text('已复制', style: TextStyle(color: KDesign.of(context).accent)),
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
                Text('备注', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 16),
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
                      '保存',
                      kind: KButtonKind.primary,
                      onPressed: () => setState(() {
                        saved = editors.map((e) => e.text).toList();
                        page = 1;
                        passwordVisible = false;
                      }),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  '仅更新当前演示内容，不写入文件。',
                  style: Theme.of(context).textTheme.bodySmall,
                  textAlign: TextAlign.end,
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
