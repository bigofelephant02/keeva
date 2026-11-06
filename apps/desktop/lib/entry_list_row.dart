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
  Widget build(BuildContext context) {
    final d = KDesign.of(context);
    // ListTile paints its selection and hover on the nearest Material.
    // Keep that surface in the row so the viewport clips it with the text.
    return Material(
      type: MaterialType.transparency,
      child: KItem(
        dense: false,
        minTileHeight: compact ? 56 : 64,
        minVerticalPadding: compact ? 4 : 6,
        horizontalTitleGap: 14,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
        selected: selected,
        leading: leading ?? EntryAvatar(title: title, size: 40),
        title: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: d.typography.entryTitle,
        ),
        subtitle: username?.isNotEmpty == true
            ? Text(
                username!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: d.typography.entrySubtitle.copyWith(color: d.secondary),
              )
            : null,
        onTap: onTap,
      ),
    );
  }
}
