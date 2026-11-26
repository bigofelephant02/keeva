// Dashboard 布局（docs/design/reference/keelune-review.html#dashboard-view）。
// 只用合成数据；所有未接入 Rust 的入口禁用并标「未接入」。

import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import 'synthetic.dart';

const kUnwired = '未接入';

enum DashboardAccess { read, write }

/// 按钮是否处于未接入的禁用状态（供测试判断）。
bool isUnwired(Widget w) => switch (w) {
  IconButton(:final onPressed) => onPressed == null,
  ButtonStyleButton(:final onPressed) => onPressed == null,
  _ => false,
};

/// 禁用的入口，外层带 tooltip「未接入」。
Widget _unwired(Widget button) => Tooltip(message: kUnwired, child: button);

class DashboardPage extends StatefulWidget {
  const DashboardPage({
    super.key,
    required this.vault,
    this.access = DashboardAccess.write,
    this.initialEntry = 1,
    this.initialEditing = false,
  });
  final SyntheticVault vault;
  final DashboardAccess access;
  final int? initialEntry;
  final bool initialEditing;

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  late int? _active = widget.initialEntry;
  late bool _editing =
      widget.initialEditing && widget.access == DashboardAccess.write;

  SyntheticEntry? get _entry =>
      widget.vault.entries.where((e) => e.id == _active).firstOrNull;

  @override
  Widget build(BuildContext context) {
    final c = KeeluneTokens.of(context).colors;
    final entry = _entry;
    return Scaffold(
      backgroundColor: c.surface,
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 240,
            child: _Sidebar(vault: widget.vault, access: widget.access),
          ),
          VerticalDivider(width: 1, color: c.outline),
          SizedBox(
            width: 360,
            child: _EntryList(
              vault: widget.vault,
              active: _active,
              onSelect: (id) => setState(() {
                _active = id;
                _editing = false;
              }),
            ),
          ),
          VerticalDivider(width: 1, color: c.outline),
          Expanded(
            child: entry == null
                ? Center(
                    child: Text(
                      '选择条目查看详情',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  )
                : _editing
                ? _EntryEditor(
                    key: const Key('entry-editor'),
                    vault: widget.vault,
                    entry: entry,
                    onCancel: () => setState(() => _editing = false),
                  )
                : _EntryDetail(
                    key: const Key('entry-detail'),
                    vault: widget.vault,
                    entry: entry,
                    writable: widget.access == DashboardAccess.write,
                    onEdit: () => setState(() => _editing = true),
                  ),
          ),
        ],
      ),
    );
  }
}

// ---------- 共用小件 ----------

(Color, Color) _tone(KColors c, Tone t) => switch (t) {
  Tone.blue => (c.blueC, c.onBlueC),
  Tone.orange => (c.orangeC, c.onOrangeC),
  Tone.teal => (c.tealC, c.onTealC),
  Tone.rose => (c.roseC, c.onRoseC),
};

IconData _kindIcon(EntryKind k) => switch (k) {
  EntryKind.key => Icons.key_rounded,
  EntryKind.card => Icons.credit_card_rounded,
  EntryKind.note => Icons.description_rounded,
  EntryKind.wifi => Icons.wifi_rounded,
  EntryKind.terminal => Icons.terminal_rounded,
};

