import '../entry_list_row.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';
import '../entry_avatar.dart';
import '../entry_presentation.dart';
import '../src/rust/api.dart' as core;
import 'entry_order.dart';
import 'vault_workspace_access.dart';

/// One content tree: narrow navigation, two panes and three panes are selected
/// by available space. No platform-specific page or duplicate business model.
class VaultWorkspacePage extends StatefulWidget {
  const VaultWorkspacePage({super.key, required this.access, required this.name,
    required this.onSwitch, required this.onLock});
  final VaultWorkspaceAccess access;
  final String name;
  final VoidCallback onSwitch, onLock;
  @override State<VaultWorkspacePage> createState() => _VaultWorkspacePageState();
}

class _VaultWorkspacePageState extends State<VaultWorkspacePage> {
  final search = TextEditingController();
  Timer? debounce;
  int request = 0;
  bool loading = true, navigation = false;
  String? error, selected, group, groupName;
  EntryOrder order = EntryOrder.title;
  bool descending = false;
  List<Map<String, dynamic>> entries = [];
  List<core.BridgeGroupSummary> groups = [];
  final List<String> recent = [];
  @override void initState() { super.initState(); load(); loadGroups(); }
  @override void dispose() { request++; debounce?.cancel(); search.dispose(); super.dispose(); }
  bool current(int token) => mounted && token == request && widget.access.active;
  Future<void> loadGroups() async {
    final result = <core.BridgeGroupSummary>[];
    BigInt? revision;
    try {
      while (true) {
        final page = await widget.access.groups(result.length);
        if (!mounted || !widget.access.active) return;
        revision ??= page.revision;
        if (page.revision != revision) throw StateError('Changed');
        result.addAll(page.groups);
        if (BigInt.from(result.length) >= page.total) break;
        if (page.groups.isEmpty || result.length >= 50000) throw StateError('Limit');
      }
      if (mounted) setState(() => groups = result);
    } catch (_) { if (mounted) setState(() => error = '无法读取分组，请重试。'); }
  }
  Future<void> load() async {
    final token = ++request;
    final query = search.text, selectedGroup = group;
    setState(() { loading = true; error = null; });
    try {
      final result = <Map<String, dynamic>>[];
      int? revision;
      while (true) {
        final page = await widget.access.entries(result.length, query: query, group: selectedGroup);
        if (!current(token)) return;
        revision ??= page.revision;
        if (page.revision != revision || page.epoch < 0) throw StateError('Changed');
        result.addAll(page.entries);
        if (result.length >= page.total) break;
        if (page.entries.isEmpty || result.length >= 50000) throw StateError('Limit');
      }
      orderEntries(result, order, descending, recent);
      if (current(token)) setState(() { entries = result; loading = false; });
    } catch (_) { if (current(token)) setState(() { loading = false; error = '无法读取条目，请重试。'; }); }
  }
  void select(String id) => setState(() {
    selected = id;
    recent.remove(id); recent.insert(0, id);
    if (recent.length > 100) recent.removeLast();
  });
  void chooseGroup(String? id, String? name) {
    setState(() { group = id; groupName = name; selected = null; navigation = false; search.clear(); });
    load();
  }
  void sort(EntryOrder next) => setState(() {
    if (order == next) { descending = !descending; } else {
      order = next; descending = next == EntryOrder.recent || next == EntryOrder.modified;
    }
    orderEntries(entries, order, descending, recent);
  });
  void showSettings() => showDialog<void>(context: context, builder: (_) => KDialog(
    child: Padding(padding: const EdgeInsets.all(24), child: FutureBuilder<core.BridgeVaultSettings>(
      future: widget.access.settings(), builder: (context, snapshot) {
        final data = snapshot.data;
        return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('密码库信息', style: KDesign.of(context).typography.dialogTitle),
          const SizedBox(height: 20),
          if (snapshot.hasError) const Text('无法读取密码库信息。')
          else if (data == null) const Center(child: CircularProgressIndicator())
          else ...[
            Text(data.name ?? widget.name), const SizedBox(height: 16),
            Text('回收站：${data.recycleBinEnabled == true ? '已开启' : '未开启'}'),
            const SizedBox(height: 12), Text('历史版本上限：${data.historyMaxItems ?? '不限'}'),
          ],
          const SizedBox(height: 20), Align(alignment: Alignment.centerRight,
            child: KTextAction(onPressed: () => Navigator.pop(context), child: const Text('完成'))),
        ]);
      },
    )),
  ));
  Widget navigationPane() {
    final d = KDesign.of(context);
    return ColoredBox(color: d.surface, child: ListView(padding: const EdgeInsets.all(12), children: [
      KItem(leading: const Icon(Icons.key_outlined), title: const Text('全部条目'), selected: group == null,
        onTap: () => chooseGroup(null, null)),
      const SizedBox(height: 16),
      for (final item in groups.where((g) => !g.recycled))
        Padding(padding: EdgeInsets.only(left: (item.depth * 12).clamp(0, 48).toDouble()), child: KItem(
          leading: Icon(item.recycleBin ? Icons.delete_outline : Icons.folder_outlined),
          title: Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis), selected: group == item.id,
          onTap: () => chooseGroup(item.id, item.name))),
      const Divider(height: 32),
      KItem(leading: const Icon(Icons.info_outline), title: const Text('密码库信息'), onTap: showSettings),
      KItem(leading: const Icon(Icons.folder_open_outlined), title: const Text('切换密码库'), onTap: widget.onSwitch),
    ]));
  }
  Widget listPane() {
    final d = KDesign.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(padding: const EdgeInsets.fromLTRB(16, 16, 8, 12), child: Row(children: [
        Expanded(child: KTextInput(controller: search,
          onChanged: (_) { debounce?.cancel(); debounce = Timer(const Duration(milliseconds: 250), load); },
          decoration: const InputDecoration(hintText: '搜索条目', prefixIcon: Icon(Icons.search, size: 20)))),
        KMenu<EntryOrder>(tooltip: '排序：${order.label}', icon: const Icon(Icons.sort, size: 20),
          onSelected: sort, itemBuilder: (_) => [for (final value in EntryOrder.values)
            KMenuItem(value: value, child: Row(children: [
              SizedBox(width: 24, child: value == order ? const Icon(Icons.check, size: 18) : null),
              Expanded(child: Text(value.label)),
              if (value == order) Icon(descending ? Icons.arrow_downward : Icons.arrow_upward, size: 18),
            ]))]),
      ])),
      if (error != null) Padding(padding: const EdgeInsets.all(16), child: Column(children: [
        Text(error!), KTextAction(onPressed: () { load(); loadGroups(); }, child: const Text('重试'))])),
      Expanded(child: loading ? const Center(child: CircularProgressIndicator()) : entries.isEmpty
        ? Center(child: Text(search.text.isEmpty ? '暂无条目' : '未找到条目', style: d.typography.body.copyWith(color: d.secondary)))
        : ListView.builder(padding: const EdgeInsets.symmetric(horizontal: 12), itemCount: entries.length,
          itemBuilder: (_, index) {
            final entry = entries[index];
            final title = entry['title'] as String? ?? '未命名条目';
            final username = entry['username'] as String? ?? '';
            final section = entryOrderGroup(entry, order, recent);
            final heading = index == 0 || entryOrderGroup(entries[index - 1], order, recent) != section;
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (heading) Padding(padding: const EdgeInsets.fromLTRB(12, 20, 12, 8),
                child: Text(section, style: d.typography.caption.copyWith(color: d.secondary))),
              EntryListRow(selected: selected == entry['id'], title: title, username: username,
                onTap: () => select(entry['id'] as String)),
            ]);
          })),
      Padding(padding: const EdgeInsets.all(16), child: Text('${entries.length} 个条目', style: d.typography.caption.copyWith(color: d.secondary))),
    ]);
  }
  Widget detailPane() => selected == null
      ? const Center(child: Text('选择条目查看详情'))
      : VaultEntryDetailPane(key: ValueKey(selected), access: widget.access, id: selected!,
          title: entries.where((e) => e['id'] == selected).firstOrNull?['title'] as String? ?? '条目');
  @override Widget build(BuildContext context) => LayoutBuilder(builder: (context, bounds) {
    final wide = bounds.maxWidth >= 1000, split = bounds.maxWidth >= 700;
    final detail = selected != null;
    final heading = !split && detail ? '条目' : navigation && !wide ? '密码库' : groupName ?? '全部条目';
    final back = !split && (detail || navigation);
    return PopScope(canPop: !back, onPopInvokedWithResult: (didPop, _) {
      if (!didPop) setState(() { if (detail) { selected = null; } else { navigation = false; } });
    }, child: Column(children: [
      Padding(padding: const EdgeInsets.fromLTRB(8, 4, 8, 4), child: Row(children: [
        KIconButton(tooltip: back ? '返回' : '密码库', icon: Icon(back ? Icons.arrow_back : Icons.menu),
          onPressed: () => setState(() { if (back && detail) { selected = null; } else { navigation = !navigation; } })),
        Expanded(child: Text(heading, maxLines: 1, overflow: TextOverflow.ellipsis, style: KDesign.of(context).typography.section)),
        KIconButton(tooltip: '锁定', onPressed: widget.onLock, icon: const Icon(Icons.lock_outline)),
      ])),
      const Divider(height: 1),
      Expanded(child: Row(children: [
        if (wide) ...[
          SizedBox(width: 236, child: navigationPane()),
          const VerticalDivider(width: 1),
        ],
        if (split) ...[
          SizedBox(width: 312, child: !wide && navigation ? navigationPane() : listPane()),
          const VerticalDivider(width: 1),
          Expanded(child: detailPane()),
        ] else Expanded(child: navigation ? navigationPane() : detail ? detailPane() : listPane()),
      ])),
    ]));
  });
}

