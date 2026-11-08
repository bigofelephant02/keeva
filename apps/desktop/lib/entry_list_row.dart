import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'entry_avatar.dart';
import 'entry_list_header.dart';
import 'application/entry_order.dart';
import 'application/workspace_entry_query.dart';
import 'application/vault_navigation_location.dart';

/// The list column keeps the same navigation and reading order in every host.
class EntryListPane extends StatelessWidget {
  const EntryListPane({
    super.key,
    required this.header,
    required this.content,
    required this.footer,
    this.commands,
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
    required List<String> recent,
    required int total,
    required int offset,
    required bool compact,
    String? tag,
    String? error,
    String? selected,
    Uint8List? selectedIcon,
    Widget? commands,
    VoidCallback? onGroups,
    VoidCallback? onRetry,
    ValueChanged<EntryOrder>? onSort,
    ValueChanged<int>? onPage,
    ValueChanged<Map<String, dynamic>>? onSelect,
    Widget? Function(Map<String, dynamic>)? rowLeading,
    Widget Function(Map<String, dynamic>, Widget)? wrapRow,
    Widget Function(Widget)? wrapContent,
  }) {
    final content = EntryListContent(
      loading: loading,
      section: section,
      error: error,
      onRetry: onRetry,
      entries: entries,
      order: sort.order,
      recent: recent,
      buildRow: (index, entry) {
        final isSelected = selected == entry['id'];
        final row = EntryListRow(
          key: Key('entry-$index'),
          entry: entry,
          selected: isSelected,
          compact: compact,
          iconBytes: isSelected ? selectedIcon : null,
          leading: rowLeading?.call(entry),
          onTap: onSelect == null ? null : () => onSelect(entry),
        );
        return wrapRow?.call(entry, row) ?? row;
      },
    );
    return EntryListPane(
      onGroups: onGroups,
      commands: commands,
      header: EntryListHeader(
        section: section,
        tag: tag,
        search: search,
        searchFocus: searchFocus,
        onSearch: onSearch,
        onNavigate: onNavigate,
        sort: sort,
        onSort: onSort,
      ),
      content: wrapContent?.call(content) ?? content,
      footer: EntryListFooter(
        total: total,
        offset: offset,
        visibleCount: entries.length,
        onPage: onPage,
      ),
    );
  }

  final Widget header, content, footer;
  final Widget? commands;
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
        if (commands case final actions?) actions,
        Expanded(child: content),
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
    this.leading,
    this.iconBytes,
    this.onTap,
  });

  final Map<String, dynamic> entry;
  final bool selected, compact;
  final Widget? leading;
  final Uint8List? iconBytes;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final title = entry['title'] as String?;
    final username = entry['username'] as String?;
    return KEntryListItem(
      title: title ?? '条目',
      subtitle: username,
      selected: selected,
      compact: compact,
      leading: leading ??
          EntryAvatar(
            title: title ?? '',
            username: username,
            entryType: entry['entryType'] as String?,
            iconIndex: entry['iconIndex'] as int?,
            bytes: iconBytes,
            size: KDesign.of(context).metrics.workspaceRowIcon,
          ),
      onTap: onTap,
    );
  }
}

/// Shared list chrome. The caller provides the row and its input behavior.
class EntryListContent extends StatelessWidget {
  const EntryListContent({
    super.key,
    required this.loading,
    required this.section,
    this.error,
    this.onRetry,
    required this.entries,
    required this.order,
    required this.recent,
    required this.buildRow,
  });

  final bool loading;
  final VaultNavigationSection section;
  final String? error;
  final VoidCallback? onRetry;
  final List<Map<String, dynamic>> entries;
  final EntryOrder order;
  final List<String> recent;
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
    if (entries.isEmpty) {
      return Center(
        child: Text(switch (section) {
          VaultNavigationSection.recent => '没有最近使用的条目',
          VaultNavigationSection.favorites => '没有收藏条目',
          _ => '没有匹配的条目',
        }),
      );
    }
    final design = KDesign.of(context);
    return ListView.builder(
      primary: false,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      itemCount: entries.length,
      itemBuilder: (_, index) {
        final entry = entries[index];
        final section = entryOrderGroup(entry, order, recent);
        final startsSection = index == 0 ||
            section != entryOrderGroup(entries[index - 1], order, recent);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (startsSection)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 14, 12, 6),
                child: Text(
                  section,
                  style: design.typography.workspaceFieldLabel.copyWith(
                    color: design.secondary,
                  ),
                ),
              ),
            buildRow(index, entry),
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
    required this.offset,
    required this.visibleCount,
    required this.onPage,
  });

  final int total, offset, visibleCount;
  final ValueChanged<int>? onPage;

  @override
  Widget build(BuildContext context) {
    final previous = offset > 0;
    final next = offset + visibleCount < total;
    final paging = previous || next;
    final change = onPage;
    return Row(
      children: [
        if (paging)
          KIconButton(
            onPressed: previous && change != null
                ? () => change(offset - workspaceEntryPageSize)
                : null,
            tooltip: '上一页条目',
            icon: const Icon(Icons.chevron_left, semanticLabel: '上一页条目'),
          ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Text('$total 个条目', style: Theme.of(context).textTheme.bodySmall),
          ),
        ),
        if (paging)
          KIconButton(
            onPressed: next && change != null
                ? () => change(offset + workspaceEntryPageSize)
                : null,
            tooltip: '下一页条目',
            icon: const Icon(Icons.chevron_right, semanticLabel: '下一页条目'),
          ),
      ],
    );
  }
}