class _Badge extends StatelessWidget {
  const _Badge(this.entry, {required this.size});
  final SyntheticEntry entry;
  final double size;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = _tone(KeeluneTokens.of(context).colors, entry.tone);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(
          size > KIcon.entrySlot ? KRadius.medium : KRadius.small,
        ),
      ),
      child: Icon(_kindIcon(entry.kind), size: size * .6, color: fg),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot(this.icon, this.bg, this.fg, {this.size = 28});
  final IconData icon;
  final Color bg;
  final Color fg;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
    child: Icon(icon, size: KIcon.medium, color: fg),
  );
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.leading,
    required this.label,
    this.count,
    this.selected = false,
    this.onTap,
  });
  final Widget leading;
  final String label;
  final int? count;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = KeeluneTokens.of(context).colors;
    final text = Theme.of(context).textTheme;
    return Material(
      color: selected ? c.primaryContainer : Colors.transparent,
      borderRadius: BorderRadius.circular(KRadius.medium),
      child: InkWell(
        borderRadius: BorderRadius.circular(KRadius.medium),
        onTap: onTap,
        child: SizedBox(
          height: 48,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: KSpace.sm),
            child: Row(
              children: [
                leading,
                const SizedBox(width: KSpace.md),
                Expanded(
                  child: Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodyMedium?.copyWith(
                      color: selected ? c.primary : c.onSurface,
                    ),
                  ),
                ),
                if (count != null) Text('$count', style: text.bodySmall),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ---------- 侧栏 ----------

class _Sidebar extends StatelessWidget {
  const _Sidebar({required this.vault, required this.access});
  final SyntheticVault vault;
  final DashboardAccess access;

  @override
  Widget build(BuildContext context) {
    final c = KeeluneTokens.of(context).colors;
    final text = Theme.of(context).textTheme;
    final favorites = vault.entries.where((e) => e.favorite).length;
    return ColoredBox(
      key: const Key('dashboard-sidebar'),
      color: c.container,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: KSpace.lg,
          vertical: KSpace.xl,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 68,
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: c.primaryContainer,
                      borderRadius: BorderRadius.circular(KRadius.medium),
                    ),
                    child: Icon(
                      Icons.shield_moon_outlined,
                      color: c.onPrimaryContainer,
                    ),
                  ),
                  const SizedBox(width: KSpace.md),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          vault.name,
                          overflow: TextOverflow.ellipsis,
                          style: text.bodyMedium?.copyWith(
                            fontWeight: KType.medium,
                          ),
                        ),
                        if (access == DashboardAccess.read)
                          Text('只读', style: text.bodySmall),
                      ],
                    ),
                  ),
                  _unwired(
                    const IconButton(
                      key: Key('vault-info'),
                      onPressed: null,
                      icon: Icon(Icons.info_outline_rounded),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: KSpace.lg),
            _NavItem(
              leading: _Dot(Icons.inventory_2_outlined, c.blue, c.onPrimary),
              label: '全部',
              count: vault.entries.length,
              selected: true,
              onTap: () {},
            ),
            const SizedBox(height: KSpace.sm),
            _unwiredNav(
              _Dot(Icons.star_outline_rounded, c.rose, c.onPrimary),
              '收藏',
              count: favorites,
            ),
            const SizedBox(height: KSpace.sm),
            _unwiredNav(_Dot(Icons.sell_outlined, c.teal, c.onPrimary), '标签'),
            const SizedBox(height: KSpace.sm),
            _unwired(
              TextButton(
                key: const Key('vault-generator'),
                onPressed: null,
                style: TextButton.styleFrom(
                  minimumSize: const Size.fromHeight(44),
                  padding: const EdgeInsets.symmetric(horizontal: KSpace.sm),
                  alignment: Alignment.centerLeft,
                ),
                child: Row(
                  children: [
                    _Dot(Icons.password_rounded, c.tealC, c.onTealC),
                    const SizedBox(width: KSpace.md),
                    const Text('生成密码'),
                  ],
                ),
              ),
            ),
            const SizedBox(height: KSpace.sm),
            Divider(color: c.outline),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                KSpace.sm,
                KSpace.sm,
                0,
                KSpace.sm,
              ),
              child: Text(
                '分组',
                style: text.labelMedium?.copyWith(fontWeight: KType.semibold),
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final g in vault.groups) ...[
                    _unwiredNav(
                      _Dot(
                        Icons.folder_outlined,
                        _tone(c, g.tone).$1,
                        _tone(c, g.tone).$2,
                      ),
                      g.name,
                    ),
                    const SizedBox(height: KSpace.sm),
                  ],
                ],
              ),
            ),
            const SizedBox(height: KSpace.xs),
            _unwiredNav(
              _Dot(Icons.delete_outline_rounded, c.roseC, c.onRoseC),
              '回收站',
            ),
            const Spacer(),
            Align(
              alignment: Alignment.centerLeft,
              child: _unwired(
                IconButton(
                  key: const Key('lock-vault'),
                  onPressed: null,
                  icon: _Dot(Icons.lock_outline_rounded, c.blueC, c.onBlueC),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 筛选入口未接入：禁用，悬停显示「未接入」。
  Widget _unwiredNav(Widget leading, String label, {int? count}) => Tooltip(
    message: kUnwired,
    child: _NavItem(leading: leading, label: label, count: count),
  );
}

// ---------- 条目列表 ----------

class _EntryList extends StatelessWidget {
  const _EntryList({
    required this.vault,
    required this.active,
    required this.onSelect,
  });
  final SyntheticVault vault;
  final int? active;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final c = KeeluneTokens.of(context).colors;
    final text = Theme.of(context).textTheme;
    final sections = <String, List<SyntheticEntry>>{};
    for (final e in vault.entries) {
      (sections[e.sectionKey] ??= []).add(e);
    }
    return Padding(
      key: const Key('dashboard-list'),
      padding: const EdgeInsets.fromLTRB(
        KSpace.lg,
        KSpace.xl,
        KSpace.lg,
        KSpace.md,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 36,
            child: Row(
              children: [
                _unwired(
                  const IconButton(
                    key: Key('toggle-sidebar'),
                    onPressed: null,
                    icon: Icon(Icons.view_sidebar_outlined),
                  ),
                ),
                const SizedBox(width: KSpace.sm),
                Expanded(child: Text('全部', style: text.headlineSmall)),
                _unwired(
                  FilledButton.tonalIcon(
                    key: const Key('new-entry'),
                    onPressed: null,
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('新建'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 32),
                      padding: const EdgeInsets.symmetric(
                        horizontal: KSpace.sm,
                      ),
                      textStyle: text.bodySmall,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(KRadius.small),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: KSpace.lg),
          Row(
            children: [
              Expanded(
                child: Tooltip(
                  message: kUnwired,
                  child: TextField(
                    key: const Key('search'),
                    enabled: false,
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search_rounded),
                      hintText: '搜索条目',
                      fillColor: c.container,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: KSpace.sm),
              _unwired(
                const IconButton(
                  key: Key('sort'),
                  onPressed: null,
                  icon: Icon(Icons.sort_rounded),
                ),
              ),
            ],
          ),
          const SizedBox(height: KSpace.sm),
          Expanded(
            child: ListView(
              children: [
                for (final MapEntry(:key, :value) in sections.entries) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      KSpace.sm,
                      KSpace.sm,
                      KSpace.sm,
                      KSpace.xs,
                    ),
                    child: Text(
                      key,
                      style: text.bodySmall?.copyWith(fontWeight: KType.medium),
                    ),
                  ),
                  for (final e in value) _row(context, e),
                  const SizedBox(height: KSpace.md),
                ],
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              KSpace.sm,
              KSpace.sm,
              KSpace.sm,
              0,
            ),
            child: Text('${vault.entries.length} 个条目', style: text.bodySmall),
          ),
        ],
      ),
    );
  }

  Widget _row(BuildContext context, SyntheticEntry e) {
    final c = KeeluneTokens.of(context).colors;
    final text = Theme.of(context).textTheme;
    final selected = e.id == active;
    return Material(
      color: selected ? c.primaryContainer : Colors.transparent,
      borderRadius: BorderRadius.circular(KRadius.medium),
      child: InkWell(
        key: Key('entry-row-${e.id}'),
        borderRadius: BorderRadius.circular(KRadius.medium),
        onTap: () => onSelect(e.id),
        child: Padding(
          padding: const EdgeInsets.all(KSpace.sm),
          child: Row(
            children: [
              _Badge(e, size: KIcon.entrySlot + 7),
              const SizedBox(width: KSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      e.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodyMedium?.copyWith(
                        color: selected ? c.primary : null,
                      ),
                    ),
                    Text(
                      e.username,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall,
                    ),
                  ],
                ),
              ),
              if (e.favorite)
                Padding(
                  padding: const EdgeInsets.only(left: KSpace.xs),
                  child: Icon(
                    Icons.star_rounded,
                    size: KIcon.medium,
                    color: c.favorite,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------- 条目阅读与编辑共用外壳 ----------

enum _Field { username, password, url, notes }

String _label(_Field f) => switch (f) {
  _Field.username => '用户名',
  _Field.password => '密码',
  _Field.url => '网址',
  _Field.notes => '备注',
};

String _value(SyntheticEntry e, _Field f) => switch (f) {
  _Field.username => e.username,
  _Field.password => 'synthetic-${e.id}',
  _Field.url => e.url,
  _Field.notes => e.notes,
};

(IconData, Tone) _fieldVisual(_Field f) => switch (f) {
  _Field.username => (Icons.badge_outlined, Tone.blue),
  _Field.password => (Icons.lock_outline_rounded, Tone.rose),
  _Field.url => (Icons.language_rounded, Tone.teal),
  _Field.notes => (Icons.description_outlined, Tone.orange),
};

/// 阅读与编辑共用 720 dp 上限与 20 dp 内边距。
class _Shell extends StatelessWidget {
  const _Shell({required this.child, this.footer});
  final Widget child;
  final Widget? footer;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(KSpace.xl, KSpace.xl, KSpace.xl, 0),
    child: Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(bottom: KSpace.x2l),
                child: child,
              ),
            ),
            ?footer,
          ],
        ),
      ),
    ),
  );
}

class _Identity extends StatelessWidget {
  const _Identity({
    required this.vault,
    required this.entry,
    required this.title,
    required this.actions,
  });
  final SyntheticVault vault;
  final SyntheticEntry entry;
  final Widget title;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: KSpace.x2l),
      child: Row(
        children: [
          _Badge(entry, size: 56),
          const SizedBox(width: KSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                title,
                const SizedBox(height: KSpace.sm),
                Row(
                  children: [
                    const Icon(Icons.folder_outlined, size: KIcon.small),
                    const SizedBox(width: KSpace.sm),
                    Text(vault.groupName(entry.group), style: text.bodySmall),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: KSpace.md),
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: KSpace.sm,
            children: actions,
          ),
        ],
      ),
    );
  }
}

