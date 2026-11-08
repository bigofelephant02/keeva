import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../platform/composition.dart';
import '../preferences_dialog.dart';
import 'app_preferences.dart';
import '../password_generator.dart';
import '../bridge/totp.dart';
import '../bridge/entry_detail.dart' show decodeEntryIcon;
import '../entry_list_row.dart';
import '../entry_list_header.dart';
import '../vault_sidebar.dart';
import '../vault_settings_dialog.dart';
import '../history_dialog.dart';
import '../attachments_dialog.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import '../entry_avatar.dart';
import '../entry_totp_panel.dart';
import '../entry_detail_layout.dart';
import '../vault_detail_field.dart';
import '../entry_presentation.dart';
import '../src/rust/api.dart' as core;
import 'entry_order.dart';
import 'entry_shortcuts.dart';
import 'action_registry.dart';
import 'manual_backup_flow.dart';
import '../bridge/manual_backup.dart';
import 'vault_workspace_access.dart';
import 'vault_navigation_location.dart';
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
    required this.onOpen,
    required this.onLock,
  });
  final VaultWorkspaceAccess access;
  final String name;
  final VoidCallback onSwitch, onOpen, onLock;
  @override
  ConsumerState<VaultWorkspacePage> createState() => _VaultWorkspacePageState();
}

class _VaultWorkspacePageState extends ConsumerState<VaultWorkspacePage> {
  final search = TextEditingController();
  final searchFocus = FocusNode(debugLabel: 'workspace-entry-search');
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

  int request = 0, offset = 0, total = 0;
  bool settingsOpen = false, backingUp = false;
  late final workspaceCommands = ActionRegistry({
    AppCommand.find: CommandBinding(
      enabled: () => workspaceCurrent,
      execute: focusSearch,
    ),
    AppCommand.open: CommandBinding(
      enabled: () => workspaceCurrent,
      execute: () => widget.onOpen(),
    ),
    AppCommand.openRecent: CommandBinding(
      enabled: () => mounted && widget.access.active,
      execute: () => widget.onSwitch(),
    ),
    AppCommand.lock: CommandBinding(
      enabled: () => mounted && widget.access.active,
      execute: () => widget.onLock(),
    ),
    AppCommand.settings: CommandBinding(
      enabled: () => mounted && widget.access.active &&
          ref.read(platformServicesProvider).preferences != null,
      execute: appSettings,
    ),
    AppCommand.vaultSettings: CommandBinding(
      enabled: () => mounted && widget.access.active && !settingsOpen,
      execute: showSettings,
    ),
    AppCommand.toggleSidebar: CommandBinding(
      enabled: () => mounted && widget.access.active,
      execute: toggleSidebar,
    ),
    AppCommand.manualBackup: CommandBinding(
      enabled: () => mounted && widget.access.active && !backingUp &&
          ref.read(platformServicesProvider).manualBackupAccess != null,
      execute: manualBackup,
    ),
  });
  bool navigationChosen = false;
  Future<void> navigationWrite = Future.value();
  bool loading = true, recentOnly = false, favoritesOnly = false;
  WindowNavigationController get navigationController =>
      ref.read(windowNavigationProvider.notifier);
  String? error, selected, group, tagFilter;
  ({String id, Uint8List bytes})? selectedIcon;

  void updateSelectedIcon(String id, Uint8List? bytes) {
    if (!mounted || selected != id || !widget.access.active) return;
    final previous = selectedIcon;
    if (previous != null) unawaited(MemoryImage(previous.bytes).evict());
    setState(() => selectedIcon = bytes == null ? null : (id: id, bytes: bytes));
  }
  EntryOrder order = EntryOrder.title;
  bool descending = false;
  String listDensity = 'standard';
  List<Map<String, dynamic>> entries = [];
  List<core.BridgeGroupSummary> groups = [];
  final collapsedGroups = <String>{};
  List<String> recent = const [], displayedRecent = const [];
  List<String> favorites = const [];
  @override
  void initState() {
    super.initState();
    GestureBinding.instance.pointerRouter.addGlobalRoute(activityPointer);
    HardwareKeyboard.instance.addHandler(activityKey);
    activity();
    unawaited(initializeWorkspace());
  }

