import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';
import 'package:material_color_utilities/material_color_utilities.dart';

enum _EntryKind {
  login(Icons.key_rounded, 0xff1369ff),
  mail(Icons.mail_rounded, 0xff00ad73),
  network(Icons.wifi_rounded, 0xffed1762),
  workspace(Icons.groups_rounded, 0xff8341dd),
  note(Icons.sticky_note_2_rounded, 0xffff8200, lightInk: false),
  cloud(Icons.cloud_rounded, 0xff009dbd);

  const _EntryKind(this.icon, this.seed, {this.lightInk = true});

  final IconData icon;
  final int seed;
  final bool lightInk;

  (Color, Color) colors(KDesign design) {
    final palette = TonalPalette.fromHct(Hct.fromInt(seed));
    final strong = design.highContrast;
    final dark = design.brightness == Brightness.dark;
    if (dark || !lightInk) {
      return (
        Color(palette.get(strong ? 80 : 72)),
        Color(palette.get(strong ? 8 : 16)),
      );
    }
    return (Color(palette.get(strong ? 39 : 50)), Colors.white);
  }
}

class ListDraft extends StatefulWidget {
  const ListDraft({super.key});
  @override
  State<ListDraft> createState() => _ListDraftState();
}

class _ListDraftState extends State<ListDraft> {
  static const entries = [
    (
      id: 1,
      title: 'Apple',
      account: 'personal@example.invalid',
      group: '个人',
      kind: _EntryKind.login,
    ),
    (
      id: 2,
      title: 'GitHub',
      account: 'design-team',
      group: '工作',
      kind: _EntryKind.login,
    ),
    (
      id: 3,
      title: '工作邮箱',
      account: 'hello@example.invalid',
      group: '工作',
      kind: _EntryKind.mail,
    ),
    (
      id: 4,
      title: '家庭网络',
      account: 'Home Wi-Fi',
      group: '个人',
      kind: _EntryKind.network,
    ),
    (
      id: 5,
      title: '设计团队共享空间与项目资料',
      account: 'workspace@example.invalid',
      group: '工作',
      kind: _EntryKind.workspace,
    ),
    (
      id: 6,
      title: '旅行笔记',
      account: '行程与预订信息',
      group: '个人',
      kind: _EntryKind.note,
    ),
    (
      id: 7,
      title: '云服务',
      account: 'developer@example.invalid',
      group: '工作',
      kind: _EntryKind.cloud,
    ),
  ];
  final search = TextEditingController();
  final favorites = <int>{1, 2};
  int? selected = 2;
  bool favoritesOnly = false, descending = false;

  @override
  void dispose() { search.dispose(); super.dispose(); }

  void favorite(int id) => setState(() {
    if (!favorites.remove(id)) favorites.add(id);
  });

