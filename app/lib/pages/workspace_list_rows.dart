import 'package:material_ui/material_ui.dart';

import '../src/rust/api/vault.dart';
import '../src/rust/api/workspace.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';
import 'shared/entry_visuals.dart';
import 'workspace_structure_menus.dart';
import 'workspace_text_layout.dart';

/// Localized label for a workspace browse sort order.
String browseOrderLabel(BrowseOrderView order) => switch (order) {
  BrowseOrderView.title => '标题',
  BrowseOrderView.created => '创建时间',
  BrowseOrderView.modified => '修改时间',
};

/// Local timezone section header for [entry] under [order].
String browseEntrySection(BrowseEntryView entry, BrowseOrderView order) {
  if (order == BrowseOrderView.title) return entry.titleSection;
  final time = order == BrowseOrderView.created
      ? entry.createdAt
      : entry.modifiedAt;
  if (time == null) return '日期未知';
  final date = DateTime.fromMillisecondsSinceEpoch(
    time.toInt() * Duration.millisecondsPerSecond,
  );
  return '${date.year} 年 ${date.month} 月';
}

/// Subgroup row inside [WorkspaceEntryList], with optional desktop context menu.
class WorkspaceListGroupRow extends StatelessWidget {
  const WorkspaceListGroupRow({
    super.key,
    required this.group,
    required this.scope,
    required this.compact,
    required this.canWrite,
    required this.inRecycle,
    required this.refreshToken,
    required this.onTap,
    required this.onOpenStructure,
  });

  final GroupNodeView group;
  final BrowseScopeView scope;
  final bool compact, canWrite, inRecycle;
  final Object? refreshToken;
  final VoidCallback onTap;
  final ValueChanged<StructureRequest> onOpenStructure;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final row = WorkspaceListItem(
      key: Key('workspace-child-${group.id}'),
      compactGroup: compact,
      title: group.name,
      leading: WorkspaceListBadge(
        icon: const IdentityGlyphIcon(IdentityGlyph.folder),
        fill: c.tealC,
        ink: c.onTealC,
      ),
      trailing: RotatedBox(
        quarterTurns: 3,
        child: GlyphIcon(
          Glyph.chevron,
          size: KIconSize.sm,
          color: c.onSurfaceVariant,
        ),
      ),
      onTap: onTap,
    );
    if (!canWrite || ui.touch) return row;
    return GroupStructureMenu(
      key: ValueKey((group.id, scope, refreshToken)),
      group: group.id,
      name: group.name,
      recycled: inRecycle,
      removeMenu: group.removeMenu,
      onOpen: onOpenStructure,
      child: row,
    );
  }
}

/// Entry row inside [WorkspaceEntryList] with optional section heading and menu.
class WorkspaceListEntryRow extends StatelessWidget {
  const WorkspaceListEntryRow({
    super.key,
    required this.entry,
    required this.scope,
    required this.query,
    required this.compact,
    required this.canWrite,
    required this.selected,
    required this.section,
    required this.session,
    required this.refreshToken,
    required this.savedEntryKey,
    required this.savedEntryId,
    required this.onTap,
    required this.onOpenStructure,
  });

  final BrowseEntryView entry;
  final BrowseScopeView scope;
  final String query, session;
  final String? section, savedEntryId;
  final bool compact, canWrite, selected;
  final Object? refreshToken;
  final GlobalKey savedEntryKey;
  final VoidCallback onTap;
  final ValueChanged<StructureRequest> onOpenStructure;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final title = entry.title ?? '（无标题）';
    final row = WorkspaceListItem(
      key: Key('entry-${entry.id}'),
      title: title,
      subtitle: entry.safeNote ? null : entry.username,
      group: query.isEmpty || entry.safeNote || entry.groupName.isEmpty
          ? null
          : entry.groupName,
      selected: selected,
      leading: EntryBadge(
        entry: entry,
        visibleTitle: entry.title,
        session: session,
        compact: compact,
        selected: selected,
      ),
      favorite: entry.favorite,
      onTap: onTap,
    );
    return Column(
      key: entry.id == savedEntryId ? savedEntryKey : null,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (section case final heading?)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              KSpace.sm,
              KSpace.md,
              0,
              KSpace.xs,
            ),
            child: Text(
              heading,
              key: ValueKey('workspace-section-$heading'),
              style: ui.style(
                KTypeTokens.workspaceListSection,
                color: c.onSurfaceVariant,
              ),
            ),
          ),
        if (canWrite && !ui.touch)
          EntryStructureMenu(
            key: ValueKey((entry.id, scope, refreshToken)),
            entry: entry,
            onOpen: onOpenStructure,
            child: row,
          )
        else
          row,
      ],
    );
  }
}