class _FieldRow extends StatelessWidget {
  const _FieldRow({required this.field, required this.child});
  final _Field field;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = KeeluneTokens.of(context).colors;
    final (icon, tone) = _fieldVisual(field);
    return Padding(
      padding: const EdgeInsets.only(bottom: KSpace.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 26),
            child: _Dot(icon, _tone(c, tone).$1, _tone(c, tone).$2),
          ),
          const SizedBox(width: KSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _label(field),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: KSpace.xs),
                child,
              ],
            ),
          ),
        ],
      ),
    );
  }
}

Widget _section(
  BuildContext context, {
  String? title,
  Widget? tool,
  required Widget child,
}) {
  final c = KeeluneTokens.of(context).colors;
  return Container(
    margin: const EdgeInsets.only(top: KSpace.lg),
    padding: const EdgeInsets.only(top: KSpace.lg),
    decoration: BoxDecoration(
      border: Border(top: BorderSide(color: c.outline)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title != null)
          SizedBox(
            height: 36,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                ?tool,
              ],
            ),
          ),
        if (title != null) const SizedBox(height: KSpace.sm),
        child,
      ],
    ),
  );
}

Widget _tag(BuildContext context, String tag) {
  final c = KeeluneTokens.of(context).colors;
  return Container(
    padding: const EdgeInsets.symmetric(
      horizontal: KSpace.sm,
      vertical: KSpace.xs,
    ),
    decoration: BoxDecoration(
      color: c.tealC,
      borderRadius: BorderRadius.circular(KRadius.small),
    ),
    child: Text(
      tag,
      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: c.onTealC),
    ),
  );
}