class VaultEntryDetailPane extends StatefulWidget {
  const VaultEntryDetailPane({super.key, required this.access, required this.id, required this.title});
  final VaultWorkspaceAccess access;
  final String id, title;
  @override State<VaultEntryDetailPane> createState() => _VaultEntryDetailPaneState();
}
class _VaultEntryDetailPaneState extends State<VaultEntryDetailPane> {
  core.BridgeEntryDetail? detail;
  String? error;
  final Map<String, String> values = {};
  final Set<String> reading = {};
  final Map<String, Timer> timers = {};
  bool busy = true;
  @override void initState() { super.initState(); load(); }
  @override void dispose() { for (final timer in timers.values) { timer.cancel(); } values.clear(); super.dispose(); }
  Future<void> load() async {
    try {
      final result = await widget.access.detail(widget.id);
      if (!mounted || !widget.access.active) return;
      setState(() { detail = result; busy = false; error = null; });
      for (final field in result.fields.where((f) => !f.empty && (!f.protected || f.name == 'URL') && !isEntryPresentationField(f.name))) {
        unawaited(read(field));
      }
    } catch (_) { if (mounted && widget.access.active) setState(() { busy = false; error = '无法读取条目，请重试。'; }); }
  }
  Future<void> read(core.BridgeEntryField field) async {
    if (reading.contains(field.name) || detail == null) return;
    setState(() => reading.add(field.name));
    try {
      final value = await widget.access.field(widget.id, field.name, detail!.revision.toInt());
      if (!mounted || !widget.access.active) return;
      setState(() => values[field.name] = value);
      if (field.protected && field.name != 'URL') {
        timers[field.name]?.cancel();
        timers[field.name] = Timer(const Duration(seconds: 15), () {
          if (mounted) setState(() => values.remove(field.name));
        });
      }
    } catch (_) { if (mounted && widget.access.active) setState(() => error = '无法读取字段，请重试。'); }
    finally { if (mounted) setState(() => reading.remove(field.name)); }
  }
  String label(String field) => const {'UserName': '用户名', 'Password': '密码', 'URL': '网址', 'Notes': '备注'}[field] ?? field;
  Future<void> supplemental(bool history) async {
    final metadata = detail;
    if (metadata == null) return;
    // Dialog is bound to the same subtree; lock removes the route below.
    await showDialog<void>(context: context, builder: (_) => _EntryCollectionDialog(
      access: widget.access, id: widget.id, revision: metadata.revision.toInt(), history: history));
  }
  @override Widget build(BuildContext context) {
    final d = KDesign.of(context);
    if (busy) return const Center(child: CircularProgressIndicator());
    return SingleChildScrollView(padding: const EdgeInsets.all(24), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [EntryAvatar(title: widget.title, size: 48), const SizedBox(width: 16),
        Expanded(child: Text(widget.title, style: d.typography.pageTitle))]),
      const SizedBox(height: 24),
      if (error != null) ...[Text(error!, style: d.typography.body), KTextAction(onPressed: load, child: const Text('重试'))],
      if (detail != null) ...[
        if (detail!.location != null) Padding(padding: const EdgeInsets.only(bottom: 20), child: Text(detail!.location!.name, style: d.typography.caption.copyWith(color: d.secondary))),
        Container(clipBehavior: Clip.antiAlias, decoration: BoxDecoration(border: Border.all(color: d.separator), borderRadius: BorderRadius.circular(12)),
          child: Column(children: [
            for (final field in detail!.fields.where((f) => !f.empty && f.name != 'Title' && !isEntryPresentationField(f.name)))
              Column(children: [Padding(padding: const EdgeInsets.all(16), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(label(field.name), style: d.typography.caption.copyWith(color: d.accent)),
                  const SizedBox(height: 8),
                  Text(values[field.name] ?? (field.protected ? '••••••••' : '…'), style: d.typography.body),
                ])),
                if (field.protected && field.name != 'URL') KIconButton(tooltip: values.containsKey(field.name) ? '隐藏' : '显示',
                  onPressed: reading.contains(field.name) ? null : () {
                    if (values.containsKey(field.name)) { timers.remove(field.name)?.cancel(); setState(() => values.remove(field.name)); }
                    else { read(field); }
                  }, icon: Icon(values.containsKey(field.name) ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 20)),
              ])), const Divider(height: 1)]),
          ])),
        if (detail!.tags.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 20), child: Wrap(spacing: 8, runSpacing: 8,
          children: [for (final tag in detail!.tags) KTag(label: Text(tag))])),
        const SizedBox(height: 24),
        KItem(leading: const Icon(Icons.history), title: const Text('历史版本'), trailing: const Icon(Icons.chevron_right), onTap: () => supplemental(true)),
        KItem(leading: const Icon(Icons.attach_file), title: const Text('附件'), trailing: const Icon(Icons.chevron_right), onTap: () => supplemental(false)),
      ],
    ]));
  }
}

