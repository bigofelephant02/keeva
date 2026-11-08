import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'entry_avatar.dart';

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
