import 'dart:async';

import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

Widget block(
  BuildContext context,
  String title,
  Widget child, {
  String? description,
}) => Padding(
  padding: const EdgeInsets.only(bottom: KSpace.sectionGap),
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(title, style: Theme.of(context).textTheme.titleMedium),
      if (description != null)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            description,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      const SizedBox(height: 12),
      child,
    ],
  ),
);

class TokenCatalog extends StatelessWidget {
  const TokenCatalog({super.key, required this.sourcePicker});
  final Widget sourcePicker;
  String hex(Color color) =>
      '#${color.toARGB32().toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}';

  Widget feedbackColor(
    BuildContext context,
    String label,
    Color fill,
    Color ink,
  ) {
    final d = KDesign.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(KRadius.control),
      ),
      child: Text(
        '$label  ${hex(fill)} / ${hex(ink)}',
        style: d.typography.caption.copyWith(color: ink),
      ),
    );
  }

  Widget colorPair(
    BuildContext context,
    String label,
    String use,
    Color fill,
    Color ink,
    Color container,
    Color onContainer,
  ) {
    final d = KDesign.of(context);
    return SizedBox(
      width: 208,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(label, style: d.typography.section),
          Text(use, style: d.typography.caption.copyWith(color: d.secondary)),
          const SizedBox(height: 8),
          feedbackColor(context, '实色', fill, ink),
          const SizedBox(height: 4),
          feedbackColor(context, '容器', container, onContainer),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = KDesign.of(context);
    final groups = <String, Map<String, Color>>{
      '内容表面': {
        'background': d.background,
        'surface': d.surface,
        'navigation': d.navigation,
        'input': d.input,
        'elevated': d.elevated,
      },
      '文字与边界': {
        'text': d.text,
        'secondary': d.secondary,
        'placeholder': d.placeholder,
        'disabled': d.disabled,
        'border': d.border,
        'separator': d.separator,
      },
      '操作与状态': {
        'accent': d.accent,
        'actionFill': d.actionFill,
        'onAccent': d.onAccent,
        'focus': d.focus,
        'selection': d.selection,
        'inactiveSelection': d.inactiveSelection,
        'onSelection': d.onSelection,
        'navigationSelection': d.navigationSelection,
        'onNavigationSelection': d.onNavigationSelection,
        'primaryContainer': d.primaryContainer,
        'onPrimaryContainer': d.onPrimaryContainer,
        'secondaryContainer': d.secondaryContainer,
        'onSecondaryContainer': d.onSecondaryContainer,
      },
      '反馈与遮罩': {
        'danger': d.danger,
        'dangerContainer': d.dangerContainer,
        'onDangerContainer': d.onDangerContainer,
        'warning': d.warning,
        'warningContainer': d.warningContainer,
        'success': d.success,
        'successContainer': d.successContainer,
        'scrim': d.scrim,
        'shadow': d.shadow,
      },
    };
    return Material(
      color: d.surface,
      child: ListView(
        padding: EdgeInsets.all(d.metrics.pageInset),
        children: [
          sourcePicker,
          const SizedBox(height: 24),
          block(
            context,
            '强调色',
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                colorPair(
                  context,
                  d.sourceColor == null ? '石板蓝' : '主色',
                  '主要操作',
                  d.actionFill,
                  d.onAccent,
                  d.primaryContainer,
                  d.onPrimaryContainer,
                ),
                colorPair(
                  context,
                  d.sourceColor == null ? '青绿' : '辅助色',
                  '次要操作与筛选',
                  d.palette[KColorRole.secondaryAccent],
                  d.palette[KColorRole.onSecondaryAccent],
                  d.secondaryContainer,
                  d.onSecondaryContainer,
                ),
                colorPair(
                  context,
                  d.sourceColor == null ? '暖铜' : '对比色',
                  '局部分类与标记',
                  d.palette[KColorRole.tertiaryAccent],
                  d.palette[KColorRole.onTertiaryAccent],
                  d.palette[KColorRole.tertiaryContainer],
                  d.palette[KColorRole.onTertiaryContainer],
                ),
              ],
            ),
            description: d.sourceColor == null
                ? '石板蓝、青绿和暖铜分别定义深浅主题的实色、容器与前景。'
                : '由选中的图标源色生成。切换深浅主题可比较配对。',
          ),
          block(
            context,
            '反馈色',
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                feedbackColor(
                  context,
                  '成功',
                  d.successContainer,
                  d.onSuccessContainer,
                ),
                feedbackColor(
                  context,
                  '警告',
                  d.warningContainer,
                  d.onWarningContainer,
                ),
                feedbackColor(
                  context,
                  '错误',
                  d.dangerContainer,
                  d.onDangerContainer,
                ),
              ],
            ),
          ),
          block(
            context,
            '分类图标',
            Wrap(
              spacing: 24,
              runSpacing: 16,
              children: const [
                _CategoryIconPreview(
                  '密码库',
                  Icons.folder_rounded,
                  KIconTone.primary,
                ),
                _CategoryIconPreview(
                  '登录信息',
                  Icons.key_rounded,
                  KIconTone.secondary,
                ),
                _CategoryIconPreview(
                  '设置',
                  Icons.settings_rounded,
                  KIconTone.tertiary,
                ),
              ],
            ),
            description: '填充图形与配对实色用于分类入口；返回、搜索、复制等命令仍使用轻量图标。',
          ),
          for (final group in groups.entries)
            block(
              context,
              group.key,
              Wrap(
                spacing: 12,
                runSpacing: 16,
                children: [
                  for (final entry in group.value.entries)
                    SizedBox(
                      width: 140,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            height: 48,
                            decoration: BoxDecoration(
                              color: entry.value,
                              border: Border.all(color: d.separator),
                              borderRadius: BorderRadius.circular(
                                KRadius.control,
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(entry.key),
                          Text(
                            '#${entry.value.toARGB32().toRadixString(16).padLeft(8, '0').toUpperCase()}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          block(
            context,
            '交互状态',
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final item in <String, Color>{
                  '默认': d.surface,
                  '悬停': Color.alphaBlend(d.hoverOverlay(d.text), d.surface),
                  '按下': Color.alphaBlend(d.pressedOverlay(d.text), d.surface),
                  '选中': Color.alphaBlend(d.selection, d.surface),
                }.entries)
                  Container(
                    width: 100,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: item.value,
                      borderRadius: BorderRadius.circular(KRadius.control),
                      border: Border.all(color: d.separator),
                    ),
                    child: Text(item.key, textAlign: TextAlign.center),
                  ),
              ],
            ),
            description: '焦点使用独立2像素边框；错误保留就地文字说明；忙碌不等于禁用。可在「组件」查看实际交互。',
          ),
          block(
            context,
            '字体来源',
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  d.typography.apple
                      ? '当前预览：Apple系统字体'
                      : '当前预览：HarmonyOS Sans SC · 3500字版',
                ),
                const SizedBox(height: 8),
                const Text(
                  '非Apple平台使用HarmonyOS Sans Fonts（Regular / Medium）。未覆盖字符由系统回退。Copyright 2021 Huawei Device Co., Ltd.',
                ),
                const SizedBox(height: 8),
                KButton(
                  '字体许可',
                  kind: KButtonKind.quiet,
                  onPressed: () => showLicensePage(
                    context: context,
                    applicationName: 'Keeplune Design',
                  ),
                ),
              ],
            ),
          ),
          block(
            context,
            '字号与行盒',
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final entry in <String, TextStyle>{
                  '页面标题': d.typography.pageTitle,
                  '详情标题': d.typography.title,
                  '区块标题': d.typography.section,
                  '正文与输入': d.typography.body,
                  '按钮与标签': d.typography.control,
                  '辅助说明': d.typography.caption,
                }.entries)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      '${entry.key}：${entry.value.fontSize!.toInt()} / ${(entry.value.fontSize! * entry.value.height!).round()} · 字重 ${entry.value.fontWeight!.value}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
              ],
            ),
            description: '字号 / 行高（逻辑像素）。阅读文字与控件文字分开定义，切换预览平台可查看对应定义。',
          ),
          block(
            context,
            '文字层级',
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('解锁密码库', style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 12),
                Text(
                  'Northwind 账户',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 12),
                Text('登录信息', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                const Text('清楚、平静，专注当前任务。'),
                Text(
                  '最近修改 · 今天 09:41',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                SelectableText(
                  'Abc 012  O0Il · 示例内容',
                  style: d.typography.code,
                ),
              ],
            ),
          ),
          block(
            context,
            '间距尺度',
            Wrap(
              spacing: 20,
              runSpacing: 12,
              crossAxisAlignment: WrapCrossAlignment.end,
              children: [
                for (final n in KSpace.scale)
                  Column(
                    children: [
                      Container(width: n, height: 32, color: d.accent),
                      const SizedBox(height: 6),
                      Text('${n.toInt()}'),
                    ],
                  ),
              ],
            ),
          ),
          block(
            context,
            '形状与命中区域',
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '控件圆角 ${KRadius.control.toInt()} · 浮层 ${KRadius.popover.toInt()} · 对话框 ${KRadius.dialog.toInt()}',
                ),
                const SizedBox(height: 8),
                Text(
                  '${d.profile.label}：按钮/图标最小命中 ${d.profile.target.toInt()}，输入最小高 ${d.profile.fieldHeight.toInt()}，正文 ${d.profile.bodySize.toInt()}',
                ),
                const SizedBox(height: 8),
                const Text('桌面 34 / iOS 44 / Android 48。文字放大时允许内容增高，不能裁切。'),
              ],
            ),
          ),
          block(
            context,
            '间距语义',
            const Text(
              '标签到输入框6 · 按钮图文6 · 同组操作8 · 字段之间16 · 区块之间32。\n页面边距：桌面24、触摸20；图标槽位与文字行盒等高。',
            ),
          ),
          block(
            context,
            '层次与材质',
            const Text(
              '内容层无阴影；菜单使用浮层表面，必要对话框配遮罩。\n导航与内容靠表面和分隔区分，不给每个区块加卡片，也不在内容层堆叠玻璃效果。',
            ),
          ),
          block(
            context,
            '布局与动效',
            const Text(
              '单栏 → 双栏 → 三栏，参考断点 820 / 1120。\n侧边栏 236 · 列表 312 · 编辑器最大 720 · 解锁表单最大 360。\n控件反馈 120ms · 局部切换 180ms · 复制反馈约2秒；提示等待500ms。\n减少动效关闭控件过渡，状态仍立即可见。',
            ),
          ),
        ],
      ),
    );
  }
}

