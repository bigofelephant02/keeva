// Dashboard 布局（docs/design/reference/keelune-review.html#dashboard-view）。
// 只用合成数据；所有未接入 Rust 的入口禁用并标「未接入」。

import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import '../../ui/glyphs.dart';
import 'synthetic.dart';

const kUnwired = '未接入';

enum DashboardAccess { read, write }

/// 列表范围。只在本地切换合成数据视图，不接 Rust。
enum DashboardSection { all, favorite, tag, group, recycle }

/// 按钮是否处于未接入的禁用状态（供测试判断）。
bool isUnwired(Widget w) => switch (w) {
  IconButton(:final onPressed) => onPressed == null,
  ButtonStyleButton(:final onPressed) => onPressed == null,
  _ => false,
};

/// 禁用的入口，外层带 tooltip「未接入」。
Widget _unwired(Widget button) => Tooltip(message: kUnwired, child: button);

Widget _maybeUnwired(bool unwired, Widget button) =>
    unwired ? _unwired(button) : button;

class DashboardPage extends StatefulWidget {
  const DashboardPage({
    super.key,
    required this.vault,
    this.access = DashboardAccess.write,
    this.initialEntry = 1,
    this.initialEditing = false,
    this.initialSection = DashboardSection.all,
    this.initialTag,
    this.initialGroup,
  });
  final SyntheticVault vault;
  final DashboardAccess access;
  final int? initialEntry;
  final bool initialEditing;
  final DashboardSection initialSection;

  /// [DashboardSection.tag] 的初始标签。
  final String? initialTag;

  /// [DashboardSection.group] 的初始分组 id。
  final String? initialGroup;

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  late int? _active = widget.initialEntry;
  late bool _editing =
      widget.initialEditing && widget.access == DashboardAccess.write;

  /// 图标栏模式（H5 .workspace.rail）：侧栏 76 dp，只显示图标。
  bool _rail = false;

  /// 窄屏（≤620）与中屏非图标栏时，详情与列表互斥（H5 .show-detail）。
  bool _showDetail = false;

  /// 当前列表范围（本地视图状态）。
  late DashboardSection _section = widget.initialSection;
  late String? _tag = widget.initialTag;
  late String? _group = widget.initialGroup;

  bool get _recycle => _section == DashboardSection.recycle;

  /// 当前范围内的合成条目（本地过滤）。
  List<SyntheticEntry> get _items => switch (_section) {
    DashboardSection.all => widget.vault.entries,
    DashboardSection.favorite => [
      for (final e in widget.vault.entries)
        if (e.favorite) e,
    ],
    DashboardSection.tag => [
      for (final e in widget.vault.entries)
        if (e.tags.contains(_tag)) e,
    ],
    DashboardSection.group => [
      for (final e in widget.vault.entries)
        if (e.group == _group) e,
    ],
    DashboardSection.recycle => widget.vault.recycled,
  };

  String get _title => switch (_section) {
    DashboardSection.all => '全部',
    DashboardSection.favorite => '收藏',
    DashboardSection.tag => '标签：${_tag ?? ''}',
    DashboardSection.group => widget.vault.groupName(_group ?? ''),
    DashboardSection.recycle => '回收站',
  };

  SyntheticEntry? get _entry =>
      _items.where((e) => e.id == _active).firstOrNull;

  /// 切换列表范围：保留仍在范围内的选中条目，否则选第一项。
  void _navigate(DashboardSection s, {String? tag, String? group}) =>
      setState(() {
        _section = s;
        _tag = tag;
        _group = group;
        _editing = false;
        _showDetail = false;
        final items = _items;
        if (!items.any((e) => e.id == _active)) {
          _active = items.firstOrNull?.id;
        }
      });