Widget _otpRow(BuildContext context, {Widget? action}) {
  final c = KeeluneTokens.of(context).colors;
  return Container(
    margin: const EdgeInsets.only(top: KSpace.lg),
    padding: const EdgeInsets.all(KSpace.sm),
    decoration: BoxDecoration(
      border: Border.all(color: c.outline),
      borderRadius: BorderRadius.circular(KRadius.medium),
    ),
    child: Row(
      children: [
        _Dot(Icons.timer_outlined, c.tealC, c.onTealC, size: 30),
        const SizedBox(width: KSpace.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '一次性验证码',
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(fontWeight: KType.medium),
              ),
              Text('已设置', style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
        ?action,
      ],
    ),
  );
}

// ---------- 条目详情 ----------

class _EntryDetail extends StatefulWidget {
  const _EntryDetail({
    super.key,
    required this.vault,
    required this.entry,
    required this.writable,
    required this.onEdit,
  });
  final SyntheticVault vault;
  final SyntheticEntry entry;
  final bool writable;
  final VoidCallback onEdit;

  @override
  State<_EntryDetail> createState() => _EntryDetailState();
}

class _EntryDetailState extends State<_EntryDetail> {
  bool _reveal = false;

  @override
  void didUpdateWidget(_EntryDetail old) {
    super.didUpdateWidget(old);
    if (old.entry.id != widget.entry.id) _reveal = false;
  }

  @override
  Widget build(BuildContext context) {
    final c = KeeluneTokens.of(context).colors;
    final text = Theme.of(context).textTheme;
    final e = widget.entry;
    return _Shell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Identity(
            vault: widget.vault,
            entry: e,
            title: Text(e.title, style: text.headlineSmall),
            actions: [
              if (widget.writable)
                TextButton(
                  key: const Key('edit-entry'),
                  onPressed: widget.onEdit,
                  style: TextButton.styleFrom(
                    backgroundColor: c.containerHigh,
                    foregroundColor: c.onSurface,
                    padding: const EdgeInsets.symmetric(horizontal: KSpace.md),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(KRadius.small),
                    ),
                  ),
                  child: const Text('编辑'),
                ),
              _unwired(
                IconButton(
                  key: const Key('favorite'),
                  onPressed: null,
                  style: IconButton.styleFrom(
                    disabledBackgroundColor: e.favorite
                        ? c.favoriteContainer
                        : c.containerHigh,
                  ),
                  icon: Icon(
                    e.favorite
                        ? Icons.star_rounded
                        : Icons.star_outline_rounded,
                    color: e.favorite ? c.favorite : null,
                  ),
                ),
              ),
              if (widget.writable)
                _unwired(
                  IconButton(
                    key: const Key('entry-more'),
                    onPressed: null,
                    style: IconButton.styleFrom(
                      disabledBackgroundColor: c.containerHigh,
                    ),
                    icon: const Icon(Icons.more_horiz_rounded),
                  ),
                ),
            ],
          ),
          for (final f in _Field.values)
            _FieldRow(
              field: f,
              child: _ReadValue(
                field: f,
                value: f == _Field.password && !_reveal
                    ? '••••••••••'
                    : _value(e, f),
                actions: [
                  if (f == _Field.url)
                    _unwired(
                      IconButton(
                        key: const Key('open-url'),
                        onPressed: null,
                        icon: const Icon(Icons.open_in_new_rounded),
                      ),
                    ),
                  if (f == _Field.password)
                    IconButton(
                      key: const Key('reveal-password'),
                      tooltip: _reveal ? '隐藏密码' : '显示密码',
                      onPressed: () => setState(() => _reveal = !_reveal),
                      icon: Icon(
                        _reveal
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                      ),
                    ),
                  _unwired(
                    IconButton(
                      key: Key('copy-field-${f.name}'),
                      onPressed: null,
                      icon: const Icon(Icons.copy_rounded),
                    ),
                  ),
                ],
              ),
            ),
          _section(
            context,
            child: Wrap(
              spacing: KSpace.xl,
              runSpacing: KSpace.sm,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _meta(
                  context,
                  '分组',
                  Text(
                    widget.vault.groupName(e.group),
                    style: text.bodySmall?.copyWith(color: c.onSurface),
                  ),
                ),
                if (e.tags.isNotEmpty)
                  _meta(
                    context,
                    '标签',
                    Wrap(
                      spacing: KSpace.sm,
                      children: [for (final t in e.tags) _tag(context, t)],
                    ),
                  ),
              ],
            ),
          ),
          if (e.otp) _otpRow(context),
          Padding(
            padding: const EdgeInsets.only(top: KSpace.lg),
            child: Text('修改于 ${e.modified}', style: text.bodySmall),
          ),
        ],
      ),
    );
  }

  Widget _meta(BuildContext context, String label, Widget value) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(label, style: Theme.of(context).textTheme.bodySmall),
      const SizedBox(width: KSpace.sm),
      value,
    ],
  );
}