  Widget details(int id) {
    final entry = entries.firstWhere((e) => e.id == id);
    final d = KDesign.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        KNameAvatar(name: entry.title, size: 48),
        const SizedBox(height: 18),
        Text(entry.title, style: d.typography.section),
        const SizedBox(height: 6),
        Text(entry.group, style: d.typography.caption.copyWith(color: d.secondary)),
        const SizedBox(height: 28),
        Text('账号', style: d.typography.caption.copyWith(color: d.secondary)),
        const SizedBox(height: 6),
        SelectableText(entry.account, style: d.typography.body),
        const SizedBox(height: 24),
        Text('备注', style: d.typography.caption.copyWith(color: d.secondary)),
        const SizedBox(height: 6),
        Text('用于查看列表与详情的内容层次。', style: d.typography.body),
      ]),
    );
  }

  void open(int id, bool wide) {
    setState(() => selected = id);
    if (!wide) {
      showDialog<void>(context: context, builder: (context) => KDialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Flexible(child: details(id)),
            Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), child: Align(
              alignment: Alignment.centerRight,
              child: KButton('返回列表', onPressed: () => Navigator.pop(context)),
            )),
          ]),
        ),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = KDesign.of(context);
    final query = search.text.trim().toLowerCase();
    final visible = entries.where((e) =>
      (!favoritesOnly || favorites.contains(e.id)) &&
      '${e.title} ${e.account} ${e.group}'.toLowerCase().contains(query)).toList()
      ..sort((a, b) => descending ? b.title.compareTo(a.title) : a.title.compareTo(b.title));
    final active = visible.any((e) => e.id == selected) ? selected : null;
    return Theme(data: d.theme(), child: Material(color: d.surface,
      child: LayoutBuilder(builder: (context, constraints) {
        final wide = constraints.maxWidth >= 720;
        final list = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(padding: const EdgeInsets.fromLTRB(16, 16, 16, 8), child: KField(
            label: '', hint: '搜索条目', controller: search,
            onChanged: (_) => setState(() {}),
            trailing: search.text.isEmpty ? Icon(Icons.search, size: 18, color: d.secondary) :
              KIconButton(tooltip: '清除搜索', icon: const Icon(Icons.close, size: 18),
                onPressed: () => setState(search.clear)),
          )),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Row(children: [
            KButton('全部', kind: !favoritesOnly ? KButtonKind.tonal : KButtonKind.quiet,
              onPressed: () => setState(() => favoritesOnly = false)),
            const SizedBox(width: 4),
            KButton('收藏', kind: favoritesOnly ? KButtonKind.tonal : KButtonKind.quiet,
              onPressed: () => setState(() => favoritesOnly = true)),
            const Spacer(),
            KMenu<bool>(tooltip: '排序', icon: Icon(Icons.sort, size: 20, color: d.secondary),
              onSelected: (v) => setState(() => descending = v),
              itemBuilder: (_) => [
                KCheckedMenuItem(value: false, checked: !descending, child: const Text('名称升序')),
                KCheckedMenuItem(value: true, checked: descending, child: const Text('名称降序')),
              ],
            ),
          ])),
          Padding(padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
            child: Text('${visible.length} 个条目', style: d.typography.caption.copyWith(color: d.secondary))),
          Expanded(child: visible.isEmpty ? KContentState(
            title: '没有匹配的条目', description: '试试其他关键词，或查看全部条目。',
            action: KButton('查看全部', onPressed: () => setState(() {search.clear(); favoritesOnly = false;})),
          ) : ListView.builder(
            key: const PageStorageKey('list-draft-entries'),
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 16), itemCount: visible.length,
            itemBuilder: (context, index) {
              final entry = visible[index];
              final chosen = active == entry.id;
              return Padding(padding: const EdgeInsets.only(bottom: 2), child: KItem(
                key: ValueKey(entry.id), selected: chosen,
                selectedTileColor: d.navigationSelection,
                selectedColor: d.onNavigationSelection,
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                minTileHeight: d.profile == KProfile.desktop ? 64 : 76,
                horizontalTitleGap: 12,
                leading: KCategoryIcon(
                  icon: entry.kind.icon,
                  colors: entry.kind.colors(d),
                ),
                title: Text(entry.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(entry.account, maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (favorites.contains(entry.id)) Icon(Icons.star_rounded, size: 14,
                    color: chosen ? d.onNavigationSelection : d.secondary),
                  KMenu<String>(tooltip: '${entry.title}的操作',
                    icon: Icon(Icons.more_horiz, size: 18, color: chosen ? d.onNavigationSelection : d.secondary),
                    onSelected: (value) {
                      if (value == 'favorite') { favorite(entry.id); }
                      else { open(entry.id, wide); }
                    },
                    itemBuilder: (_) => [
                      const KMenuItem(value: 'open', child: Text('查看详情')),
                      KMenuItem(value: 'favorite', child: Text(favorites.contains(entry.id) ? '取消收藏' : '收藏')),
                    ],
                  ),
                ]),
                onTap: () => open(entry.id, wide),
              ));
            },
          )),
        ]);
        if (!wide) return list;
        return Row(children: [
          SizedBox(width: 360, child: list),
          VerticalDivider(width: 1, thickness: 1, color: d.separator),
          Expanded(child: active == null
            ? const KContentState(title: '选择一个条目', description: '在左侧查看并选择条目。')
            : details(active)),
        ]);
      }),
    ));
  }
}