class _EntryCollectionDialog extends StatefulWidget {
  const _EntryCollectionDialog({required this.access, required this.id, required this.revision, required this.history});
  final VaultWorkspaceAccess access;
  final String id;
  final int revision;
  final bool history;
  @override State<_EntryCollectionDialog> createState() => _EntryCollectionDialogState();
}
class _EntryCollectionDialogState extends State<_EntryCollectionDialog> {
  final List<(String, String, int?)> items = [];
  core.BridgeHistoryDetail? version;
  final Map<String, String> versionValues = {};
  final Map<String, Timer> versionTimers = {};
  @override void dispose() { for (final timer in versionTimers.values) { timer.cancel(); } versionValues.clear(); super.dispose(); }
  int total = 0;
  bool busy = true;
  String? error;
  @override void initState() { super.initState(); load(); }
  Future<void> load() async {
    setState(() { busy = true; error = null; });
    try {
      if (widget.history) {
        final page = await widget.access.history(widget.id, widget.revision, items.length);
        if (!mounted || !widget.access.active) return;
        total = page.total.toInt();
        items.addAll(page.history.map((e) => (e.modified ?? '日期未知', '${e.fields} 个字段 · ${e.attachments} 个附件', e.index.toInt())));
      } else {
        final page = await widget.access.attachments(widget.id, widget.revision, items.length);
        if (!mounted || !widget.access.active) return;
        total = page.total.toInt();
        items.addAll(page.attachments.map((e) => (e.name, '${e.bytes} 字节', null)));
      }
    } catch (_) { if (mounted) error = '无法读取，请重试。'; }
    finally { if (mounted) setState(() => busy = false); }
  }
  Future<void> openVersion(int index) async {
    setState(() { busy = true; error = null; });
    try {
      final result = await widget.access.historyDetail(widget.id, widget.revision, index);
      if (mounted && widget.access.active) setState(() { version = result; versionValues.clear(); });
    } catch (_) { if (mounted) setState(() => error = '无法读取历史版本，请重试。'); }
    finally { if (mounted) setState(() => busy = false); }
  }
  Future<void> readVersion(core.BridgeEntryField field) async {
    final selected = version;
    if (selected == null) return;
    try {
      final value = await widget.access.historyField(widget.id, widget.revision, selected.index.toInt(), field.name);
      if (!mounted || !widget.access.active || version != selected) return;
      setState(() => versionValues[field.name] = value);
      versionTimers.remove(field.name)?.cancel();
      versionTimers[field.name] = Timer(const Duration(seconds: 15), () {
        if (mounted) setState(() => versionValues.remove(field.name));
      });
    } catch (_) { if (mounted) setState(() => error = '无法读取字段，请重试。'); }
  }
  @override Widget build(BuildContext context) => KDialog(child: SizedBox(width: 420, child: Padding(
    padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(widget.history ? '历史版本' : '附件', style: KDesign.of(context).typography.dialogTitle), const SizedBox(height: 16),
      Flexible(child: SingleChildScrollView(child: Column(children: [
        if (version != null) ...[
          KTextAction.icon(onPressed: () { for (final timer in versionTimers.values) { timer.cancel(); } setState(() { version = null; versionValues.clear(); }); },
            icon: const Icon(Icons.arrow_back), label: const Text('历史版本')),
          for (final field in version!.fields.where((f) => !f.empty && !isEntryPresentationField(f.name)))
            KItem(title: Text(const {'Title': '标题', 'UserName': '用户名', 'Password': '密码', 'URL': '网址', 'Notes': '备注'}[field.name] ?? field.name),
              subtitle: Text(versionValues[field.name] ?? (field.protected ? '••••••••' : '点击查看')),
              onTap: () { if (versionValues.containsKey(field.name)) { setState(() => versionValues.remove(field.name)); } else { readVersion(field); } }),
        ] else for (final item in items) KItem(title: Text(item.$1), subtitle: Text(item.$2),
          trailing: item.$3 == null ? null : const Icon(Icons.chevron_right),
          onTap: item.$3 == null || busy ? null : () => openVersion(item.$3!)),
        if (busy) const CircularProgressIndicator(),
        if (!busy && items.isEmpty && error == null) Text(widget.history ? '暂无历史版本' : '暂无附件'),
        if (error != null) Text(error!),
        if (!busy && version == null && (items.length < total || error != null)) KTextAction(onPressed: load, child: Text(error == null ? '加载更多' : '重试')),
      ]))),
      const SizedBox(height: 16), Align(alignment: Alignment.centerRight, child: KTextAction(onPressed: () => Navigator.pop(context), child: const Text('完成'))),
    ]))));
}