/// Interactive row container shared by subgroup and entry rows.
class WorkspaceListItem extends StatelessWidget {
  const WorkspaceListItem({
    super.key,
    required this.title,
    required this.leading,
    required this.onTap,
    this.subtitle,
    this.group,
    this.trailing,
    this.favorite = false,
    this.selected = false,
    this.compactGroup = false,
  });

  final bool compactGroup, favorite, selected;
  final String title;
  final String? subtitle, group;
  final Widget leading;
  final Widget? trailing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final trailingIcon = favorite
        ? IdentityGlyphIcon(
            IdentityGlyph.star,
            size: KIconSize.md,
            color: ui.colors.favorite,
          )
        : trailing;
    return KListAction(
      label: [
        title,
        if (subtitle?.isNotEmpty ?? false) subtitle!,
        if (group?.isNotEmpty ?? false) group!,
        if (favorite) '已收藏',
      ].join('，'),
      selected: selected,
      liquidSelection: true,
      cornerRadius: ui.liquid ? KRadius.liquidRow : KRadius.row,
      onPressed: onTap,
      minHeight: compactGroup
          ? KControlShared.compactSingleRow
          : ui.metrics.row,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: KSpace.sm,
          vertical: compactGroup ? KSpace.xs : KSpace.sm,
        ),
        child: Row(
          children: [
            leading,
            const SizedBox(width: KSpace.rowGap),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                    style: ui.style(
                      ui.type.rowTitle,
                      color: selected
                          ? ui.colors.onPrimaryContainer
                          : ui.colors.onSurface,
                    ),
                  ),
                  if ((subtitle?.isNotEmpty ?? false) ||
                      (group?.isNotEmpty ?? false))
                    WorkspaceEntrySummaryLine(
                      username: subtitle ?? '',
                      group: group ?? '',
                      selected: selected,
                    ),
                ],
              ),
            ),
            if (trailingIcon != null) ...[
              const SizedBox(width: KSpace.xs),
              trailingIcon,
            ],
          ],
        ),
      ),
    );
  }
}

/// Subtitle line supporting cached middle-truncation for email usernames.
class WorkspaceEntrySummaryLine extends StatefulWidget {
  const WorkspaceEntrySummaryLine({
    super.key,
    required this.username,
    required this.group,
    required this.selected,
    this.textCache,
  });

  final bool selected;
  final String username, group;
  final WorkspaceTextLayoutCache? textCache;

  @override
  State<WorkspaceEntrySummaryLine> createState() =>
      _WorkspaceEntrySummaryLineState();
}

class _WorkspaceEntrySummaryLineState extends State<WorkspaceEntrySummaryLine> {
  WorkspaceTextLayoutCache? _localTextCache;

  @override
  void dispose() {
    _localTextCache?.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final style = DefaultTextStyle.of(context).style.merge(
      ui.style(
        ui.type.rowSubtitle,
        color: widget.selected
            ? ui.colors.onPrimaryContainer
            : ui.colors.onSurfaceVariant,
      ),
    );
    final direction = Directionality.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final locale = Localizations.maybeLocaleOf(context);
    final cache =
        widget.textCache ??
        WorkspaceTextLayoutScope.maybeOf(context) ??
        (_localTextCache ??= WorkspaceTextLayoutCache());

    Widget line(String value) => RichText(
      text: TextSpan(text: value, style: style),
      textDirection: direction,
      textScaler: scaler,
      locale: locale,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
    );

    Widget usernameLine() => LayoutBuilder(
      builder: (context, box) => line(
        fitEmailUsername(
          username: widget.username,
          maxWidth: box.maxWidth,
          style: style,
          textDirection: direction,
          textScaler: scaler,
          locale: locale,
          cache: cache,
        ),
      ),
    );

    if (widget.username.isEmpty) return line(widget.group);
    if (widget.group.isEmpty) return usernameLine();
    return LayoutBuilder(
      builder: (context, box) => Row(
        children: [
          Flexible(child: usernameLine()),
          const SizedBox(width: KSpace.xs),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: box.maxWidth * KLayout.entrySubtitleGroupFraction,
            ),
            child: line('· ${widget.group}'),
          ),
        ],
      ),
    );
  }
}

/// Rounded icon slot used by subgroup rows in the entry list.
class WorkspaceListBadge extends StatelessWidget {
  const WorkspaceListBadge({
    super.key,
    required this.icon,
    required this.fill,
    required this.ink,
  });

  final Widget icon;
  final Color fill, ink;

  @override
  Widget build(BuildContext context) => Container(
    width: KIconSize.listBadge,
    height: KIconSize.listBadge,
    decoration: BoxDecoration(
      color: fill,
      borderRadius: BorderRadius.circular(KRadius.control),
    ),
    alignment: Alignment.center,
    child: IconTheme.merge(
      data: IconThemeData(size: KIconSize.md, color: ink),
      child: icon,
    ),
  );
}