  Future<void> initializeWorkspace() async {
    final access = widget.access;
    final groupsLoaded = loadGroups();
    final metadataLoaded = refreshEntryMetadata();
    if (ref.read(appPreferencesProvider).restoreNavigation) {
      try {
        final location = await access.navigationLocation();
        await groupsLoaded;
        if (mounted && access.active && !navigationChosen &&
            search.text.isEmpty && location != null) {
          final match = groups.where((item) => item.id == location.group).firstOrNull;
          setState(() {
            group = match?.id;
            favoritesOnly = location.section == VaultNavigationSection.favorites;
            recentOnly = location.section == VaultNavigationSection.recent;
          });
        }
      } catch (_) {
        // Local presentation state is optional.
      }
    }
    await metadataLoaded;
    if (mounted && access.active && !navigationChosen) await load();
  }

  void rememberNavigation() {
    navigationChosen = true;
    if (!ref.read(appPreferencesProvider).restoreNavigation) return;
    final access = widget.access;
    final location = VaultNavigationLocation.fromView(
      group: group,
      favorites: favoritesOnly,
      recent: recentOnly,
    );
    navigationWrite = navigationWrite.then((_) async {
      if (access.active) await access.rememberNavigation(location);
    }).catchError((Object _) {});
  }

  @override
  void dispose() {
    request++;
    debounce?.cancel();
    idle?.cancel();
    GestureBinding.instance.pointerRouter.removeGlobalRoute(activityPointer);
    HardwareKeyboard.instance.removeHandler(activityKey);
    if (selectedIcon case final icon?) {
      unawaited(MemoryImage(icon.bytes).evict());
    }
    searchFocus.dispose();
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

  Future<void> load([int next = 0]) async {
    final token = ++request;
    final query = search.text, selectedGroup = group, selectedTag = tagFilter;
    final recentOrder = List<String>.of(recent);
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
        wanted: recentOnly ? recentOrder.toSet() : favoritesOnly ? favorites.toSet() : null,
      );
      if (result == null) return;
      final page = sortWorkspaceEntryPage(
        result,
        order: order,
        descending: descending,
        recent: recentOrder,
        offset: next,
      );
      if (current(token)) {
        setState(() {
          entries = page.entries;
          total = page.total;
          offset = page.offset;
          displayedRecent = recentOrder;
          loading = false;
        });
      }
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
        if (favoritesOnly && selected != null && !favorites.contains(selected)) {
          selected = null;
          navigationController.showPane(NavigationPane.entries);
        }
      });
      if (favoritesOnly || recentOnly || order == EntryOrder.recent) await load(offset);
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

  void chooseGroup(String? id) {
    setState(() {
      group = id;
      recentOnly = false;
      favoritesOnly = false;
      tagFilter = null;
      selected = null;
      navigationController.showContent(
        NavigationPane.entries, MediaQuery.sizeOf(context).width,
      );
      search.clear();
    });
    rememberNavigation();
    load();
  }

  void toggleRecent() {
    setState(() {
      recentOnly = !recentOnly;
      favoritesOnly = false;
      tagFilter = null;
      group = null;
      selected = null;
      navigationController.showPane(NavigationPane.entries);
    });
    rememberNavigation();
    load();
  }

  void toggleFavorites() {
    setState(() {
      favoritesOnly = !favoritesOnly;
      recentOnly = false;
      tagFilter = null;
      group = null;
      selected = null;
      navigationController.showPane(NavigationPane.entries);
    });
    rememberNavigation();
    load();
  }

  Future<void> filterByTag() async {
    final access = widget.access;
    final tag = await chooseVaultTag(context, tagFilter);
    if (!mounted || !access.active || !identical(access, widget.access) || tag == null) {
      return;
    }
    navigationChosen = true;
    setState(() {
      tagFilter = tag.isEmpty ? null : tag;
      group = null;
      recentOnly = false;
      favoritesOnly = false;
      selected = null;
      search.clear();
      navigationController.showPane(NavigationPane.entries);
    });
    await load();
  }

  void sort(EntryOrder next) {
    setState(() {
      if (order == next) {
        descending = !descending;
      } else {
        order = next;
        descending = next == EntryOrder.recent || next == EntryOrder.modified;
      }
    });
    unawaited(load());
  }

  void changePage(int next) {
    setState(() => selected = null);
    unawaited(load(next));
  }

  Future<void> appSettings() async {
    final access = widget.access;
    final canBackup = workspaceCommands.isEnabled(AppCommand.manualBackup);
    var requestedBackup = false;
    await showDialog<AppPreferences>(
      context: context,
      useRootNavigator: false,
      barrierDismissible: false,
      builder: (dialog) => PreferencesDialog(
        initial: ref.read(appPreferencesProvider),
        showRestoreNavigation: access.canManageEntryMetadata,
        showBackupOptions: false,
        save: ref.read(appPreferencesProvider.notifier).save,
        onManualBackup: canBackup
            ? () {
                requestedBackup = true;
                Navigator.pop(dialog);
              }
            : null,
      ),
    );
    if (requestedBackup && mounted && identical(access, widget.access)) {
      await workspaceCommands.invoke(AppCommand.manualBackup);
    }
  }

  Future<void> showSettings() async {
    final access = widget.access;
    if (settingsOpen || !access.active) return;
    settingsOpen = true;
    bool current() => mounted && identical(access, widget.access) && access.active;
    try {
      final snapshot = await access.settings();
      if (!current()) return;
      final name = TextEditingController(text: snapshot.name ?? '');
      final items = TextEditingController(
        text: snapshot.historyMaxItems?.toString() ?? '',
      );
      final size = TextEditingController(
        text: snapshot.historyMaxSize?.toString() ?? '',
      );
      final route = DialogRoute<VaultSettingsExit>(
        context: context,
        barrierDismissible: false,
        builder: (_) => VaultSettingsDialog(
          snapshot: snapshot,
          name: name,
          items: items,
          size: size,
          readOnly: true,
          apply: (_) async =>
              const VaultSettingsSaveResult(saved: false, staged: false),
        ),
      );
      try {
        await Navigator.of(context).push(route);
        await route.completed;
      } finally {
        name.dispose();
        items.dispose();
        size.dispose();
      }
    } on PlatformException catch (failure) {
      if (current()) {
        setState(() => error = failure.message ?? '无法读取密码库设置，请重试。');
      }
    } catch (_) {
      if (current()) setState(() => error = '无法读取密码库设置，请重试。');
    } finally {
      settingsOpen = false;
    }
  }

  Future<void> manualBackup() async {
    final transport = ref.read(platformServicesProvider).manualBackupAccess;
    final access = widget.access;
    if (transport == null || backingUp || !access.active) return;
    bool current() => mounted && access.active && identical(access, widget.access);
    setState(() => backingUp = true);
    ManualBackupRequest? request;
    try {
      request = await access.prepareBackup(transport);
      if (request == null || !current()) return;
      final saved = await runManualBackupFlow(
        request,
        isCurrent: current,
        presentRetry: (builder) => showDialog<bool>(
          context: context,
          useRootNavigator: false,
          barrierDismissible: false,
          builder: builder,
        ),
      );
      if (saved && current()) {
        ScaffoldMessenger.of(context).showSnackBar(
          const KToast(content: Text('备份已保存，当前密码库保持打开。')),
        );
      }
    } on PlatformException catch (failure) {
      if (current()) {
        setState(() => error = failure.message ?? '无法创建备份，请重试。');
      }
    } finally {
      await request?.close();
      if (current()) setState(() => backingUp = false);
    }
  }

  bool get workspaceCurrent => mounted && widget.access.active &&
      (ModalRoute.of(context)?.isCurrent ?? false);

  void focusSearch() {
    navigationController.showContent(
      NavigationPane.entries,
      context.size?.width ?? MediaQuery.sizeOf(context).width,
    );
    searchFocus.requestFocus();
    search.selection = TextSelection(baseOffset: 0, extentOffset: search.text.length);
  }

  void toggleSidebar() {
    final layout = VaultWorkspaceLayout(
      context.size?.width ?? MediaQuery.sizeOf(context).width,
    );
    navigationController.toggleSidebar(
      layout.width,
      hasSelection: selected != null,
      threeColumnMin: layout.threeColumnMinimum,
    );
  }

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
            onTap: () => chooseGroup(null),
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
              onTap: () => chooseGroup(item.id),
            ),
          const Divider(height: 32),
          if (ref.watch(platformServicesProvider).preferences != null)
            KItem(
              leading: const Icon(Icons.settings_outlined),
              title: const Text('设置'),
              onTap: workspaceCommands.callback(AppCommand.settings),
            ),
          KItem(
            leading: const Icon(Icons.info_outline),
            title: const Text('当前密码库设置'),
            onTap: workspaceCommands.callback(AppCommand.vaultSettings),
          ),
          KItem(
            leading: const Icon(Icons.folder_open_outlined),
            title: const Text('切换密码库'),
            onTap: workspaceCommands.callback(AppCommand.openRecent),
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
          searchFocus: searchFocus,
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
              : GroupedEntryList(
                  entries: entries,
                  order: order,
                  recent: displayedRecent,
                  buildRow: (_, entry) {
                    final title = entry['title'] as String? ?? '未命名条目';
                    final username = entry['username'] as String? ?? '';
                    return EntryListRow(
                      selected: selected == entry['id'],
                      title: title,
                      username: username,
                      leading: EntryAvatar(
                        title: title,
                        username: username,
                        entryType: entry['entryType'] as String?,
                        bytes: selected == entry['id'] &&
                                selectedIcon?.id == selected
                            ? selectedIcon?.bytes
                            : null,
                        size: d.metrics.workspaceRowIcon,
                      ),
                      compact: listDensity == 'compact',
                      onTap: () => select(entry['id'] as String),
                    );
                  },
                ),
        ),
        EntryListFooter(
          total: total,
          offset: offset,
          visibleCount: entries.length,
          onPage: loading ? null : changePage,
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
      onIconLoaded: (bytes) => updateSelectedIcon(id, bytes),
      isSelected: () => mounted && selected == id,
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
    return CallbackShortcuts(
      bindings: workspaceShortcutBindings(workspaceCommands, useMeta: false),
      child: Focus(
        autofocus: true,
        child: LayoutBuilder(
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
                : widget.name;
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
                          tooltip: back ? '返回' : '显示或隐藏侧边栏',
                          icon: Icon(back ? Icons.arrow_back : Icons.view_sidebar_outlined),
                          onPressed: back
                              ? showEntries
                              : workspaceCommands.callback(AppCommand.toggleSidebar),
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
                          tooltip: '锁定密码库',
                          onPressed: workspaceCommands.callback(AppCommand.lock),
                          icon: const Icon(Icons.lock_outline),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Expanded(
                    child: VaultWorkspacePanes(
                      layout: layout,
                      sidebar: panes.sidebar
                          ? navigationPane(layout.sidebarPaneWidth)
                          : null,
                      entries: panes.entries ? listPane() : null,
                      detail: panes.detail ? detailPane() : null,
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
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
    this.onIconLoaded,
    this.isSelected,
    this.username,
    this.locationSegments,
    this.favorite = false,
    this.onToggleFavorite,
    this.modifiedAt,
  });
  final VaultWorkspaceAccess access;
  final String id, title;
  final String? entryType, username;
  final ValueChanged<Uint8List?>? onIconLoaded;
  final bool Function()? isSelected;
  final List<String> Function(String)? locationSegments;
  final bool favorite;
  final VoidCallback? onToggleFavorite;
  final int? modifiedAt;
  @override
  State<VaultEntryDetailPane> createState() => _VaultEntryDetailPaneState();
}

class _VaultEntryDetailPaneState extends State<VaultEntryDetailPane> {
  core.BridgeEntryDetail? detail;
  Uint8List? iconBytes;
  String? error;
  final Map<String, String> values = {};
  final Set<String> reading = {};
  final Map<String, Timer> timers = {};
  bool busy = true;
  bool openingWebsite = false;
  int copyRequest = 0;

  bool get detailCurrent =>
      mounted && detail != null && widget.access.active &&
      (widget.isSelected?.call() ?? true);

  late final detailCommands = ActionRegistry({
    AppCommand.attachments: CommandBinding(
      enabled: () => detailCurrent,
      execute: () => supplemental(false),
    ),
    AppCommand.history: CommandBinding(
      enabled: () => detailCurrent,
      execute: () => supplemental(true),
    ),
    AppCommand.generatePassword: CommandBinding(
      enabled: () => detailCurrent,
      execute: generator,
    ),
  });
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
      final bytes = decodeEntryIcon(result.icon);
      setState(() {
        detail = result;
        iconBytes = bytes;
        busy = false;
        error = null;
      });
      widget.onIconLoaded?.call(bytes);
      for (final field in result.fields.where(
        (f) =>
            !f.empty &&
            showsEntryFieldByDefault(f.name, protected: f.protected),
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
      if (!showsEntryFieldByDefault(field.name, protected: field.protected)) {
        timers[field.name]?.cancel();
        timers[field.name] = Timer(entryFieldRevealDuration, () {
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
    final metadata = detail;
    if (metadata == null) return;
    final access = widget.access;
    final request = ++copyRequest;
    bool current() =>
        mounted && request == copyRequest && access.active &&
        (widget.isSelected?.call() ?? true) &&
        identical(access, widget.access) && identical(metadata, detail);
    try {
      final copied = await access.copyField(
        widget.id,
        field.name,
        metadata.revision.toInt(),
        isSelected: current,
      );
      if (!current()) return;
      if (copied) {
        ScaffoldMessenger.of(context).showSnackBar(
          const KToast(
            content: Text('已复制，将自动清除'),
            duration: Duration(seconds: 2),
          ),
        );
      } else {
        setState(() => error = '未能复制，请重试。');
      }
    } catch (_) {
      if (current()) setState(() => error = '未能复制，请重试。');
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
    final public = showsEntryFieldByDefault(name, protected: field.protected);
    return VaultDetailField(
      name: name,
      protected: field.protected,
      publicValue: public ? value : null,
      revealedValue: public ? null : value,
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

  Future<void> supplemental(bool history) async {
    final metadata = detail;
    if (metadata == null) return;
    final access = widget.access;
    final id = widget.id;
    final revision = metadata.revision.toInt();
    if (!history) {
      await showDialog<void>(
        context: context,
        useRootNavigator: false,
        barrierDismissible: false,
        builder: (_) => AttachmentsDialog(
          editable: false,
          action: access.canExportAttachment
              ? (method, args) async =>
                  method == 'exportAttachment' &&
                  await access.exportAttachment(
                    id,
                    args['revision'] as int,
                    args['name'] as String,
                  )
              : null,
          initialRevision: revision,
          request: (offset, revision) =>
              access.attachments(id, revision, offset),
          preview: (name, revision) =>
              access.previewAttachment(id, revision, name),
          refreshRevision: () async => (await access.detail(id)).revision.toInt(),
        ),
      );
      return;
    }
    final controllers = List.generate(256, (_) => TextEditingController());
    final route = DialogRoute<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => HistoryDialog(
        controllers: controllers,
        initialRevision: revision,
        page: (offset, revision) => access.history(id, revision, offset),
        detail: (index, revision) => access.historyDetail(id, revision, index),
        field: (index, revision, name) =>
            access.historyField(id, revision, index, name),
        refreshRevision: () async => (await access.detail(id)).revision.toInt(),
        restore: (_, _) async =>
            const HistoryRestoreSaveResult(saved: false, staged: false),
        editable: false,
        canCopy: access.canCopy,
        copyValue: access.copyGenerated,
      ),
    );
    try {
      await Navigator.of(context).push(route);
      await route.completed;
    } finally {
      for (final controller in controllers) {
        controller.dispose();
      }
    }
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
        EntryDetailHeader(
          title: widget.title,
          subtitle: location?.name,
          locationSegments: location == null
              ? const []
              : widget.locationSegments?.call(location.group) ?? const [],
          leading: EntryAvatar(
            title: widget.title,
            username: widget.username,
            entryType: widget.entryType,
            bytes: iconBytes,
            size: 40,
          ),
          favorite: widget.favorite,
          showFavorite: widget.onToggleFavorite != null,
          onFavorite: widget.onToggleFavorite,
          more: EntryDetailMoreMenu(
            commands: detailCommands,
            showGenerator: true,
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
              key: ValueKey(metadata.revision),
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

class _TotpView extends StatefulWidget {
  const _TotpView({
    super.key,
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

class _TotpViewState extends State<_TotpView> with WidgetsBindingObserver {
  EntryTotp? value;
  Timer? clock;
  bool reading = false, copying = false, copyFailed = false;
  String? error;
  int get now => totpUnixSeconds();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(refresh());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    clock?.cancel();
    value = null;
    super.dispose();
  }

  Future<void> refresh() async {
    if (reading || !widget.access.active) return;
    reading = true;
    clock?.cancel();
    bool current() => mounted && widget.access.active;
    setState(() {
      value = null;
      copyFailed = false;
      error = null;
    });
    try {
      final result = await readCurrentTotp(
        read: () => widget.access.totp(widget.id, widget.revision),
        isCurrent: current,
      );
      if (!current()) return;
      setState(() {
        value = result;
        error = result == null ? '暂时无法加载验证码。' : null;
      });
      if (result == null) return;
      clock = watchTotp(
        result,
        isCurrent: () => current() && identical(value, result),
        onTick: (_) => setState(() {}),
        onExpire: () => unawaited(refresh()),
      );
    } catch (_) {
      if (current()) setState(() => error = '暂时无法加载验证码。');
    } finally {
      reading = false;
    }
  }

  Future<void> copy() async {
    if (copying || !widget.access.active) return;
    setState(() {
      copying = true;
      copyFailed = false;
      error = null;
    });
    var result = TotpCopyResult.unavailable;
    try {
      result = await widget.access.copyTotp(widget.id, widget.revision);
    } catch (_) {
      // The common panel offers the same retry for failed clipboard writes.
    }
    if (!mounted || !widget.access.active || result == TotpCopyResult.revoked) {
      return;
    }
    if (result == TotpCopyResult.expired) {
      setState(() {
        copying = false;
        value = null;
      });
      await refresh();
      return;
    }
    final copied = result == TotpCopyResult.copied;
    setState(() {
      copying = false;
      copyFailed = !copied;
      error = copied ? null : '未能复制验证码，请重试。';
    });
    if (copied) {
      ScaffoldMessenger.of(context).showSnackBar(
        const KToast(content: Text('已复制验证码，将自动清除')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final timestamp = now;
    final code = value?.validAt(timestamp) == true ? value : null;
    return EntryTotpPanel(
      code: code?.code,
      remaining: code?.remainingAt(timestamp) ?? 0,
      error: error,
      loading: error == null && code == null,
      onCopy: widget.access.canCopy && !copying ? copy : null,
      retryCopy: copyFailed && code != null,
      onRetry: copying ? null : copyFailed && code != null ? copy : refresh,
    );
  }
}
