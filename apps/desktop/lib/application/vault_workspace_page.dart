import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../platform/composition.dart';
import '../preferences_dialog.dart';
import 'app_preferences.dart';
import '../password_generator.dart';
import '../bridge/totp.dart';
import '../entry_list_row.dart';
import '../entry_list_header.dart';
import '../vault_sidebar.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import '../entry_avatar.dart';
import '../entry_detail_layout.dart';
import '../vault_detail_field.dart';
import '../entry_presentation.dart';
import '../src/rust/api.dart' as core;
import 'entry_order.dart';
import 'vault_workspace_access.dart';
import 'vault_workspace_layout.dart';
import 'window_navigation.dart';
import 'workspace_entry_query.dart';

/// One content tree: narrow navigation, two panes and three panes are selected
/// by available space. No platform-specific page or duplicate business model.
class VaultWorkspacePage extends ConsumerStatefulWidget {
  const VaultWorkspacePage({
    super.key,
    required this.access,
    required this.name,
    required this.onSwitch,
    required this.onLock,
  });
  final VaultWorkspaceAccess access;
  final String name;
  final VoidCallback onSwitch, onLock;
  @override
  ConsumerState<VaultWorkspacePage> createState() => _VaultWorkspacePageState();
}

class _VaultWorkspacePageState extends ConsumerState<VaultWorkspacePage> {
  final search = TextEditingController();
  Timer? debounce, idle;
  int idleMinutes = 0;
  void activityPointer(PointerEvent event) {
    if (event is PointerDownEvent || event is PointerScrollEvent) activity();
  }

  bool activityKey(KeyEvent event) {
    activity();
    return false;
  }

  void activity() {
    if (!widget.access.active) return;
    idle?.cancel();
    idle = Timer(
      Duration(minutes: ref.read(appPreferencesProvider).idleMinutes),
      () {
        if (mounted && widget.access.active) widget.onLock();
      },
    );
  }

  int request = 0;
  bool loading = true, recentOnly = false, favoritesOnly = false;
  WindowNavigationController get navigationController =>
      ref.read(windowNavigationProvider.notifier);
  String? error, selected, group, groupName, tagFilter;
  EntryOrder order = EntryOrder.title;
  bool descending = false;
  String listDensity = 'standard';
  List<Map<String, dynamic>> entries = [];
  List<core.BridgeGroupSummary> groups = [];
  final collapsedGroups = <String>{};
  List<String> recent = const [];
  List<String> favorites = const [];
  @override
  void initState() {
    super.initState();
    GestureBinding.instance.pointerRouter.addGlobalRoute(activityPointer);
    HardwareKeyboard.instance.addHandler(activityKey);
    activity();
    load();
    loadGroups();
    refreshEntryMetadata();
  }

  @override
  void dispose() {
    request++;
    debounce?.cancel();
    idle?.cancel();
    GestureBinding.instance.pointerRouter.removeGlobalRoute(activityPointer);
    HardwareKeyboard.instance.removeHandler(activityKey);
    search.dispose();
    super.dispose();
  }