  Future<void> _chooseTag(BuildContext anchor) async {
    final tags = {for (final e in widget.vault.entries) ...e.tags}.toList()
      ..sort();
    final current = _section == DashboardSection.tag ? _tag : null;
    final box = anchor.findRenderObject() as RenderBox?;
    final origin = box?.localToGlobal(Offset(box.size.width, 0));
    final picked = await showDialog<_TagPick>(
      context: context,
      barrierColor: Colors.transparent,
      builder: (_) =>
          _TagFilterDialog(tags: tags, current: current, anchor: origin),
    );
    if (picked == null || !mounted) return;
    final tag = picked.tag;
    tag == null
        ? _navigate(DashboardSection.all)
        : _navigate(DashboardSection.tag, tag: tag);
  }

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, box) => _layout(context, box.maxWidth));

  Widget _layout(BuildContext context, double width) {
    final c = KeeluneTokens.of(context).colors;
    final entry = _entry;
    // H5 断点：>1100 宽屏；931–1100 收窄；621–930 中屏默认图标栏；≤620 窄屏。
    final narrow = width <= 620;
    final medium = !narrow && width <= 930;
    final rail = narrow || (medium ? !_rail : _rail);
    final sidebarWidth = narrow
        ? 64.0
        : rail
        ? 76.0
        : width <= 1100
        ? 220.0
        : 240.0;
    final listWidth = medium ? 310.0 : (width <= 1100 ? 330.0 : 360.0);
    // 中屏展开侧栏时只放侧栏与列表；窄屏只放一栏。
    final single = narrow || (medium && !rail);
    final showDetail = !single || _showDetail;
    final showList = !single || !_showDetail;
    final back = single
        ? () => setState(() {
            _showDetail = false;
            _editing = false;
          })
        : null;

    final detail = entry == null
        ? Center(
            child: Text(
              '选择条目查看详情',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          )
        : _editing && !_recycle
        ? _EntryEditor(
            key: const Key('entry-editor'),
            vault: widget.vault,
            entry: entry,
            onBack: back,
            onCancel: () => setState(() => _editing = false),
          )
        : _EntryDetail(
            key: const Key('entry-detail'),
            vault: widget.vault,
            entry: entry,
            writable: widget.access == DashboardAccess.write && !_recycle,
            recycled: _recycle,
            onBack: back,
            onEdit: () => setState(() => _editing = true),
          );

    return Scaffold(
      backgroundColor: c.surface,
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!(narrow && _showDetail)) ...[
            SizedBox(
              width: sidebarWidth,
              child: _Sidebar(
                vault: widget.vault,
                access: widget.access,
                compact: rail,
                narrow: narrow,
                section: _section,
                group: _group,
                onNavigate: _navigate,
                onChooseTag: _chooseTag,
              ),
            ),
            VerticalDivider(width: 1, color: c.outline),
          ],
          if (showList) ...[
            _maybeExpanded(
              expand: single,
              width: listWidth,
              child: _EntryList(
                vault: widget.vault,
                items: _items,
                title: _title,
                active: _active,
                rail: rail,
                recycle: _recycle,
                writable: widget.access == DashboardAccess.write,
                onToggleSidebar: narrow
                    ? null
                    : () => setState(() => _rail = !_rail),
                onSelect: (id) => setState(() {
                  _active = id;
                  _editing = false;
                  _showDetail = true;
                }),
              ),
            ),
            if (showDetail) VerticalDivider(width: 1, color: c.outline),
          ],
          if (showDetail) Expanded(child: detail),
        ],
      ),
    );
  }
}

// ---------- 共用小件 ----------

Widget _maybeExpanded({
  required bool expand,
  required double width,
  required Widget child,
}) => expand ? Expanded(child: child) : SizedBox(width: width, child: child);

/// 单栏时详情与编辑页的返回按钮（H5 .mobile-back）。
Widget _backButton(VoidCallback onBack) => IconButton(
  key: const Key('mobile-back'),
  tooltip: '返回列表',
  onPressed: onBack,
  icon: const GlyphIcon(Glyph.back),
);

(Color, Color) _tone(KColors c, Tone t) => switch (t) {
  Tone.blue => (c.blueC, c.onBlueC),
  Tone.orange => (c.orangeC, c.onOrangeC),
  Tone.teal => (c.tealC, c.onTealC),
  Tone.rose => (c.roseC, c.onRoseC),
};

EntryArt _kindArt(EntryKind k) => switch (k) {
  EntryKind.key => EntryArt.key,
  EntryKind.card => EntryArt.card,
  EntryKind.note => EntryArt.note,
  EntryKind.wifi => EntryArt.wifi,
  EntryKind.terminal => EntryArt.terminal,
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
          size > KH5Icon.entrySlot ? KH5Radius.medium : KH5Radius.small,
        ),
      ),
      alignment: Alignment.center,
      child: EntryArtIcon(
        _kindArt(entry.kind),
        size: size * .62,
        color: fg,
        cutout: bg,
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot(this.icon, this.bg, this.fg, {this.size = 28});
  final Glyph icon;
  final Color bg;
  final Color fg;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
    alignment: Alignment.center,
    child: GlyphIcon(icon, size: KH5Icon.medium, color: fg),
  );
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    super.key,
    required this.leading,
    required this.label,
    this.count,
    this.selected = false,
    this.compact = false,
    this.onTap,
  });
  final bool compact;
  final Widget leading;
  final String label;
  final int? count;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = KeeluneTokens.of(context).colors;
    final text = Theme.of(context).textTheme;
    final item = Material(
      color: selected ? c.primaryContainer : Colors.transparent,
      borderRadius: BorderRadius.circular(KH5Radius.medium),
      child: InkWell(
        borderRadius: BorderRadius.circular(KH5Radius.medium),
        onTap: onTap,
        child: SizedBox(
          height: 44,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: KH5Space.sm),
            child: compact
                ? Center(child: leading)
                : Row(
                    children: [
                      leading,
                      const SizedBox(width: KH5Space.md),
                      Expanded(
                        child: Text(
                          label,
                          overflow: TextOverflow.ellipsis,
                          style: text.bodyMedium?.copyWith(
                            color: onTap == null && !selected
                                ? c.onSurfaceVariant
                                : selected
                                ? c.onPrimaryContainer
                                : c.onSurface,
                          ),
                        ),
                      ),
                      if (count != null)
                        Text(
                          '$count',
                          style: text.bodySmall?.copyWith(
                            color: selected ? c.onPrimaryContainer : null,
                          ),
                        ),
                    ],
                  ),
          ),
        ),
      ),
    );
    return _navSemantics(
      label: label,
      onTap: onTap,
      enabled: onTap != null,
      selected: selected,
      // 图标栏：悬停显示名称（H5 data-tip）；未接入时显示「未接入」。
      child: compact && onTap != null
          ? Tooltip(message: label, excludeFromSemantics: true, child: item)
          : item,
    );
  }
}

