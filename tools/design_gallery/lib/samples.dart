import 'dart:async';

import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'entry_category.dart';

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
  late final records = [
    (category: EntryCategory.login, fields: saved),
    (
      category: EntryCategory.network,
      fields: ['家庭网络', 'home', 'sample-network-only', '', '客厅路由器。'],
    ),
    (
      category: EntryCategory.mail,
      fields: [
        '工作邮箱',
        'work@example.invalid',
        'sample-mail-only',
        'https://mail.example.invalid',
        '',
      ],
    ),
  ];
  final favorites = <int>{0};
  int selectedEntry = 0;
  bool onlyFavorites = false;
  String query = '';
  void selectEntry(int index) => setState(() {
    selectedEntry = index;
    saved = records[index].fields;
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
      body: SafeArea(child: page == 0 ? unlock(context) : detail(context)),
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
          '${entry.value.fields[0]} ${entry.value.fields[1]}'.toLowerCase().contains(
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
                  style: KDesign.of(context).typography.workspaceHeading,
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
                      CategoryEntryRow(
                        category: entry.value.category,
                        title: entry.value.fields[0],
                        subtitle: entry.value.fields[1],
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
      final editing = page == 2;
      if (!editing && showList && constraints.maxWidth < KLayout.medium)
        return sampleList(context);
      return Row(
        children: [
          if (constraints.maxWidth >= KLayout.expanded) ...[
            SizedBox(
              width: KLayout.sidebar,
              child: ExcludeFocus(
                excluding: editing,
                child: IgnorePointer(
                  ignoring: editing,
                  child: Material(
                    color: d.navigation,
                    child: ListView(
                      padding: const EdgeInsets.all(KSpace.md),
                      children: [
                        Text(
                          '个人密码库',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 20),
                        KItem(
                          title: const Text('所有条目'),
                          titleTextStyle: d.typography.workspaceNavigation,
                          leading: const Icon(Icons.grid_view_outlined),
                          selected: !onlyFavorites,
                          selectedTileColor: d.navigationSelection,
                          selectedColor: d.onNavigationSelection,
                          onTap: () => setState(() => onlyFavorites = false),
                        ),
                        KItem(
                          title: const Text('收藏'),
                          titleTextStyle: d.typography.workspaceNavigation,
                          leading: const Icon(Icons.star_outline),
                          selected: onlyFavorites,
                          selectedTileColor: d.navigationSelection,
                          selectedColor: d.onNavigationSelection,
                          onTap: () => setState(() => onlyFavorites = true),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const VerticalDivider(width: 1),
          ],
          if (constraints.maxWidth >= KLayout.medium) ...[
            SizedBox(
              width: KLayout.entryList,
              child: ExcludeFocus(
                excluding: editing,
                child: IgnorePointer(
                  ignoring: editing,
                  child: sampleList(context),
                ),
              ),
            ),
            const VerticalDivider(width: 1),
          ],
          Expanded(
            child: detailContent(
              context,
              constraints.maxWidth < KLayout.medium,
            ),
          ),
        ],
      );
    },
  );

  Widget detailContent(BuildContext context, bool narrow) {
    final d = KDesign.of(context);
    final editing = page == 2;
    return KDetailPane(
      footer: editing
          ? Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: KDetailPane.contentInset,
                vertical: KSpace.md,
              ),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: KSpace.sm,
                runSpacing: KSpace.sm,
                children: [
                  KButton('取消', kind: KButtonKind.quiet, onPressed: cancelEdit),
                  KButton(
                    '保存',
                    kind: KButtonKind.primary,
                    onPressed: () => setState(() {
                      saved = editors
                          .map((controller) => controller.text)
                          .toList();
                      records[selectedEntry] = (
                        category: records[selectedEntry].category,
                        fields: saved,
                      );
                      page = 1;
                      passwordVisible = false;
                    }),
                  ),
                ],
              ),
            )
          : null,
      children: [
        if (narrow)
          Align(
            alignment: Alignment.centerLeft,
            child: KButton(
              '所有条目',
              icon: d.profile == KProfile.ios
                  ? Icons.chevron_left
                  : Icons.arrow_back,
              kind: KButtonKind.quiet,
              onPressed: editing ? null : () => setState(() => showList = true),
            ),
          ),
        KDetailHeader(
          title: saved.first,
          locationSegments: const ['个人密码库', '团队账号'],
          leading: records[selectedEntry].category.marker(d, size: 40),
          titleEditor: editing
              ? Semantics(
                  label: '标题',
                  child: KTextInput(
                    controller: title,
                    style: d.typography.workspaceEntryHeading,
                    decoration: KDetailHeader.titleDecoration(
                      context,
                      hint: '标题',
                    ),
                    textInputAction: TextInputAction.next,
                  ),
                )
              : null,
          primaryAction: editing
              ? null
              : KButton(
                  '编辑',
                  kind: KButtonKind.accentTonal,
                  icon: Icons.edit_outlined,
                  onPressed: () => setState(() {
                    page = 2;
                    passwordVisible = false;
                  }),
                ),
          actions: editing
              ? const SizedBox.shrink()
              : Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    KIconAction(
                      icon: favorites.contains(selectedEntry)
                          ? Icons.star
                          : Icons.star_outline,
                      label: favorites.contains(selectedEntry) ? '取消收藏' : '收藏',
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
                    KMenu<String>(
                      tooltip: '更多条目操作',
                      icon: const Icon(
                        Icons.more_horiz,
                        semanticLabel: '更多条目操作',
                      ),
                      onSelected: copy,
                      itemBuilder: (_) => const [
                        KMenuItem(value: '用户名', child: Text('复制用户名')),
                      ],
                    ),
                  ],
                ),
        ),
        const SizedBox(height: KSpace.xl),
        KDetailSection(
          '登录信息',
          children: editing
              ? [
                  editorField(
                    context,
                    '用户名',
                    username,
                    type: TextInputType.emailAddress,
                  ),
                  editorField(context, '密码', password, secret: true),
                  editorField(context, '网址', website, type: TextInputType.url),
                ]
              : [
                  detailField('用户名', saved[1]),
                  detailField(
                    '密码',
                    passwordVisible ? saved[2] : '••••••••',
                    sensitive: true,
                  ),
                  if (saved[3].isNotEmpty) detailField('网址', saved[3]),
                ],
        ),
        if (editing || saved[4].isNotEmpty)
          KDetailSection(
            '备注',
            children: [
              if (editing)
                editorField(context, '备注', notes, lines: 5, showLabel: false)
              else
                detailField('备注', saved[4], showLabel: false),
            ],
          ),
        if (!editing)
          Text(
            '最近修改 · 今天 09:41',
            style: d.typography.workspaceFieldLabel.copyWith(
              color: d.secondary,
            ),
          ),
      ],
    );
  }

  Widget detailField(
    String label,
    String value, {
    bool sensitive = false,
    bool showLabel = true,
  }) => KDetailField(
    label: showLabel ? label : null,
    value: SelectableText(value),
    monospace: sensitive,
    actions: [
      if (sensitive)
        KIconAction(
          icon: passwordVisible
              ? Icons.visibility_off_outlined
              : Icons.visibility_outlined,
          label: passwordVisible ? '隐藏密码' : '显示密码',
          onPressed: () => setState(() => passwordVisible = !passwordVisible),
        ),
      KIconAction(
        icon: copied == label ? Icons.check : Icons.copy_outlined,
        label: copied == label ? '已复制' : '复制$label',
        onPressed: () => copy(label),
      ),
    ],
  );

  Widget editorField(
    BuildContext context,
    String label,
    TextEditingController controller, {
    bool secret = false,
    bool showLabel = true,
    int lines = 1,
    TextInputType? type,
  }) => KDetailField(
    label: showLabel ? label : null,
    input: Semantics(
      label: label,
      child: KTextInput(
        controller: controller,
        minLines: lines == 1 ? 1 : 3,
        maxLines: lines,
        obscureText: secret && !passwordVisible,
        keyboardType: type,
        textInputAction: lines == 1
            ? TextInputAction.next
            : TextInputAction.newline,
        decoration: KEditorFields.decoration(context).copyWith(suffixIcon: secret
            ? KIconAction(
                icon: passwordVisible
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
                label: passwordVisible ? '隐藏密码' : '显示密码',
                onPressed: () =>
                    setState(() => passwordVisible = !passwordVisible),
              )
            : null),
      ),
    ),
  );
}
