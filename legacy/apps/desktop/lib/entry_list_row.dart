import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'entry_avatar.dart';
import 'bridge/entry_detail.dart' show decodeEntryIcon;
import 'application/vault_workspace_access.dart';
import 'entry_list_header.dart';
import 'application/entry_order.dart';
import 'application/vault_navigation_location.dart';

/// The list column keeps the same navigation and reading order in every host.
class EntryListPane extends StatelessWidget {
  const EntryListPane({
    super.key,
    required this.header,
    required this.content,
    required this.footer,
    this.onGroups,
  });

  factory EntryListPane.workspace({
    required VaultNavigationSection section,
    required TextEditingController search,
    required FocusNode searchFocus,
    required ValueChanged<String> onSearch,
    required ValueChanged<int> onNavigate,
    required EntryListSort sort,
    required bool loading,
    required List<Map<String, dynamic>> entries,
    required int total,
    required int? previousOffset,
    required int? nextOffset,
    required bool compact,
    Widget? leading,
    Set<String> favorites = const {},
    Object? scrollIdentity,
    VoidCallback? onAll,
    VoidCallback? onCreate,
    VoidCallback? onEmptyRecycle,
    bool inRecycleBin = false,
    bool recycleBinEmpty = false,
    String? groupName,
    String? groupPath,
    VoidCallback? onFavorites,
    String? tag,
    String? error,
    String? selected,
    VaultWorkspaceAccess? iconAccess,
    VoidCallback? onGroups,
    VoidCallback? onRetry,
    ValueChanged<EntryOrder>? onSort,
    ValueChanged<int>? onPage,
    ValueChanged<Map<String, dynamic>>? onSelect,
    Widget Function(Map<String, dynamic>, Widget)? wrapRow,
    Widget Function(Widget)? wrapContent,
  }) {
    final content = EntryListContent(
      scrollIdentity: scrollIdentity,
      searching: search.text.isNotEmpty,
      recycleBinEmpty: recycleBinEmpty,
      loading: loading,
      section: section,
      error: error,
      onRetry: onRetry,
      entries: entries,
      order: sort.order,
      buildRow: (index, entry) {
        final isSelected = selected == entry['id'];
        final row = EntryListRow(
          key: Key('entry-$index'),
          entry: entry,
          selected: isSelected,
          compact: compact,
          favorite: !inRecycleBin && favorites.contains(entry['id']),
          iconAccess: iconAccess,
          onTap: onSelect == null ? null : () => onSelect(entry),
        );
        return wrapRow?.call(entry, row) ?? row;
      },
    );
    return EntryListPane(
      onGroups: onGroups,
      header: EntryListHeader(
        leading: leading,
        section: section,
        tag: tag,
        groupName: groupName,
        groupPath: groupPath,
        search: search,
        searchFocus: searchFocus,
        onSearch: onSearch,
        onNavigate: onNavigate,
        sort: sort,
        onSort: onSort,
        onAll: onAll,
        onCreate: onCreate,
        onEmptyRecycle: onEmptyRecycle,
        inRecycleBin: inRecycleBin,
        onFavorites: onFavorites,
      ),
      content: wrapContent?.call(content) ?? content,
      footer: EntryListFooter(
        total: total,
        previousOffset: previousOffset,
        nextOffset: nextOffset,
        onPage: onPage,
      ),
    );
  }

  final Widget header, content, footer;
  final VoidCallback? onGroups;

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surface,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (onGroups != null)
          Align(
            alignment: Alignment.centerLeft,
            child: KTextAction.icon(
              key: const Key('list-to-groups'),
              onPressed: onGroups,
              icon: const Icon(Icons.arrow_back),
              label: const Text('分组'),
            ),
          ),
        header,
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: KSpace.lg),
            child: content,
          ),
        ),
        footer,
      ],
    ),
  );
}

/// Shared identity and density for desktop panes and compact navigation.
class EntryListRow extends StatelessWidget {
  const EntryListRow({
    super.key,
    required this.entry,
    this.selected = false,
    this.compact = false,
    this.iconBytes,
    this.iconAccess,
    this.favorite = false,
    this.onTap,
  });

  final Map<String, dynamic> entry;
  final bool selected, compact, favorite;
  final Uint8List? iconBytes;
  final VaultWorkspaceAccess? iconAccess;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final title = entry['title'] as String?;
    final username = entry['username'] as String?;
    final design = KDesign.of(context);
    return KEntryListItem(
      title: title == null || title.trim().isEmpty ? '未命名条目' : title,
      subtitle: username,
      selected: selected,
      compact: compact,
      leading: _EntryRowIcon(
        key: ValueKey((iconAccess, entry['id'], entry['modifiedAt'])),
        access: entry['iconIndex'] == null ? iconAccess : null,
        id: entry['id'] as String,
        avatar: (bytes) => EntryAvatar(
          title: title ?? '',
          entryId: entry['id'] as String?,
          entryType: entry['entryType'] as String?,
          iconIndex: entry['iconIndex'] as int?,
          bytes: bytes ?? iconBytes,
          size: design.metrics.workspaceRowIcon,
        ),
      ),
      trailing: favorite || design.profile.touch
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (favorite)
                  Icon(
                    Icons.star_rounded,
                    size: 17,
                    color: design.palette[KColorRole.favorite],
                    semanticLabel: '已收藏',
                  ),
                if (design.profile.touch)
                  Icon(Icons.chevron_right, size: 18, color: design.secondary),
              ],
            )
          : null,
      onTap: onTap,
    );
  }
}