/// 导航入口语义：未接入时为禁用按钮并带 tooltip「未接入」。
Widget _navSemantics({
  required String label,
  required bool enabled,
  required bool selected,
  required Widget child,
  VoidCallback? onTap,
}) => Semantics(
  container: true,
  button: true,
  enabled: enabled,
  onTap: onTap,
  selected: selected,
  label: label,
  tooltip: enabled ? null : kUnwired,
  excludeSemantics: true,
  child: enabled
      ? child
      : Tooltip(message: kUnwired, excludeFromSemantics: true, child: child),
);

// ---------- 侧栏 ----------

class _Sidebar extends StatelessWidget {
  const _Sidebar({
    required this.vault,
    required this.access,
    required this.section,
    required this.onNavigate,
    required this.onChooseTag,
    this.group,
    this.compact = false,
    this.narrow = false,
  });
  final SyntheticVault vault;
  final DashboardAccess access;

  /// 当前列表范围；对应入口显示选中。
  final DashboardSection section;

  /// [DashboardSection.group] 时的当前分组 id。
  final String? group;
  final void Function(DashboardSection, {String? tag, String? group})
  onNavigate;

  /// 打开「按标签筛选」；参数为入口的 context，用于贴近入口定位。
  final void Function(BuildContext anchor) onChooseTag;

  /// 窄屏（≤620）：内边距 12（H5 .sidebar padding:16px 12px）。
  final bool narrow;