class _CategoryIconPreview extends StatelessWidget {
  const _CategoryIconPreview(this.label, this.icon, this.tone);

  final String label;
  final IconData icon;
  final KIconTone tone;

  @override
  Widget build(BuildContext context) {
    final d = KDesign.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        KCategoryIcon(icon: icon, tone: tone),
        const SizedBox(height: KSpace.sm),
        Text(label, style: d.typography.caption),
      ],
    );
  }
}

class ComponentCatalog extends StatefulWidget {
  const ComponentCatalog({super.key});
  @override
  State<ComponentCatalog> createState() => _ComponentCatalogState();
}

class _ComponentCatalogState extends State<ComponentCatalog> {
  final account = TextEditingController(text: 'design@example.invalid');
  final password = TextEditingController(text: 'demo-only');
  bool hidden = true,
      error = false,
      selected = true,
      favorite = false,
      saving = false;
  String menu = '尚未选择菜单动作';
  @override
  void dispose() {
    account.clear();
    account.dispose();
    password.clear();
    password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Material(
    color: KDesign.of(context).surface,
    child: ListView(
      padding: EdgeInsets.all(KDesign.of(context).metrics.pageInset),
      children: [
        block(
          context,
          '按钮',
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              KButton(
                '保存',
                kind: KButtonKind.primary,
                busy: saving,
                onPressed: () async {
                  setState(() => saving = true);
                  await Future<void>.delayed(
                    const Duration(milliseconds: 1500),
                  );
                  if (mounted) setState(() => saving = false);
                },
              ),
              KButton('取消', onPressed: () {}),
              KButton(
                '选择文件',
                kind: KButtonKind.quiet,
                icon: Icons.folder_open_outlined,
                onPressed: () {},
              ),
              const KButton('不可用'),
              const KButton('保存', kind: KButtonKind.primary, busy: true),
              KButton('永久删除', kind: KButtonKind.danger, onPressed: () {}),
            ],
          ),
          description: '可悬停、按下，或用 Tab 查看键盘焦点。加载时按钮保持原尺寸。',
        ),
        block(
          context,
          '对齐与文字长度',
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  KButton('保存', onPressed: () {}),
                  KButton('Save', onPressed: () {}),
                  KButton('保存 Save', icon: Icons.check, onPressed: () {}),
                  KButton(
                    '选择密码库文件',
                    icon: Icons.folder_open_outlined,
                    onPressed: () {},
                  ),
                ],
              ),
              const SizedBox(height: 12),
              KButton('解锁密码库', kind: KButtonKind.primary, onPressed: () {}),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(
                  width: 160,
                  child: KButton(
                    '选择另一个密码库文件',
                    icon: Icons.folder_open_outlined,
                    onPressed: () {},
                  ),
                ),
              ),
            ],
          ),
          description: '中英文、图文、铺满和长文字共用同一组件；可切换文字大小观察换行。',
        ),
        block(
          context,
          '图标按钮',
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              KIconAction(
                icon: favorite ? Icons.star : Icons.star_outline,
                label: '收藏',
                selected: favorite,
                onPressed: () => setState(() => favorite = !favorite),
              ),
              KIconAction(
                icon: Icons.edit_outlined,
                label: '编辑',
                onPressed: () {},
              ),
              KIconAction(
                icon: Icons.copy_outlined,
                label: '复制',
                onPressed: () {},
              ),
              const KIconAction(icon: Icons.lock_outline, label: '锁定（不可用）'),
            ],
          ),
        ),
        block(
          context,
          '固定标签输入框',
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              KField(
                label: '用户名',
                controller: account,
                keyboardType: TextInputType.emailAddress,
                inputAction: TextInputAction.next,
                error: error ? '请输入完整的邮箱地址。' : null,
                help: '这是虚构示例，请勿填写真实凭据。',
              ),
              const SizedBox(height: 16),
              KField(
                label: '密码',
                controller: password,
                obscure: hidden,
                trailing: KIconAction(
                  icon: hidden
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                  label: hidden ? '显示密码' : '隐藏密码',
                  onPressed: () => setState(() => hidden = !hidden),
                ),
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: KButton(
                  '切换字段错误',
                  onPressed: () => setState(() => error = !error),
                ),
              ),
              const SizedBox(height: 16),
              const KField(label: '不可编辑字段', hint: '当前不可用', enabled: false),
            ],
          ),
        ),
        block(
          context,
          '平整列表',
          ColoredBox(
            color: KDesign.of(context).surface,
            child: Column(
              children: [
                KListRow(
                  title: 'Northwind',
                  subtitle: 'design@example.invalid',
                  selected: selected,
                  onTap: () => setState(() => selected = true),
                ),
                const Divider(),
                KListRow(
                  title: '一个足够长的条目名称，用来观察中文换行与副标题的阅读层级',
                  subtitle: 'example.invalid · 工作 / 项目',
                  selected: !selected,
                  onTap: () => setState(() => selected = false),
                ),
              ],
            ),
          ),
        ),
        block(
          context,
          '上下文菜单',
          Row(
            children: [
              KMenu<String>(
                tooltip: '条目操作',
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(KRadius.popover),
                ),
                color: KDesign.of(context).surface,
                onSelected: (v) => setState(() => menu = '已选择：$v（仅演示）'),
                itemBuilder: (_) => [
                  for (final s in ['编辑', '复制条目', '移入回收站'])
                    KMenuItem(
                      value: s,
                      height: KDesign.of(context).profile.target,
                      child: Text(s),
                    ),
                ],
                icon: Icon(
                  Icons.more_horiz,
                  color: KDesign.of(context).secondary,
                ),
              ),
              Expanded(
                child: Text(menu, style: Theme.of(context).textTheme.bodySmall),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class FeedbackCatalog extends StatefulWidget {
  const FeedbackCatalog({super.key});
  @override
  State<FeedbackCatalog> createState() => _FeedbackCatalogState();
}

class _FeedbackCatalogState extends State<FeedbackCatalog> {
  Timer? timer;
  bool copied = false;
  String decision = '尚未确认操作';
  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  void copyFeedback() {
    timer?.cancel();
    setState(() => copied = true);
    timer = Timer(KMotion.copied, () {
      if (mounted) setState(() => copied = false);
    });
  }

  @override
  Widget build(BuildContext context) => Material(
    color: KDesign.of(context).surface,
    child: ListView(
      padding: EdgeInsets.all(KDesign.of(context).metrics.pageInset),
      children: [
        block(
          context,
          '复制：按钮附近轻反馈',
          Wrap(
            spacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              KButton(
                copied ? '已复制' : '复制',
                icon: copied ? Icons.check : Icons.copy_outlined,
                onPressed: copyFeedback,
              ),
              Text(
                '这里只演示反馈，不写剪贴板。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        block(
          context,
          '访问失效：就近给出下一步',
          KNotice(
            '文件访问已失效，请重新选择密码库。',
            kind: KNoticeKind.error,
            action: KButton(
              '重新选择密码库',
              onPressed: () =>
                  setState(() => decision = '此处产品将打开系统文件面板；工作台不访问文件。'),
            ),
          ),
        ),
        block(
          context,
          '保存失败：保留输入',
          KNotice(
            '暂时无法保存，修改仍保留。请检查磁盘后重试。',
            kind: KNoticeKind.error,
            action: KButton(
              '重试保存',
              onPressed: () => setState(() => decision = '演示重试入口，不执行写入。'),
            ),
          ),
        ),
        block(
          context,
          '说明与警告',
          const Column(
            children: [
              KNotice('大附件可能增加打开、保存和备份时间。', kind: KNoticeKind.info),
              SizedBox(height: 12),
              KNotice('更改历史上限可能永久删除较早版本。', kind: KNoticeKind.warning),
            ],
          ),
        ),
        block(
          context,
          '局部加载失败',
          SizedBox(
            height: 190,
            child: KContentState(
              title: '暂时无法加载条目',
              description: '密码库内容未被修改。',
              action: KButton(
                '重试加载',
                onPressed: () => setState(() => decision = '演示读取重试，不执行保存。'),
              ),
            ),
          ),
        ),
        block(
          context,
          '必要决策才使用对话框',
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              KButton(
                '预览永久删除确认',
                onPressed: () async {
                  final result = await showDialog<bool>(
                    context: context,
                    useRootNavigator: false,
                    barrierDismissible: false,
                    builder: (_) => const KConfirmDialog(
                      title: '永久删除这个版本？',
                      message: '此操作无法撤销。当前条目和其他历史版本不会被删除。',
                      confirmLabel: '永久删除',
                      danger: true,
                    ),
                  );
                  if (mounted)
                    setState(
                      () => decision = result == true
                          ? '已确认演示操作，没有删除任何数据。'
                          : '已取消。',
                    );
                },
              ),
              const SizedBox(height: 12),
              Text(decision, style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
      ],
    ),
  );
}

class MobileGuidance extends StatelessWidget {
  const MobileGuidance({super.key});
  @override
  Widget build(BuildContext context) => Material(
    color: KDesign.of(context).surface,
    child: ListView(
      padding: EdgeInsets.all(KDesign.of(context).metrics.pageInset),
      children: [
        block(
          context,
          '同一产品语言，面向触摸重新排布',
          const Text(
            '保留中性色、平整内容、固定标签、适度圆角和就地反馈。移动端不是把桌面缩小，也不另换整套Material视觉语言。',
          ),
        ),
        block(
          context,
          'iOS',
          const Text(
            '最小命中44；顺应系统返回与边缘手势；内容避开顶部遮挡和底部手势区。关键动作不得依赖悬停或右键。真实导航手势、系统安全输入和文件选择需后续原生运行确认。',
          ),
        ),
        block(
          context,
          'Android',
          const Text(
            '最小命中48；适配系统返回/预测返回、边到边布局与系统栏。不要把底部操作贴到手势区。真实系统返回、输入法和文件门户需后续原生运行确认。',
          ),
        ),
        block(
          context,
          '软键盘与文字放大',
          const Text(
            '原生窗口按真实可用尺寸排版，表单可滚动，保存操作保持可达。切换130%/160%文字，观察行高、标签、错误和按钮是否能自然增高。未来真机使用系统提供的安全区和键盘Insets，不使用固定占位值。',
          ),
        ),
        block(
          context,
          '平板与折叠屏',
          const Text(
            '直接调整窗口宽度，按实际内容区域增加列表与详情，而不是按操作系统决定栏数。真实折叠铰链、分屏、横屏及外接键盘仍属后续实现范围。',
          ),
        ),
        block(
          context,
          '设计与安全边界',
          const Text(
            '工作台没有Rust、密码库、Keychain、相机或后台剪贴板读取，也不保存表单输入。产品的敏感输入、自动锁定、剪贴板期限、认证和保存规则继续由既有安全边界负责。',
          ),
        ),
      ],
    ),
  );
}