  bool current(int token) =>
      mounted && token == request && widget.access.active;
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
        if (page.groups.isEmpty || result.length >= 50000)
          throw StateError('Limit');
      }
      if (mounted) setState(() => groups = result);
    } catch (_) {
      if (mounted) setState(() => error = '无法读取分组，请重试。');
    }
  }

  Future<void> load() async {
    final token = ++request;
    final query = search.text, selectedGroup = group, selectedTag = tagFilter;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final result = await collectWorkspaceEntries(
        read: (offset) => widget.access.entries(
          offset, query: query, group: selectedGroup, tag: selectedTag,
        ),
        isCurrent: () => current(token),
        wanted: recentOnly ? recent.toSet() : favoritesOnly ? favorites.toSet() : null,
      );
      if (result == null) return;
      orderEntries(result, order, descending, recent);
      if (current(token))
        setState(() {
          entries = result;
          loading = false;
        });
    } catch (_) {
      if (current(token))
        setState(() {
          loading = false;
          error = '无法读取条目，请重试。';
        });
    }
  }

  Future<void> refreshEntryMetadata({String? record, String? toggle}) async {
    final access = widget.access;
    if (!access.canManageEntryMetadata) return;
    try {
      final value = await access.entryMetadata(record: record, toggle: toggle);
      if (!mounted || !access.active || !identical(access, widget.access)) return;
      setState(() {
        recent = value.recent;
        favorites = value.favorites;
        if (order == EntryOrder.recent) orderEntries(entries, order, descending, recent);
        if (favoritesOnly && selected != null && !favorites.contains(selected)) {
          selected = null;
          navigationController.showPane(NavigationPane.entries);
        }
      });
      if (favoritesOnly || recentOnly) await load();
    } catch (_) {
      if (toggle != null && mounted && access.active && identical(access, widget.access)) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const KToast(content: Text('无法更新收藏，请重试。')),
        );
      }
    }
  }

  void select(String id) {
    setState(() {
      selected = id;
      if (!widget.access.canManageEntryMetadata) {
        recent = [id, ...recent.where((value) => value != id)].take(50).toList();
      }
      navigationController.showContent(
        NavigationPane.detail, MediaQuery.sizeOf(context).width,
      );
    });
    unawaited(refreshEntryMetadata(record: id));
  }

  void chooseGroup(String? id, String? name) {
    setState(() {
      group = id;
      groupName = name;
      recentOnly = false;
      favoritesOnly = false;
      tagFilter = null;
      selected = null;
      navigationController.showContent(
        NavigationPane.entries, MediaQuery.sizeOf(context).width,
      );
      search.clear();
    });
    load();
  }

  void toggleRecent() {
    setState(() {
      recentOnly = !recentOnly;
      favoritesOnly = false;
      tagFilter = null;
      group = null;
      groupName = null;
      selected = null;
      navigationController.showPane(NavigationPane.entries);
    });
    load();
  }

  void toggleFavorites() {
    setState(() {
      favoritesOnly = !favoritesOnly;
      recentOnly = false;
      tagFilter = null;
      group = null;
      groupName = null;
      selected = null;
      navigationController.showPane(NavigationPane.entries);
    });
    load();
  }

  Future<void> filterByTag() async {
    final access = widget.access;
    final tag = await chooseVaultTag(context, tagFilter);
    if (!mounted || !access.active || !identical(access, widget.access) || tag == null) {
      return;
    }
    setState(() {
      tagFilter = tag.isEmpty ? null : tag;
      group = null;
      groupName = null;
      recentOnly = false;
      favoritesOnly = false;
      selected = null;
      search.clear();
      navigationController.showPane(NavigationPane.entries);
    });
    await load();
  }

  void sort(EntryOrder next) => setState(() {
    if (order == next) {
      descending = !descending;
    } else {
      order = next;
      descending = next == EntryOrder.recent || next == EntryOrder.modified;
    }
    orderEntries(entries, order, descending, recent);
  });
  void appSettings() => showDialog<AppPreferences>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PreferencesDialog(
      initial: ref.read(appPreferencesProvider),
      showRestoreOptions: false,
      showBackupOptions: false,
      save: ref.read(appPreferencesProvider.notifier).save,
    ),
  );
  void showSettings() => showDialog<void>(
    context: context,
    builder: (_) => KDialog(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: FutureBuilder<core.BridgeVaultSettings>(
          future: widget.access.settings(),
          builder: (context, snapshot) {
            final data = snapshot.data;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '密码库信息',
                  style: KDesign.of(context).typography.dialogTitle,
                ),
                const SizedBox(height: 20),
                if (snapshot.hasError)
                  const Text('无法读取密码库信息。')
                else if (data == null)
                  const Center(child: CircularProgressIndicator())
                else ...[
                  Text(data.name ?? widget.name),
                  const SizedBox(height: 16),
                  Text('回收站：${data.recycleBinEnabled == true ? '已开启' : '未开启'}'),
                  const SizedBox(height: 12),
                  Text('历史版本上限：${data.historyMaxItems ?? '不限'}'),
                ],
                const SizedBox(height: 20),
                Align(
                  alignment: Alignment.centerRight,
                  child: KTextAction(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('完成'),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
  Widget navigationPane(double width) {
    return ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainer,
      child: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          VaultSidebarItem(
            leading: const Icon(Icons.key_outlined),
            title: const Text('全部条目'),
            selected: group == null && !recentOnly && !favoritesOnly && tagFilter == null,
            onTap: () => chooseGroup(null, null),
          ),
          if (widget.access.canManageEntryMetadata)
            VaultFavoriteEntriesItem(
              selected: favoritesOnly,
              count: favorites.length,
              onTap: toggleFavorites,
            ),
          VaultRecentEntriesItem(
            selected: recentOnly,
            count: recent.length,
            onTap: toggleRecent,
          ),
          VaultTagFilterItem(tag: tagFilter, onTap: filterByTag),
          const SizedBox(height: 8),
          const Divider(height: 1),
          const SizedBox(height: 8),
          for (final item in visibleSidebarGroups(
            groups,
            depthOf: (item) => item.depth,
            collapsed: (item) => collapsedGroups.contains(item.id),
          ).where((item) => !item.recycled))
            VaultSidebarItem(
              key: ValueKey('group-${item.id}'),
              groupIndent: sidebarGroupIndent(item.depth, width),
              leading: item.hasChildren
                  ? KIconButton(
                      tooltip: collapsedGroups.contains(item.id) ? '展开分组' : '折叠分组',
                      onPressed: () => setState(() {
                        if (!collapsedGroups.add(item.id)) {
                          collapsedGroups.remove(item.id);
                        }
                      }),
                      icon: Icon(
                        collapsedGroups.contains(item.id)
                            ? Icons.chevron_right
                            : Icons.expand_more,
                        size: 18,
                      ),
                    )
                  : SizedBox(
                      width: 36,
                      child: Icon(
                        item.recycleBin ? Icons.delete_outline : Icons.folder_outlined,
                        size: 18,
                      ),
                    ),
              title: KTooltip(
                message: item.path,
                child: Text(
                  item.name.isEmpty ? '密码库' : item.name,
                  style: item.parent == null
                      ? const TextStyle(fontWeight: FontWeight.w500)
                      : null,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              selected: group == item.id,
              onTap: () => chooseGroup(item.id, item.name),
            ),
          const Divider(height: 32),
          if (ref.watch(platformServicesProvider).preferences != null)
            KItem(
              leading: const Icon(Icons.settings_outlined),
              title: const Text('设置'),
              onTap: appSettings,
            ),
          KItem(
            leading: const Icon(Icons.info_outline),
            title: const Text('密码库信息'),
            onTap: showSettings,
          ),
          KItem(
            leading: const Icon(Icons.folder_open_outlined),
            title: const Text('切换密码库'),
            onTap: widget.onSwitch,
          ),
        ],
      ),
    );
  }

  Widget listPane() {
    final d = KDesign.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        EntryListHeader(
          title: search.text.isNotEmpty
              ? '搜索结果'
              : favoritesOnly ? '收藏' : recentOnly ? '最近使用' : tagFilter != null ? '标签条目' : group == null ? '全部条目' : '分组条目',
          search: search,
          onSearch: (_) {
            debounce?.cancel();
            debounce = Timer(const Duration(milliseconds: 250), load);
          },
          order: order,
          descending: descending,
          onSort: sort,
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                Text(error!),
                KTextAction(
                  onPressed: () {
                    load();
                    loadGroups();
                  },
                  child: const Text('重试'),
                ),
              ],
            ),
          ),
        Expanded(
          child: loading
              ? const Center(child: CircularProgressIndicator())
              : entries.isEmpty
              ? Center(
                  child: Text(
                    search.text.isEmpty ? '暂无条目' : '未找到条目',
                    style: d.typography.body.copyWith(color: d.secondary),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  itemCount: entries.length,
                  itemBuilder: (_, index) {
                    final entry = entries[index];
                    final title = entry['title'] as String? ?? '未命名条目';
                    final username = entry['username'] as String? ?? '';
                    final section = entryOrderGroup(entry, order, recent);
                    final heading =
                        index == 0 ||
                        entryOrderGroup(entries[index - 1], order, recent) !=
                            section;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (heading)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 20, 12, 8),
                            child: Text(
                              section,
                              style: d.typography.caption.copyWith(
                                color: d.secondary,
                              ),
                            ),
                          ),
                        EntryListRow(
                          selected: selected == entry['id'],
                          title: title,
                          username: username,
                          leading: EntryAvatar(
                            title: title,
                            username: username,
                            entryType: entry['entryType'] as String?,
                            size: d.metrics.workspaceRowIcon,
                          ),
                          compact: listDensity == 'compact',
                          onTap: () => select(entry['id'] as String),
                        ),
                      ],
                    );
                  },
                ),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            '${entries.length} 个条目',
            style: d.typography.caption.copyWith(color: d.secondary),
          ),
        ),
      ],
    );
  }

  List<String> entryLocationSegments(String id) {
    final index = {for (final group in groups) group.id: group};
    final names = <String>[];
    final seen = <String>{};
    String? current = id;
    while (current != null && seen.add(current)) {
      final group = index[current];
      if (group == null || group.name.trim().isEmpty) return const [];
      names.add(group.name.trim());
      current = group.parent;
    }
    return current == null ? names.reversed.toList(growable: false) : const [];
  }

  Widget detailPane() {
    final id = selected;
    if (id == null) return const Center(child: Text('选择条目查看详情'));
    final summary = entries.where((entry) => entry['id'] == id).firstOrNull;
    return VaultEntryDetailPane(
      key: ValueKey(id),
      access: widget.access,
      id: id,
      title: summary?['title'] as String? ?? '条目',
      locationSegments: entryLocationSegments,
      favorite: favorites.contains(id),
      onToggleFavorite: widget.access.canManageEntryMetadata
          ? () => unawaited(refreshEntryMetadata(toggle: id))
          : null,
      username: summary?['username'] as String?,
      entryType: summary?['entryType'] as String?,
      modifiedAt: summary?['modifiedAt'] as int?,
    );
  }

  @override
  Widget build(BuildContext context) {
    final preferences = ref.watch(appPreferencesProvider);
    final navigation = ref.watch(windowNavigationProvider);
    listDensity = preferences.listDensity;
    if (preferences.idleMinutes != idleMinutes) {
      idleMinutes = preferences.idleMinutes;
      activity();
    }
    return LayoutBuilder(
      builder: (context, bounds) {
        final layout = VaultWorkspaceLayout(bounds.maxWidth);
        final panes = layout.visiblePanes(
          navigation,
          hasSelection: selected != null,
        );
        final back = layout.narrow && navigation.pane != NavigationPane.entries;
        final heading = layout.narrow && panes.detail
            ? '条目'
            : layout.narrow && panes.sidebar
            ? '密码库'
            : groupName ?? '全部条目';
        void showEntries() => navigationController.showPane(NavigationPane.entries);
        return PopScope(
          canPop: !back,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && back) showEntries();
          },
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
                child: Row(
                  children: [
                    KIconButton(
                      tooltip: back ? '返回' : '密码库',
                      icon: Icon(back ? Icons.arrow_back : Icons.menu),
                      onPressed: back
                          ? showEntries
                          : () => navigationController.toggleSidebar(
                              layout.width,
                              hasSelection: selected != null,
                              threeColumnMin: layout.threeColumnMinimum,
                            ),
                    ),
                    Expanded(
                      child: Text(
                        heading,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: KDesign.of(context).typography.section,
                      ),
                    ),
                    KIconButton(
                      tooltip: '锁定',
                      onPressed: widget.onLock,
                      icon: const Icon(Icons.lock_outline),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: VaultWorkspacePanes(
                  sidebar: panes.sidebar
                      ? SizedBox(
                          width: layout.narrow ? layout.width : layout.sidebarWidth,
                          child: navigationPane(layout.sidebarWidth),
                        )
                      : null,
                  entries: panes.entries
                      ? SizedBox(
                          width: layout.listPaneWidth(
                            VaultWorkspaceLayout.defaultListWidth,
                            sidebarVisible: panes.sidebar,
                          ),
                          child: listPane(),
                        )
                      : null,
                  detail: panes.detail ? detailPane() : null,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class VaultEntryDetailPane extends StatefulWidget {
  const VaultEntryDetailPane({
    super.key,
    required this.access,
    required this.id,
    required this.title,
    this.entryType,
    this.username,
    this.locationSegments,
    this.favorite = false,
    this.onToggleFavorite,
    this.modifiedAt,
  });
  final VaultWorkspaceAccess access;
  final String id, title;
  final String? entryType, username;
  final List<String> Function(String)? locationSegments;
  final bool favorite;
  final VoidCallback? onToggleFavorite;
  final int? modifiedAt;
  @override
  State<VaultEntryDetailPane> createState() => _VaultEntryDetailPaneState();
}

class _VaultEntryDetailPaneState extends State<VaultEntryDetailPane> {
  core.BridgeEntryDetail? detail;
  String? error;
  final Map<String, String> values = {};
  final Set<String> reading = {};
  final Map<String, Timer> timers = {};
  bool busy = true;
  bool openingWebsite = false;
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    for (final timer in timers.values) {
      timer.cancel();
    }
    values.clear();
    super.dispose();
  }

  Future<void> load() async {
    try {
      final result = await widget.access.detail(widget.id);
      if (!mounted || !widget.access.active) return;
      setState(() {
        detail = result;
        busy = false;
        error = null;
      });
      for (final field in result.fields.where(
        (f) =>
            !f.empty &&
            (!f.protected || f.name == 'URL') &&
            !isEntryPresentationField(f.name),
      )) {
        unawaited(read(field));
      }
    } catch (_) {
      if (mounted && widget.access.active)
        setState(() {
          busy = false;
          error = '无法读取条目，请重试。';
        });
    }
  }

  Future<void> read(core.BridgeEntryField field) async {
    if (reading.contains(field.name) || detail == null) return;
    setState(() => reading.add(field.name));
    try {
      final value = await widget.access.field(
        widget.id,
        field.name,
        detail!.revision.toInt(),
      );
      if (!mounted || !widget.access.active) return;
      setState(() => values[field.name] = value);
      if (field.protected && field.name != 'URL') {
        timers[field.name]?.cancel();
        timers[field.name] = Timer(const Duration(seconds: 15), () {
          if (mounted) setState(() => values.remove(field.name));
        });
      }
    } catch (_) {
      if (mounted && widget.access.active)
        setState(() => error = '无法读取字段，请重试。');
    } finally {
      if (mounted) setState(() => reading.remove(field.name));
    }
  }

  Future<void> copy(core.BridgeEntryField field) async {
    try {
      final copied = await widget.access.copyField(
        widget.id,
        field.name,
        detail!.revision.toInt(),
      );
      if (!mounted || !widget.access.active) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(KToast(content: Text(copied ? '已复制' : '未能复制，请重试。')));
    } catch (_) {
      if (mounted && widget.access.active) setState(() => error = '未能复制，请重试。');
    }
  }

  void generator() {
    final metadata = detail;
    if (metadata == null) return;
    showDialog<void>(
      context: context,
      builder: (_) => KDialog(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: PasswordGenerator(
            inline: true,
            showUseAction: false,
            generate: (options) =>
                widget.access.generate(metadata.revision.toInt(), options),
            copy: widget.access.canCopy ? widget.access.copyGenerated : null,
            onGenerated: (_) {},
            onBusyChanged: (_) {},
          ),
        ),
      ),
    );
  }

  Future<void> openWebsite() async {
    if (openingWebsite || detail == null) return;
    setState(() => openingWebsite = true);
    try {
      final opened = await widget.access.openWebsite(
        widget.id,
        detail!.revision.toInt(),
      );
      if (!opened && mounted && widget.access.active)
        setState(() => error = '无法打开网址，请检查网址是否完整。');
    } catch (_) {
      if (mounted && widget.access.active)
        setState(() => error = '无法打开网址，请重试。');
    } finally {
      if (mounted) setState(() => openingWebsite = false);
    }
  }

  Widget fieldRow(core.BridgeEntryField field) {
    final name = field.name;
    final value = values[name];
    return VaultDetailField(
      name: name,
      label: label(name),
      protected: field.protected,
      publicValue: value,
      revealedValue: field.protected ? value : null,
      showToggle: field.protected && name != 'URL',
      onToggle: reading.contains(name)
          ? null
          : () {
              if (value == null) {
                read(field);
              } else {
                timers.remove(name)?.cancel();
                setState(() => values.remove(name));
              }
            },
      showWebsite: name == 'URL' && widget.access.canOpenWebsite,
      onOpenWebsite: openingWebsite ? null : openWebsite,
      onCopy: widget.access.canCopy ? () => copy(field) : null,
    );
  }

  String label(String field) =>
      const {
        'UserName': '用户名',
        'Password': '密码',
        'URL': '网址',
        'Notes': '备注',
      }[field] ??
      field;
  Future<void> supplemental(bool history) async {
    final metadata = detail;
    if (metadata == null) return;
    // Dialog is bound to the same subtree; lock removes the route below.
    await showDialog<void>(
      context: context,
      builder: (_) => _EntryCollectionDialog(
        access: widget.access,
        id: widget.id,
        revision: metadata.revision.toInt(),
        history: history,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (busy) return const Center(child: CircularProgressIndicator());
    final metadata = detail;
    final fields = metadata?.fields.where(
      (field) =>
          !field.empty &&
          field.name != 'Title' &&
          field.name != 'otp' &&
          !isEntryPresentationField(field.name),
    );
    final location = metadata?.location;
    return EntryDetailSurface(
      children: [
        KDetailHeader(
          title: widget.title,
          subtitle: location?.name,
          locationSegments: location == null
              ? const []
              : widget.locationSegments?.call(location.group) ?? const [],
          leading: EntryAvatar(
            title: widget.title,
            username: widget.username,
            entryType: widget.entryType,
            size: 40,
          ),
          actions: Wrap(
            spacing: KSpace.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (widget.onToggleFavorite != null)
                KIconButton(
                  key: const Key('favorite-entry'),
                  tooltip: widget.favorite ? '取消收藏' : '收藏',
                  onPressed: widget.onToggleFavorite,
                  icon: Icon(widget.favorite ? Icons.star : Icons.star_border),
                ),
              EntryDetailMoreMenu(
            enabled: metadata != null,
            onSelected: (value) {
              switch (value) {
                case 'attachments':
                  supplemental(false);
                case 'history':
                  supplemental(true);
                case 'generate':
                  generator();
              }
            },
            itemBuilder: (_) => const [
              KMenuItem(value: 'attachments', child: Text('附件…')),
              KMenuItem(value: 'history', child: Text('历史记录…')),
              KMenuItem(value: 'generate', child: Text('生成密码')),
            ],
          ),
            ],
          ),
        ),
        if (error case final message?) ...[
          KNotice(
            message,
            kind: KNoticeKind.error,
            action: KButton('重试', kind: KButtonKind.quiet, onPressed: load),
          ),
          const SizedBox(height: KSpace.fieldGap),
        ],
        if (metadata != null && fields != null) ...[
          if (metadata.fields.any((field) => field.name == 'otp' && !field.empty))
            _TotpView(
              access: widget.access,
              id: widget.id,
              revision: metadata.revision.toInt(),
            ),
          EntryDetailSections<core.BridgeEntryField>(
            fields: fields,
            nameOf: (field) => field.name,
            buildField: fieldRow,
            isLogin: widget.entryType == 'login',
          ),
          if (metadata.tags.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: KSpace.lg),
              child: Wrap(
                spacing: KSpace.sm,
                runSpacing: KSpace.sm,
                children: [
                  for (final tag in metadata.tags) KTag(label: Text(tag)),
                ],
              ),
            ),
          EntryDetailModified(widget.modifiedAt),
        ],
      ],
    );
  }
}

class _EntryCollectionDialog extends StatefulWidget {
  const _EntryCollectionDialog({
    required this.access,
    required this.id,
    required this.revision,
    required this.history,
  });
  final VaultWorkspaceAccess access;
  final String id;
  final int revision;
  final bool history;
  @override
  State<_EntryCollectionDialog> createState() => _EntryCollectionDialogState();
}

class _EntryCollectionDialogState extends State<_EntryCollectionDialog> {
  final List<(String, String, int?, bool)> items = [];
  String? previewName, previewText;
  core.BridgeHistoryDetail? version;
  final Map<String, String> versionValues = {};
  final Map<String, Timer> versionTimers = {};
  @override
  void dispose() {
    for (final timer in versionTimers.values) {
      timer.cancel();
    }
    versionValues.clear();
    previewText = null;
    super.dispose();
  }

  int total = 0;
  bool busy = true;
  String? error;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (widget.history) {
        final page = await widget.access.history(
          widget.id,
          widget.revision,
          items.length,
        );
        if (!mounted || !widget.access.active) return;
        total = page.total.toInt();
        items.addAll(
          page.history.map(
            (e) => (
              e.modified ?? '日期未知',
              '${e.fields} 个字段 · ${e.attachments} 个附件',
              e.index.toInt(),
              false,
            ),
          ),
        );
      } else {
        final page = await widget.access.attachments(
          widget.id,
          widget.revision,
          items.length,
        );
        if (!mounted || !widget.access.active) return;
        total = page.total.toInt();
        items.addAll(
          page.attachments.map(
            (e) => (
              e.name,
              '${e.bytes} 字节',
              null,
              e.bytes <= BigInt.from(256 * 1024) &&
                  const {
                    'txt',
                    'md',
                    'csv',
                    'json',
                    'xml',
                    'yaml',
                    'yml',
                    'ini',
                    'conf',
                    'log',
                  }.contains(e.name.split('.').last.toLowerCase()),
            ),
          ),
        );
      }
    } catch (_) {
      if (mounted) error = '无法读取，请重试。';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> preview(String name) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final text = await widget.access.previewAttachment(
        widget.id,
        widget.revision,
        name,
      );
      if (mounted && widget.access.active)
        setState(() {
          previewName = name;
          previewText = text;
        });
    } catch (_) {
      if (mounted) setState(() => error = '无法预览这个附件。');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> copyHistory(core.BridgeEntryField field) async {
    try {
      final copied = await widget.access.copyHistoryField(
        widget.id,
        widget.revision,
        version!.index.toInt(),
        field.name,
      );
      if (mounted && widget.access.active)
        ScaffoldMessenger.of(context)
            .showSnackBar(KToast(content: Text(copied ? '已复制' : '未能复制，请重试。')));
    } catch (_) {
      if (mounted) setState(() => error = '未能复制，请重试。');
    }
  }

  Future<void> openVersion(int index) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await widget.access.historyDetail(
        widget.id,
        widget.revision,
        index,
      );
      if (mounted && widget.access.active)
        setState(() {
          version = result;
          versionValues.clear();
        });
    } catch (_) {
      if (mounted) setState(() => error = '无法读取历史版本，请重试。');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> readVersion(core.BridgeEntryField field) async {
    final selected = version;
    if (selected == null) return;
    try {
      final value = await widget.access.historyField(
        widget.id,
        widget.revision,
        selected.index.toInt(),
        field.name,
      );
      if (!mounted || !widget.access.active || version != selected) return;
      setState(() => versionValues[field.name] = value);
      versionTimers.remove(field.name)?.cancel();
      versionTimers[field.name] = Timer(const Duration(seconds: 15), () {
        if (mounted) setState(() => versionValues.remove(field.name));
      });
    } catch (_) {
      if (mounted) setState(() => error = '无法读取字段，请重试。');
    }
  }

  @override
  Widget build(BuildContext context) => KDialog(
    child: SizedBox(
      width: 420,
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.history ? '历史版本' : '附件',
              style: KDesign.of(context).typography.dialogTitle,
            ),
            const SizedBox(height: 16),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    if (previewName != null) ...[
                      KTextAction.icon(
                        onPressed: () => setState(() {
                          previewName = null;
                          previewText = null;
                        }),
                        icon: const Icon(Icons.arrow_back),
                        label: const Text('附件'),
                      ),
                      Text(
                        previewName!,
                        style: KDesign.of(context).typography.section,
                      ),
                      const SizedBox(height: 12),
                      Text(previewText ?? ''),
                    ] else if (version != null) ...[
                      KTextAction.icon(
                        onPressed: () {
                          for (final timer in versionTimers.values) {
                            timer.cancel();
                          }
                          setState(() {
                            version = null;
                            versionValues.clear();
                          });
                        },
                        icon: const Icon(Icons.arrow_back),
                        label: const Text('历史版本'),
                      ),
                      for (final field in version!.fields.where(
                        (f) => !f.empty && !isEntryPresentationField(f.name),
                      ))
                        KItem(
                          title: Text(
                            const {
                                  'Title': '标题',
                                  'UserName': '用户名',
                                  'Password': '密码',
                                  'URL': '网址',
                                  'Notes': '备注',
                                }[field.name] ??
                                field.name,
                          ),
                          subtitle: Text(
                            versionValues[field.name] ??
                                (field.protected ? '••••••••' : '点击查看'),
                          ),
                          trailing: widget.access.canCopy
                              ? KIconButton(
                                  tooltip: '复制',
                                  icon: const Icon(Icons.copy_outlined),
                                  onPressed: () => copyHistory(field),
                                )
                              : null,
                          onTap: () {
                            if (versionValues.containsKey(field.name)) {
                              setState(() => versionValues.remove(field.name));
                            } else {
                              readVersion(field);
                            }
                          },
                        ),
                    ] else
                      for (final item in items)
                        KItem(
                          title: Text(item.$1),
                          subtitle: Text(item.$2),
                          trailing: item.$3 == null && !item.$4
                              ? null
                              : const Icon(Icons.chevron_right),
                          onTap: busy
                              ? null
                              : item.$3 != null
                              ? () => openVersion(item.$3!)
                              : item.$4
                              ? () => preview(item.$1)
                              : null,
                        ),
                    if (busy) const CircularProgressIndicator(),
                    if (!busy && items.isEmpty && error == null)
                      Text(widget.history ? '暂无历史版本' : '暂无附件'),
                    if (error != null) Text(error!),
                    if (!busy &&
                        version == null &&
                        previewName == null &&
                        (items.length < total || error != null))
                      KTextAction(
                        onPressed: load,
                        child: Text(error == null ? '加载更多' : '重试'),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Align(
              alignment: Alignment.centerRight,
              child: KTextAction(
                onPressed: () => Navigator.pop(context),
                child: const Text('完成'),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _TotpView extends StatefulWidget {
  const _TotpView({
    required this.access,
    required this.id,
    required this.revision,
  });
  final VaultWorkspaceAccess access;
  final String id;
  final int revision;
  @override
  State<_TotpView> createState() => _TotpViewState();
}

class _TotpViewState extends State<_TotpView> {
  EntryTotp? value;
  Timer? clock;
  bool reading = false;
  String? error;
  int get now => DateTime.now().millisecondsSinceEpoch ~/ 1000;
  @override
  void initState() {
    super.initState();
    refresh();
    clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || !widget.access.active) return;
      if (value != null && !value!.validAt(now)) {
        setState(() => value = null);
        refresh();
      } else if (value != null) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    clock?.cancel();
    value = null;
    super.dispose();
  }

  Future<void> refresh() async {
    if (reading) return;
    reading = true;
    try {
      final result = await widget.access.totp(widget.id, widget.revision);
      if (mounted && widget.access.active)
        setState(() {
          value = result;
          error = result == null ? '无法生成一次性密码。' : null;
        });
    } catch (_) {
      if (mounted && widget.access.active)
        setState(() => error = '无法生成一次性密码，请重试。');
    } finally {
      reading = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = KDesign.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('一次性密码', style: d.typography.caption.copyWith(color: d.accent)),
          const SizedBox(height: 8),
          if (value != null && value!.validAt(now)) ...[
            Row(
              children: [
                Expanded(
                  child: Text(value!.code, style: d.typography.pageTitle),
                ),
                if (widget.access.canCopy)
                  KIconButton(
                    tooltip: '复制一次性密码',
                    icon: const Icon(Icons.copy_outlined),
                    onPressed: () async {
                      try {
                        final copied = await widget.access.copyTotp(
                          widget.id,
                          widget.revision,
                        );
                        if (mounted && widget.access.active)
                          ScaffoldMessenger.of(context).showSnackBar(
                            KToast(content: Text(copied ? '已复制' : '未能复制，请重试。')),
                          );
                      } catch (_) {
                        if (mounted) setState(() => error = '未能复制，请重试。');
                      }
                    },
                  ),
              ],
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: value!.remainingAt(now) / value!.period,
            ),
          ] else if (error != null)
            KTextAction(onPressed: refresh, child: Text(error!))
          else
            const CircularProgressIndicator(),
        ],
      ),
    );
  }
}