  /// 图标栏或窄屏：只显示图标，名称进 tooltip。
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final c = KeeluneTokens.of(context).colors;
    final text = Theme.of(context).textTheme;
    final favorites = vault.entries.where((e) => e.favorite).length;
    return ColoredBox(
      key: const Key('dashboard-sidebar'),
      color: c.container,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: narrow ? KH5Space.md : KH5Space.lg,
          vertical: narrow ? KH5Space.lg : KH5Space.xl,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (compact)
              SizedBox(
                height: 78,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Image.asset(
                      'assets/branding/keelune-mark.png',
                      key: const Key('vault-mark'),
                      width: 32,
                      height: 32,
                      fit: BoxFit.contain,
                    ),
                    _unwired(
                      IconButton(
                        key: const Key('vault-info'),
                        onPressed: null,
                        style: IconButton.styleFrom(
                          fixedSize: const Size.square(36),
                          minimumSize: const Size.square(36),
                          padding: EdgeInsets.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        icon: const GlyphIcon(Glyph.info),
                      ),
                    ),
                  ],
                ),
              )
            else
              SizedBox(
                height: 68,
                child: Row(
                  children: [
                    Image.asset(
                      'assets/branding/keelune-mark.png',
                      key: const Key('vault-mark'),
                      width: 36,
                      height: 36,
                      fit: BoxFit.contain,
                    ),
                    const SizedBox(width: KH5Space.md),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            vault.name,
                            overflow: TextOverflow.ellipsis,
                            style: text.bodyMedium?.copyWith(
                              fontWeight: KH5Type.medium,
                            ),
                          ),
                          if (access == DashboardAccess.read)
                            Text('只读', style: text.bodySmall),
                        ],
                      ),
                    ),
                    _unwired(
                      IconButton(
                        key: const Key('vault-info'),
                        onPressed: null,
                        style: IconButton.styleFrom(
                          fixedSize: const Size.square(36),
                          minimumSize: const Size.square(36),
                          padding: EdgeInsets.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        icon: const GlyphIcon(Glyph.info),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: KH5Space.lg),
            _NavItem(
              key: const Key('nav-all'),
              leading: _Dot(Glyph.vault, c.blue, c.onPrimary),
              label: '全部',
              count: vault.entries.length,
              selected: section == DashboardSection.all,
              compact: compact,
              onTap: () => onNavigate(DashboardSection.all),
            ),
            const SizedBox(height: KH5Space.sm),
            _nav(
              'nav-favorite',
              _Dot(Glyph.star, c.rose, c.onPrimary),
              '收藏',
              count: favorites,
              selected: section == DashboardSection.favorite,
              onTap: () => onNavigate(DashboardSection.favorite),
            ),
            const SizedBox(height: KH5Space.sm),
            Builder(
              builder: (anchor) => _nav(
                'nav-tags',
                _Dot(Glyph.tag, c.teal, c.onPrimary),
                '标签',
                selected: section == DashboardSection.tag,
                onTap: () => onChooseTag(anchor),
              ),
            ),
            const SizedBox(height: KH5Space.sm),
            _unwired(
              TextButton(
                key: const Key('vault-generator'),
                onPressed: null,
                style: TextButton.styleFrom(
                  minimumSize: const Size.fromHeight(44),
                  padding: const EdgeInsets.symmetric(horizontal: KH5Space.sm),
                  alignment: Alignment.centerLeft,
                ),
                child: compact
                    ? Center(
                        child: _Dot(Glyph.passwordGenerate, c.tealC, c.onTealC),
                      )
                    : Row(
                        children: [
                          _Dot(Glyph.passwordGenerate, c.tealC, c.onTealC),
                          const SizedBox(width: KH5Space.md),
                          const Text('生成密码'),
                        ],
                      ),
              ),
            ),
            const SizedBox(height: KH5Space.sm),
            Divider(color: c.outline),
            if (!compact)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  KH5Space.sm,
                  KH5Space.sm,
                  0,
                  KH5Space.sm,
                ),
                child: Text(
                  '分组',
                  style: text.labelMedium?.copyWith(
                    fontWeight: KH5Type.semibold,
                  ),
                ),
              ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final g in vault.groups) ...[
                    _nav(
                      'nav-group-${g.id}',
                      _Dot(
                        Glyph.folder,
                        _tone(c, g.tone).$1,
                        _tone(c, g.tone).$2,
                      ),
                      g.name,
                      selected:
                          section == DashboardSection.group && group == g.id,
                      onTap: () =>
                          onNavigate(DashboardSection.group, group: g.id),
                    ),
                    const SizedBox(height: KH5Space.sm),
                  ],
                ],
              ),
            ),
            const SizedBox(height: KH5Space.xs),
            _nav(
              'nav-recycle',
              _Dot(Glyph.trash, c.roseC, c.onRoseC),
              '回收站',
              selected: section == DashboardSection.recycle,
              onTap: () => onNavigate(DashboardSection.recycle),
            ),
            const Spacer(),
            Align(
              alignment: compact ? Alignment.center : Alignment.centerLeft,
              child: _unwired(
                IconButton(
                  key: const Key('lock-vault'),
                  onPressed: null,
                  icon: _Dot(Glyph.lock, c.blueC, c.onBlueC),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 侧栏筛选入口：只切换本地视图。
  Widget _nav(
    String key,
    Widget leading,
    String label, {
    required VoidCallback onTap,
    int? count,
    bool selected = false,
  }) => _NavItem(
    onTap: onTap,
    key: Key(key),
    leading: leading,
    label: label,
    count: count,
    selected: selected,
    compact: compact,
  );
}

// ---------- 条目列表 ----------

class _EntryList extends StatelessWidget {
  const _EntryList({
    required this.vault,
    required this.items,
    required this.title,
    required this.active,
    required this.onSelect,
    this.rail = false,
    this.recycle = false,
    this.writable = true,
    this.onToggleSidebar,
  });
  final SyntheticVault vault;

  /// 当前范围内已本地过滤的条目。
  final List<SyntheticEntry> items;
  final String title;
  final int? active;
  final bool rail;
  final bool recycle;
  final bool writable;
  final VoidCallback? onToggleSidebar;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final c = KeeluneTokens.of(context).colors;
    final text = Theme.of(context).textTheme;
    final sections = <String, List<SyntheticEntry>>{};
    for (final e in items) {
      (sections[e.sectionKey] ??= []).add(e);
    }
    return Padding(
      key: const Key('dashboard-list'),
      padding: const EdgeInsets.fromLTRB(
        KH5Space.lg,
        KH5Space.xl,
        KH5Space.lg,
        KH5Space.md,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 36,
            child: Row(
              children: [
                if (onToggleSidebar != null)
                  IconButton(
                    key: const Key('toggle-sidebar'),
                    tooltip: rail ? '展开侧栏' : '收起侧栏',
                    onPressed: onToggleSidebar,
                    icon: const GlyphIcon(Glyph.sidebar),
                  ),
                const SizedBox(width: KH5Space.sm),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.headlineSmall,
                  ),
                ),
                if (recycle && writable)
                  _unwired(
                    TextButton(
                      key: const Key('empty-recycle'),
                      onPressed: null,
                      child: const Text('清空回收站…'),
                    ),
                  ),
                if (!recycle)
                  _unwired(
                    FilledButton.tonalIcon(
                      key: const Key('new-entry'),
                      onPressed: null,
                      icon: const GlyphIcon(Glyph.plus),
                      label: const Text('新建'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 32),
                        padding: const EdgeInsets.symmetric(
                          horizontal: KH5Space.sm,
                        ),
                        textStyle: text.bodySmall,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(KH5Radius.small),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: KH5Space.lg),
          Row(
            children: [
              Expanded(
                child: Tooltip(
                  message: kUnwired,
                  child: TextField(
                    key: const Key('search'),
                    enabled: false,
                    decoration: InputDecoration(
                      prefixIcon: const GlyphIcon(Glyph.search),
                      hintText: '搜索条目',
                      fillColor: c.container,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: KH5Space.sm),
              _unwired(
                const IconButton(
                  key: Key('sort'),
                  onPressed: null,
                  icon: GlyphIcon(Glyph.sort),
                ),
              ),
            ],
          ),
          const SizedBox(height: KH5Space.sm),
          Expanded(
            child: ListView(
              children: [
                for (final MapEntry(:key, :value) in sections.entries) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      KH5Space.sm,
                      KH5Space.sm,
                      KH5Space.sm,
                      KH5Space.xs,
                    ),
                    child: Text(
                      key,
                      style: text.bodySmall?.copyWith(
                        fontWeight: KH5Type.medium,
                      ),
                    ),
                  ),
                  for (final e in value) _row(context, e),
                  const SizedBox(height: KH5Space.md),
                ],
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              KH5Space.sm,
              KH5Space.sm,
              KH5Space.sm,
              0,
            ),
            child: Text('${items.length} 个条目', style: text.bodySmall),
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
      borderRadius: BorderRadius.circular(KH5Radius.medium),
      child: InkWell(
        key: Key('entry-row-${e.id}'),
        borderRadius: BorderRadius.circular(KH5Radius.medium),
        onTap: () => onSelect(e.id),
        child: Padding(
          padding: const EdgeInsets.all(KH5Space.sm),
          child: Row(
            children: [
              _Badge(e, size: KH5Icon.entrySlot + 7),
              const SizedBox(width: KH5Space.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      e.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodyMedium?.copyWith(
                        color: selected ? c.onPrimaryContainer : null,
                      ),
                    ),
                    Text(
                      e.username,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall?.copyWith(
                        color: selected ? c.onPrimaryContainer : null,
                      ),
                    ),
                  ],
                ),
              ),
              if (e.favorite)
                Padding(
                  padding: const EdgeInsets.only(left: KH5Space.xs),
                  child: GlyphIcon(
                    Glyph.star,
                    size: KH5Icon.medium,
                    color: c.favorite,
                    filled: true,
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

(Glyph, Tone) _fieldVisual(_Field f) => switch (f) {
  _Field.username => (Glyph.identity, Tone.blue),
  _Field.password => (Glyph.lock, Tone.rose),
  _Field.url => (Glyph.globe, Tone.teal),
  _Field.notes => (Glyph.note, Tone.orange),
};

/// 阅读与编辑共用 720 dp 上限与 20 dp 内边距。
class _Shell extends StatelessWidget {
  const _Shell({required this.child, this.footer});
  final Widget child;
  final Widget? footer;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(
      KH5Space.xl,
      KH5Space.xl,
      KH5Space.xl,
      0,
    ),
    child: Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(bottom: KH5Space.x2l),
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
    this.location,
  });

  /// 位置文字；回收站条目显示「回收站」（H5 recycleLocationName）。
  final String? location;
  final SyntheticVault vault;
  final SyntheticEntry entry;
  final Widget title;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: KH5Space.x2l),
      child: Row(
        children: [
          _Badge(entry, size: 56),
          const SizedBox(width: KH5Space.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                title,
                const SizedBox(height: KH5Space.sm),
                Row(
                  children: [
                    const GlyphIcon(Glyph.folder, size: KH5Icon.small),
                    const SizedBox(width: KH5Space.sm),
                    Text(
                      location ?? vault.groupName(entry.group),
                      style: text.bodySmall,
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: KH5Space.md),
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: KH5Space.sm,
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
      padding: const EdgeInsets.only(bottom: KH5Space.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 26),
            child: _Dot(icon, _tone(c, tone).$1, _tone(c, tone).$2),
          ),
          const SizedBox(width: KH5Space.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _label(field),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: KH5Space.xs),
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
    margin: const EdgeInsets.only(top: KH5Space.lg),
    padding: const EdgeInsets.only(top: KH5Space.lg),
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
        if (title != null) const SizedBox(height: KH5Space.sm),
        child,
      ],
    ),
  );
}

Widget _tag(BuildContext context, String tag) {
  final c = KeeluneTokens.of(context).colors;
  return Container(
    padding: const EdgeInsets.symmetric(
      horizontal: KH5Space.sm,
      vertical: KH5Space.xs,
    ),
    decoration: BoxDecoration(
      color: c.tealC,
      borderRadius: BorderRadius.circular(KH5Radius.small),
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
    margin: const EdgeInsets.only(top: KH5Space.lg),
    padding: const EdgeInsets.all(KH5Space.sm),
    decoration: BoxDecoration(
      border: Border.all(color: c.outline),
      borderRadius: BorderRadius.circular(KH5Radius.medium),
    ),
    child: Row(
      children: [
        _Dot(Glyph.timer, c.tealC, c.onTealC, size: 30),
        const SizedBox(width: KH5Space.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '一次性验证码',
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(fontWeight: KH5Type.medium),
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
    this.onBack,
    this.recycled = false,
  });
  final SyntheticVault vault;
  final SyntheticEntry entry;
  final bool writable;
  final VoidCallback onEdit;

  /// 回收站中的条目：只读，提供恢复与永久删除（未接入）。
  final bool recycled;
  final VoidCallback? onBack;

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
            location: widget.recycled ? '回收站' : null,
            title: Text(e.title, style: text.headlineSmall),
            actions: [
              if (widget.onBack case final back?) _backButton(back),
              if (widget.recycled) ...[
                _unwired(
                  TextButton(
                    key: const Key('restore-entry'),
                    onPressed: null,
                    child: const Text('恢复…'),
                  ),
                ),
                _unwired(
                  TextButton(
                    key: const Key('delete-forever'),
                    onPressed: null,
                    child: const Text('永久删除…'),
                  ),
                ),
              ],
              if (widget.writable)
                TextButton(
                  key: const Key('edit-entry'),
                  onPressed: widget.onEdit,
                  style: TextButton.styleFrom(
                    backgroundColor: c.containerHigh,
                    foregroundColor: c.onSurface,
                    padding: const EdgeInsets.symmetric(
                      horizontal: KH5Space.md,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(KH5Radius.small),
                    ),
                  ),
                  child: const Text('编辑'),
                ),
              if (!widget.recycled)
                _unwired(
                  IconButton(
                    key: const Key('favorite'),
                    onPressed: null,
                    style: IconButton.styleFrom(
                      disabledBackgroundColor: e.favorite
                          ? c.favoriteContainer
                          : c.containerHigh,
                    ),
                    icon: GlyphIcon(
                      Glyph.star,
                      color: e.favorite ? c.favorite : null,
                      filled: e.favorite,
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
                    icon: const GlyphIcon(Glyph.more),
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
                        icon: const GlyphIcon(Glyph.openWebsite),
                      ),
                    ),
                  if (f == _Field.password)
                    IconButton(
                      key: const Key('reveal-password'),
                      tooltip: _reveal ? '隐藏密码' : '显示密码',
                      onPressed: () => setState(() => _reveal = !_reveal),
                      icon: GlyphIcon(_reveal ? Glyph.eyeOff : Glyph.eye),
                    ),
                  _unwired(
                    IconButton(
                      key: Key('copy-field-${f.name}'),
                      onPressed: null,
                      icon: const GlyphIcon(Glyph.copy),
                    ),
                  ),
                ],
              ),
            ),
          _section(
            context,
            child: Wrap(
              spacing: KH5Space.xl,
              runSpacing: KH5Space.sm,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _meta(
                  context,
                  widget.recycled ? '原位置' : '分组',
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
                      spacing: KH5Space.sm,
                      children: [for (final t in e.tags) _tag(context, t)],
                    ),
                  ),
              ],
            ),
          ),
          if (e.otp) _otpRow(context),
          Padding(
            padding: const EdgeInsets.only(top: KH5Space.lg),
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
      const SizedBox(width: KH5Space.sm),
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
      padding: const EdgeInsets.only(left: KH5Space.md, right: KH5Space.xs),
      decoration: BoxDecoration(
        color: c.container,
        border: Border.all(color: c.outline),
        borderRadius: BorderRadius.circular(KH5Radius.small),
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
    this.onBack,
  });
  final SyntheticVault vault;
  final SyntheticEntry entry;
  final VoidCallback onCancel;
  final VoidCallback? onBack;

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
      padding: const EdgeInsets.symmetric(horizontal: KH5Space.md),
      textStyle: text.bodySmall?.copyWith(fontWeight: KH5Type.semibold),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(KH5Radius.small),
      ),
    );
    return _Shell(
      footer: Container(
        padding: const EdgeInsets.symmetric(vertical: KH5Space.md),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: c.outline)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          spacing: KH5Space.sm,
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
                  borderRadius: BorderRadius.circular(KH5Radius.small),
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
                    borderRadius: BorderRadius.circular(KH5Radius.small),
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
              if (widget.onBack case final back?) _backButton(back),
              Container(
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  color: c.containerHigh,
                  borderRadius: BorderRadius.circular(KH5Radius.small),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _unwired(
                      const IconButton(
                        key: Key('editor-undo'),
                        onPressed: null,
                        icon: GlyphIcon(Glyph.undo),
                      ),
                    ),
                    _unwired(
                      const IconButton(
                        key: Key('editor-redo'),
                        onPressed: null,
                        icon: GlyphIcon(Glyph.redo),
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
                _FieldPopover(style: tinted),
              ],
            ),
          ),
          const SizedBox(height: KH5Space.sm),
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
                    horizontal: KH5Space.md,
                    vertical: KH5Space.md,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(KH5Radius.small),
                    borderSide: BorderSide(color: c.outline),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(KH5Radius.small),
                    borderSide: BorderSide(color: c.outline),
                  ),
                  suffixIcon: f == _Field.password
                      ? _unwired(
                          const IconButton(
                            key: Key('editor-generate'),
                            onPressed: null,
                            icon: GlyphIcon(Glyph.passwordGenerate),
                          ),
                        )
                      : null,
                ),
              ),
            ),
          _section(
            context,
            child: Row(
              spacing: KH5Space.md,
              children: [
                Expanded(
                  child: _choice(
                    context,
                    '分组',
                    Glyph.folder,
                    widget.vault.groupName(e.group),
                    'editor-group',
                  ),
                ),
                Expanded(
                  child: _choice(
                    context,
                    '标签',
                    Glyph.tag,
                    e.tags.isEmpty ? '无标签' : e.tags.join('、'),
                    'editor-tags',
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (_) => _TagDialog(
                        tags: {
                          for (final x in widget.vault.entries) ...x.tags,
                        }.toList()..sort(),
                        selected: e.tags.toSet(),
                      ),
                    ),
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
                  margin: EdgeInsets.only(top: e.otp ? KH5Space.sm : 0),
                  padding: const EdgeInsets.all(KH5Space.sm),
                  decoration: BoxDecoration(
                    border: Border.all(color: c.outline),
                    borderRadius: BorderRadius.circular(KH5Radius.medium),
                  ),
                  child: Row(
                    children: [
                      _Dot(Glyph.paperclip, c.orangeC, c.onOrangeC, size: 30),
                      const SizedBox(width: KH5Space.sm),
                      Expanded(
                        child: Text(
                          '附件',
                          style: text.bodyMedium?.copyWith(
                            fontWeight: KH5Type.medium,
                          ),
                        ),
                      ),
                      _unwired(
                        FilledButton.tonalIcon(
                          key: const Key('editor-files'),
                          onPressed: null,
                          style: tinted,
                          icon: const GlyphIcon(Glyph.plus),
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
    Glyph icon,
    String value,
    String key, {
    VoidCallback? onPressed,
  }) {
    final c = KeeluneTokens.of(context).colors;
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: text.bodySmall),
        const SizedBox(height: KH5Space.xs),
        _maybeUnwired(
          onPressed == null,
          OutlinedButton(
            key: Key(key),
            onPressed: onPressed,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(42),
              padding: const EdgeInsets.symmetric(horizontal: KH5Space.sm),
              backgroundColor: c.container,
              disabledForegroundColor: c.onSurface,
              side: BorderSide(color: c.outline),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(KH5Radius.small),
              ),
            ),
            child: Row(
              children: [
                GlyphIcon(icon, size: KH5Icon.medium),
                const SizedBox(width: KH5Space.sm),
                Expanded(
                  child: Text(
                    value,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodyMedium,
                  ),
                ),
                const GlyphIcon(Glyph.chevron, size: KH5Icon.medium),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// 添加字段浮窗（H5 .field-popover）：列出条目尚未有的标准字段与「自定义字段」。
/// 合成条目已有全部标准字段，因此只剩「自定义字段」；草稿模型未接入，选项禁用。
class _FieldPopover extends StatelessWidget {
  const _FieldPopover({required this.style});
  final ButtonStyle style;

  @override
  Widget build(BuildContext context) {
    final c = KeeluneTokens.of(context).colors;
    final text = Theme.of(context).textTheme;
    return MenuAnchor(
      alignmentOffset: const Offset(0, KH5Space.xs),
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(c.surface),
        elevation: const WidgetStatePropertyAll(0),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(KH5Space.xs)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            side: BorderSide(color: c.outline),
            borderRadius: BorderRadius.circular(KH5Radius.small),
          ),
        ),
      ),
      menuChildren: [
        SizedBox(
          key: const Key('field-popover'),
          width: 184 - KH5Space.xs * 2,
          child: _unwired(
            TextButton.icon(
              key: const Key('add-field-custom'),
              onPressed: null,
              style: TextButton.styleFrom(
                minimumSize: const Size.fromHeight(34),
                alignment: Alignment.centerLeft,
                padding: const EdgeInsets.symmetric(horizontal: KH5Space.sm),
                textStyle: text.bodySmall,
                disabledForegroundColor: c.onSurfaceVariant,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(KH5Radius.small),
                ),
              ),
              icon: const GlyphIcon(Glyph.plus, size: KH5Icon.medium),
              label: const Text('自定义字段'),
            ),
          ),
        ),
      ],
      builder: (context, menu, _) => FilledButton.tonalIcon(
        key: const Key('add-field'),
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        style: style,
        icon: const GlyphIcon(Glyph.plus),
        label: const Text('添加字段'),
      ),
    );
  }
}

/// 选择标签对话框（H5 tagsPanel）：勾选只改对话框内临时状态；「完成」写回草稿未接入。
class _TagDialog extends StatefulWidget {
  const _TagDialog({required this.tags, required this.selected});
  final List<String> tags;
  final Set<String> selected;

  @override
  State<_TagDialog> createState() => _TagDialogState();
}

class _TagDialogState extends State<_TagDialog> {
  late final _chosen = {...widget.selected};

  @override
  Widget build(BuildContext context) {
    final c = KeeluneTokens.of(context).colors;
    final text = Theme.of(context).textTheme;
    return Dialog(
      key: const Key('tag-dialog'),
      backgroundColor: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(KH5Radius.large),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 408),
        child: Padding(
          padding: const EdgeInsets.all(KH5Space.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('选择标签', style: text.titleMedium),
              const SizedBox(height: KH5Space.md),
              Text('搜索或新建标签', style: text.bodySmall),
              const SizedBox(height: KH5Space.sm),
              Tooltip(
                message: kUnwired,
                child: TextField(
                  key: const Key('tag-dialog-query'),
                  enabled: false,
                  decoration: InputDecoration(
                    hintText: '搜索标签',
                    prefixIcon: const GlyphIcon(Glyph.search),
                    fillColor: c.container,
                  ),
                ),
              ),
              if (_chosen.isNotEmpty) ...[
                const SizedBox(height: KH5Space.md),
                Wrap(
                  spacing: KH5Space.xs,
                  runSpacing: KH5Space.xs,
                  children: [
                    for (final t in _chosen.toList()..sort()) _tag(context, t),
                  ],
                ),
              ],
              const SizedBox(height: KH5Space.sm),
              for (final t in widget.tags)
                CheckboxListTile(
                  key: Key('tag-option-$t'),
                  value: _chosen.contains(t),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(t, style: text.bodyMedium),
                  onChanged: (v) => setState(
                    () => v == true ? _chosen.add(t) : _chosen.remove(t),
                  ),
                ),
              const SizedBox(height: KH5Space.sm),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                spacing: KH5Space.sm,
                children: [
                  TextButton(
                    key: const Key('tag-dialog-close'),
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('关闭'),
                  ),
                  _unwired(
                    FilledButton(
                      key: const Key('tag-dialog-apply'),
                      onPressed: null,
                      style: FilledButton.styleFrom(
                        disabledBackgroundColor: c.containerHigh,
                        disabledForegroundColor: c.onSurfaceVariant,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(KH5Radius.small),
                        ),
                      ),
                      child: const Text('完成'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------- 按标签筛选（H5 chooseTag） ----------

/// 对话框结果：tag 为 null 表示取消筛选。
class _TagPick {
  const _TagPick(this.tag);
  final String? tag;
}

/// 按标签筛选：贴近侧栏入口的轻量列表，窄屏居中。点选立即筛选并关闭；
/// 超过 8 项才显示搜索。只改本地显示状态。
class _TagFilterDialog extends StatefulWidget {
  const _TagFilterDialog({required this.tags, this.current, this.anchor});
  final List<String> tags;
  final String? current;
  final Offset? anchor;

  @override
  State<_TagFilterDialog> createState() => _TagFilterDialogState();
}

class _TagFilterDialogState extends State<_TagFilterDialog> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final c = KeeluneTokens.of(context).colors;
    final text = Theme.of(context).textTheme;
    final size = MediaQuery.sizeOf(context);
    final narrow = size.width <= 620;
    final searchable = widget.tags.length > 8;
    final q = _query.trim().toLowerCase();
    final matches = [
      for (final t in widget.tags)
        if (t.toLowerCase().contains(q)) t,
    ];
    final width = (size.width - 28).clamp(0.0, 320.0);

    Widget row(String? tag, bool selected) => Semantics(
      key: Key(tag == null ? 'filter-tag-clear' : 'filter-tag-$tag'),
      container: true,
      button: true,
      selected: selected,
      child: Material(
        color: selected ? c.primaryContainer : Colors.transparent,
        borderRadius: BorderRadius.circular(KH5Radius.small),
        child: InkWell(
          borderRadius: BorderRadius.circular(KH5Radius.small),
          onTap: () => Navigator.of(context).pop(_TagPick(tag)),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: narrow ? 44 : 42),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: KH5Space.sm,
                vertical: KH5Space.xs,
              ),
              child: Row(
                children: [
                  tag == null
                      ? _Dot(Glyph.vault, c.blueC, c.onBlueC)
                      : _Dot(Glyph.tag, c.tealC, c.onTealC),
                  const SizedBox(width: KH5Space.md),
                  Expanded(
                    child: Text(
                      tag ?? '取消筛选',
                      style: text.bodyMedium?.copyWith(
                        fontWeight: KH5Type.medium,
                        color: selected ? c.onPrimaryContainer : null,
                      ),
                    ),
                  ),
                  if (selected)
                    GlyphIcon(
                      Glyph.check,
                      size: KH5Icon.medium,
                      color: c.onPrimaryContainer,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    final card = Material(
      key: const Key('tag-filter-dialog'),
      color: c.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(KH5Radius.large),
        side: BorderSide(color: c.outline),
      ),
      child: SizedBox(
        width: width,
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.all(KH5Space.lg),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 32),
                    child: Text(
                      '按标签筛选',
                      style: text.bodyMedium?.copyWith(
                        fontWeight: KH5Type.semibold,
                      ),
                    ),
                  ),
                  const SizedBox(height: KH5Space.sm),
                  if (searchable) ...[
                    TextField(
                      key: const Key('filter-tag-query'),
                      autofocus: true,
                      onChanged: (v) => setState(() => _query = v),
                      decoration: InputDecoration(
                        prefixIcon: const GlyphIcon(Glyph.search),
                        hintText: '搜索标签',
                        fillColor: c.container,
                      ),
                    ),
                    const SizedBox(height: KH5Space.sm),
                  ],
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.all(KH5Space.xs),
                      children: [
                        if (widget.current != null) row(null, false),
                        for (final t in matches) ...[
                          if (t != matches.first || widget.current != null)
                            const SizedBox(height: KH5Space.xs),
                          row(t, t == widget.current),
                        ],
                        if (matches.isEmpty)
                          Padding(
                            padding: const EdgeInsets.all(KH5Space.sm),
                            child: Text(
                              widget.tags.isEmpty ? '当前密码库没有标签' : '没有匹配的标签',
                              style: text.bodySmall,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Positioned(
              top: narrow ? 3 : 9,
              right: narrow ? 6 : 9,
              child: IconButton(
                key: const Key('tag-filter-close'),
                tooltip: '关闭标签筛选',
                onPressed: () => Navigator.of(context).pop(),
                style: IconButton.styleFrom(
                  fixedSize: Size.square(narrow ? 44 : 32),
                  minimumSize: Size.square(narrow ? 44 : 32),
                  padding: EdgeInsets.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(KH5Radius.small),
                  ),
                ),
                icon: GlyphIcon(Glyph.close, color: c.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ),
    );

    final anchor = widget.anchor;
    if (narrow || anchor == null) {
      return Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: size.height - 28),
          child: card,
        ),
      );
    }
    final left = (anchor.dx + KH5Space.sm).clamp(14.0, size.width - width - 14);
    final top = anchor.dy.clamp(14.0, size.height - 120);
    return Stack(
      children: [
        Positioned(
          left: left,
          top: top,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: size.height - top - 14),
            child: card,
          ),
        ),
      ],
    );
  }
}