class _ReadValue extends StatelessWidget {
  const _ReadValue({
    required this.field,
    required this.value,
    required this.actions,
  });
  final _Field field;
  final String value;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final c = KeeluneTokens.of(context).colors;
    return Container(
      constraints: const BoxConstraints(minHeight: 42),
      padding: const EdgeInsets.only(left: KSpace.md, right: KSpace.xs),
      decoration: BoxDecoration(
        color: c.container,
        border: Border.all(color: c.outline),
        borderRadius: BorderRadius.circular(KRadius.small),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              value,
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: field == _Field.url ? c.primary : null),
            ),
          ),
          ...actions,
        ],
      ),
    );
  }
}

// ---------- 条目编辑 ----------

class _EntryEditor extends StatefulWidget {
  const _EntryEditor({
    super.key,
    required this.vault,
    required this.entry,
    required this.onCancel,
  });
  final SyntheticVault vault;
  final SyntheticEntry entry;
  final VoidCallback onCancel;

  @override
  State<_EntryEditor> createState() => _EntryEditorState();
}

class _EntryEditorState extends State<_EntryEditor> {
  late final _title = TextEditingController(text: widget.entry.title);
  late final _fields = {
    for (final f in _Field.values)
      f: TextEditingController(text: _value(widget.entry, f)),
  };