/// Loads only the existing detail metadata for rows mounted by the lazy list.
class _EntryRowIcon extends StatefulWidget {
  const _EntryRowIcon({
    super.key,
    required this.access,
    required this.id,
    required this.avatar,
  });

  final VaultWorkspaceAccess? access;
  final String id;
  final Widget Function(Uint8List?) avatar;

  @override
  State<_EntryRowIcon> createState() => _EntryRowIconState();
}

class _EntryRowIconState extends State<_EntryRowIcon> {
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    final access = widget.access;
    if (access != null) unawaited(_load(access));
  }

  Future<void> _load(VaultWorkspaceAccess access) async {
    try {
      final bytes = decodeEntryIcon((await access.detail(widget.id)).icon);
      if (!mounted || !access.active || bytes == null) return;
      setState(() => _bytes = bytes);
    } on Exception {
      // Keep the local type icon when a detail read is unavailable.
    }
  }

  @override
  void dispose() {
    if (_bytes case final bytes?) unawaited(MemoryImage(bytes).evict());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.avatar(_bytes);
}

/// Shared list chrome. The caller provides the row and its input behavior.
class EntryListContent extends StatelessWidget {
  const EntryListContent({
    super.key,
    required this.loading,
    this.searching = false,
    this.recycleBinEmpty = false,
    this.scrollIdentity,
    required this.section,
    this.error,
    this.onRetry,
    required this.entries,
    required this.order,
    required this.buildRow,
  });

  final bool loading, searching, recycleBinEmpty;
  final Object? scrollIdentity;
  final VaultNavigationSection section;
  final String? error;
  final VoidCallback? onRetry;
  final List<Map<String, dynamic>> entries;
  final EntryOrder order;
  final Widget Function(int, Map<String, dynamic>) buildRow;

  @override
  Widget build(BuildContext context) {
    if (loading) return const Center(child: CircularProgressIndicator());
    if (error case final message?) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(message, textAlign: TextAlign.center),
              const SizedBox(height: 8),
              KTextAction(onPressed: onRetry, child: const Text('重试加载')),
            ],
          ),
        ),
      );
    }
    final design = KDesign.of(context);
    if (entries.isEmpty) {
      final message = searching
          ? '没有搜索结果'
          : section == VaultNavigationSection.favorites
          ? '没有收藏条目'
          : recycleBinEmpty
          ? '回收站为空'
          : '暂无条目';
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(KSpace.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                searching ? Icons.search_off : Icons.inbox_outlined,
                color: design.secondary,
                size: 28,
              ),
              const SizedBox(height: KSpace.sm),
              Text(
                message,
                style: design.typography.section,
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }
    final groups = [for (final entry in entries) entryOrderGroup(entry, order)];
    return ListView.builder(
      key: PageStorageKey(scrollIdentity ?? 'entries'),
      primary: false,
      padding: EdgeInsets.zero,
      itemCount: entries.length,
      itemBuilder: (_, index) {
        final entry = entries[index];
        final startsGroup = index == 0 || groups[index] != groups[index - 1];
        final continuesGroup =
            index + 1 < entries.length && groups[index] == groups[index + 1];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (startsGroup) ...[
              if (index > 0) const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 9, 8, 5),
                child: Semantics(
                  header: true,
                  child: Text(
                    groups[index],
                    style: design.typography.workspaceListSection.copyWith(
                      color: design.secondary,
                    ),
                  ),
                ),
              ),
            ],
            buildRow(index, entry),
            if (continuesGroup)
              Divider(
                height: 1,
                indent: KSpace.sm,
                endIndent: KSpace.sm,
                color: design.separator.withValues(alpha: .45),
              ),
          ],
        );
      },
    );
  }
}

class EntryListFooter extends StatelessWidget {
  const EntryListFooter({
    super.key,
    required this.total,
    required this.previousOffset,
    required this.nextOffset,
    required this.onPage,
  });

  final int total;
  final int? previousOffset, nextOffset;
  final ValueChanged<int>? onPage;

  @override
  Widget build(BuildContext context) {
    final previous = previousOffset;
    final next = nextOffset;
    final paging = previous != null || next != null;
    final change = onPage;
    return Row(
      children: [
        if (paging)
          KIconButton(
            onPressed: previous != null && change != null
                ? () => change(previous)
                : null,
            tooltip: '上一页条目',
            icon: const Icon(Icons.chevron_left, semanticLabel: '上一页条目'),
          ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Text(
              '$total 个条目',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ),
        if (paging)
          KIconButton(
            onPressed: next != null && change != null
                ? () => change(next)
                : null,
            tooltip: '下一页条目',
            icon: const Icon(Icons.chevron_right, semanticLabel: '下一页条目'),
          ),
      ],
    );
  }
}
