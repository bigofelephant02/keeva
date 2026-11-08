import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'entry_avatar.dart';
import 'application/entry_order.dart';

/// Shared identity and density for desktop panes and compact navigation.
class EntryListRow extends StatelessWidget {
  const EntryListRow({
    super.key,
    required this.title,
    this.username,
    this.selected = false,
    this.compact = false,
    this.leading,
    this.onTap,
  });

  final String title;
  final String? username;
  final bool selected, compact;
  final Widget? leading;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => KEntryListItem(
    title: title,
    subtitle: username,
    selected: selected,
    compact: compact,
    leading:
        leading ??
        EntryAvatar(
          title: title,
          username: username,
          size: KDesign.of(context).metrics.workspaceRowIcon,
        ),
    onTap: onTap,
  );
}

/// Shared list chrome. The caller provides the row and its input behavior.
class GroupedEntryList extends StatelessWidget {
  const GroupedEntryList({
    super.key,
    required this.entries,
    required this.order,
    required this.recent,
    required this.buildRow,
  });

  final List<Map<String, dynamic>> entries;
  final EntryOrder order;
  final List<String> recent;
  final Widget Function(int, Map<String, dynamic>) buildRow;

  @override
  Widget build(BuildContext context) {
    final design = KDesign.of(context);
    return ListView.builder(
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

class EntryListCount extends StatelessWidget {
  const EntryListCount(this.count, {super.key});
  final int count;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    child: Text(
      '$count 个条目',
      textAlign: TextAlign.left,
      style: Theme.of(context).textTheme.bodySmall,
    ),
  );
}