  @override
  void dispose() {
    _title.dispose();
    for (final c in _fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = KeeluneTokens.of(context).colors;
    final text = Theme.of(context).textTheme;
    final e = widget.entry;
    final tinted = FilledButton.styleFrom(
      minimumSize: const Size(0, 34),
      padding: const EdgeInsets.symmetric(horizontal: KSpace.md),
      textStyle: text.bodySmall?.copyWith(fontWeight: KType.semibold),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(KRadius.small),
      ),
    );
    return _Shell(
      footer: Container(
        padding: const EdgeInsets.symmetric(vertical: KSpace.md),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: c.outline)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          spacing: KSpace.sm,
          children: [
            TextButton(
              key: const Key('editor-cancel'),
              onPressed: widget.onCancel,
              style: TextButton.styleFrom(
                minimumSize: const Size(76, 36),
                backgroundColor: c.primaryContainer,
                foregroundColor: c.onPrimaryContainer,
                side: BorderSide(color: c.outline),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(KRadius.small),
                ),
              ),
              child: const Text('取消'),
            ),
            _unwired(
              FilledButton(
                key: const Key('editor-save'),
                onPressed: null,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(76, 36),
                  disabledBackgroundColor: c.containerHigh,
                  disabledForegroundColor: c.onSurfaceVariant,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(KRadius.small),
                  ),
                ),
                child: const Text('保存'),
              ),
            ),
          ],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Identity(
            vault: widget.vault,
            entry: e,
            title: TextField(
              key: const Key('editor-title'),
              controller: _title,
              style: text.headlineSmall,
              decoration: const InputDecoration(
                filled: false,
                isCollapsed: true,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                hintText: '条目标题',
              ),
            ),
            actions: [
              Container(
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  color: c.containerHigh,
                  borderRadius: BorderRadius.circular(KRadius.small),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _unwired(
                      const IconButton(
                        key: Key('editor-undo'),
                        onPressed: null,
                        icon: Icon(Icons.undo_rounded),
                      ),
                    ),
                    _unwired(
                      const IconButton(
                        key: Key('editor-redo'),
                        onPressed: null,
                        icon: Icon(Icons.redo_rounded),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          SizedBox(
            height: 36,
            child: Row(
              children: [
                Expanded(child: Text('字段', style: text.titleSmall)),
                _unwired(
                  FilledButton.tonalIcon(
                    key: const Key('add-field'),
                    onPressed: null,
                    style: tinted,
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('添加字段'),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: KSpace.sm),
          for (final f in _Field.values)
            _FieldRow(
              field: f,
              child: TextField(
                key: Key('editor-field-${f.name}'),
                controller: _fields[f],
                obscureText: f == _Field.password,
                minLines: f == _Field.notes ? 3 : 1,
                maxLines: f == _Field.notes ? 6 : 1,
                decoration: InputDecoration(
                  fillColor: c.container,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: KSpace.md,
                    vertical: KSpace.md,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(KRadius.small),
                    borderSide: BorderSide(color: c.outline),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(KRadius.small),
                    borderSide: BorderSide(color: c.outline),
                  ),
                  suffixIcon: f == _Field.password
                      ? _unwired(
                          const IconButton(
                            key: Key('editor-generate'),
                            onPressed: null,
                            icon: Icon(Icons.auto_awesome_outlined),
                          ),
                        )
                      : null,
                ),
              ),
            ),
          _section(
            context,
            child: Row(
              spacing: KSpace.md,
              children: [
                Expanded(
                  child: _choice(
                    context,
                    '分组',
                    Icons.folder_outlined,
                    widget.vault.groupName(e.group),
                    'editor-group',
                  ),
                ),
                Expanded(
                  child: _choice(
                    context,
                    '标签',
                    Icons.sell_outlined,
                    e.tags.isEmpty ? '无标签' : e.tags.join('、'),
                    'editor-tags',
                  ),
                ),
              ],
            ),
          ),
          _section(
            context,
            child: Column(
              children: [
                if (e.otp)
                  _otpRow(
                    context,
                    action: _unwired(
                      FilledButton.tonal(
                        key: const Key('editor-otp'),
                        onPressed: null,
                        style: tinted,
                        child: const Text('更换'),
                      ),
                    ),
                  ),
                Container(
                  margin: EdgeInsets.only(top: e.otp ? KSpace.sm : 0),
                  padding: const EdgeInsets.all(KSpace.sm),
                  decoration: BoxDecoration(
                    border: Border.all(color: c.outline),
                    borderRadius: BorderRadius.circular(KRadius.medium),
                  ),
                  child: Row(
                    children: [
                      _Dot(
                        Icons.attach_file_rounded,
                        c.orangeC,
                        c.onOrangeC,
                        size: 30,
                      ),
                      const SizedBox(width: KSpace.sm),
                      Expanded(
                        child: Text(
                          '附件',
                          style: text.bodyMedium?.copyWith(
                            fontWeight: KType.medium,
                          ),
                        ),
                      ),
                      _unwired(
                        FilledButton.tonalIcon(
                          key: const Key('editor-files'),
                          onPressed: null,
                          style: tinted,
                          icon: const Icon(Icons.add_rounded),
                          label: const Text('添加附件'),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _choice(
    BuildContext context,
    String label,
    IconData icon,
    String value,
    String key,
  ) {
    final c = KeeluneTokens.of(context).colors;
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: text.bodySmall),
        const SizedBox(height: KSpace.xs),
        _unwired(
          OutlinedButton(
            key: Key(key),
            onPressed: null,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(42),
              padding: const EdgeInsets.symmetric(horizontal: KSpace.sm),
              backgroundColor: c.container,
              disabledForegroundColor: c.onSurface,
              side: BorderSide(color: c.outline),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(KRadius.small),
              ),
            ),
            child: Row(
              children: [
                Icon(icon, size: KIcon.medium),
                const SizedBox(width: KSpace.sm),
                Expanded(
                  child: Text(
                    value,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodyMedium,
                  ),
                ),
                const Icon(Icons.expand_more_rounded, size: KIcon.medium),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
