import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../src/rust/api/workspace.dart';
import '../src/rust/api/workspace_structure.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';
import 'workspace_list_rows.dart';
import 'workspace_models.dart';
import 'workspace_structure_menus.dart';

class WorkspaceListHeader extends StatelessWidget {
  const WorkspaceListHeader({
    super.key,
    required this.model,
    required this.controls,
    required this.actions,
    required this.scopeTitle,
    required this.inRecycle,
  });

  final WorkspaceListModel model;
  final WorkspaceListControls controls;
  final WorkspaceListActions actions;
  final String scopeTitle;
  final bool inRecycle;

  @override
  Widget build(BuildContext context) {
    final showDesktopAddTotp =
        !model.compact &&
        model.scope.kind == ScopeKindView.totp &&
        model.canWrite &&
        actions.onBeginNewTotp != null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHeadingRow(context),
        if (showDesktopAddTotp) ...[
          const SizedBox(height: KSpace.sm),
          KButton(
            '添加验证码',
            key: const Key('workspace-add-totp'),
            focusNode: controls.newEntryFocus,
            glyph: Glyph.plus,
            kind: KButtonKind.tonal,
            invertOnHover: true,
            layout: KButtonLayout.form,
            onPressed: actions.onBeginNewTotp,
          ),
        ],
        if (!inRecycle) ...[
          SizedBox(height: showDesktopAddTotp ? KSpace.sm : KSpace.lg),
          _buildSearchSortRow(context),
        ],
      ],
    );
  }

  Widget _buildHeadingRow(BuildContext context) {
    final ui = KUi.of(context);
    final page = model.page;
    final scope = model.scope;
    final compact = model.compact;
    final empty = page == null || (page.groups.isEmpty && page.entries.isEmpty);
    final drilled = compact && model.canAscend;
    final trailingActions = <Widget>[
      if (drilled)
        KIconAction(
          key: const Key('workspace-drawer'),
          style: KIconActionStyle.liquidToolbar,
          focusNode: controls.drawerFocus,
          glyph: Glyph.menu,
          label: '打开菜单',
          onPressed: actions.onOpenDrawer,
        ),
      ..._buildHistoryActions(compact),
      ?_buildStructureAction(scope, page),
      ?_buildPrimaryAction(empty, compact, scope),
    ];
    if (drilled) {
      final trailingReserve =
          trailingActions.length * ui.actionExtent +
          math.max(0, trailingActions.length - 1) * KSpace.sm;
      final sideReserve =
          math.max(ui.actionExtent, trailingReserve) + KSpace.sm;
      return ConstrainedBox(
        key: const Key('workspace-list-heading'),
        constraints: BoxConstraints(
          minWidth: double.infinity,
          minHeight: ui.actionExtent,
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Padding(
              padding: EdgeInsets.symmetric(horizontal: sideReserve),
              child: _buildTitleText(ui, centered: true),
            ),
            PositionedDirectional(
              start: 0,
              child: KPageHeader.opticalLeading(child: _buildLeadingAction()),
            ),
            if (trailingActions.isNotEmpty)
              PositionedDirectional(
                end: 0,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: KSpace.sm,
                  children: trailingActions,
                ),
              ),
          ],
        ),
      );
    }
    return ConstrainedBox(
      key: const Key('workspace-list-heading'),
      constraints: BoxConstraints(minHeight: ui.actionExtent),
      child: Row(
        spacing: KSpace.sm,
        children: [
          _buildLeadingAction(),
          Expanded(child: _buildTitleText(ui)),
          ...trailingActions,
        ],
      ),
    );
  }

  Widget _buildLeadingAction() {
    final compact = model.compact;
    if (compact && model.canAscend) {
      return KIconAction(
        key: const Key('workspace-back'),
        style: KIconActionStyle.standard,
        glyph: Glyph.back,
        label: '返回',
        onPressed: actions.onBack,
      );
    }
    return KIconAction(
      key: const Key('workspace-drawer'),
      style: compact
          ? KIconActionStyle.liquidToolbar
          : KIconActionStyle.standard,
      focusNode: controls.drawerFocus,
      glyph: compact ? Glyph.menu : Glyph.sidebar,
      label: compact
          ? '打开菜单'
          : model.rail
          ? '展开侧栏'
          : '收起侧栏',
      onPressed: compact ? actions.onOpenDrawer : actions.onToggleRail,
    );
  }

  Widget _buildOfflinePill(KUi ui) {
    final c = ui.colors;
    return KMenuAnchor(
      outerWidth: KPopover.sortWidth,
      menuChildren: [
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: KSpace.sm,
            vertical: KSpace.xs,
          ),
          child: Text(
            '离线缓存（只读）· 无法连接远端，暂不可编辑',
            style: ui.style(ui.type.caption, color: c.onSurfaceVariant),
          ),
        ),
        KMenuRow(
          key: const Key('offline-pill-retry'),
          label: '重试连接',
          leading: const GlyphIcon(Glyph.refresh),
          onPressed: actions.onReloadLatest ?? actions.onRetry,
        ),
      ],
      builder: (_, menu) => Semantics(
        button: true,
        label: '离线只读，查看说明或重试连接',
        child: ExcludeSemantics(
          child: GestureDetector(
            key: const Key('offline-pill'),
            behavior: HitTestBehavior.opaque,
            onTap: () => menu.isOpen ? menu.close() : menu.open(),
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: KControlShared.chipPadH,
                vertical: KControlShared.chipPadV,
              ),
              decoration: BoxDecoration(
                color: c.orangeC,
                borderRadius: BorderRadius.circular(KRadius.pill),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: KSpace.xs,
                children: [
                  GlyphIcon(
                    Glyph.wifiOff,
                    size: KIconSize.sm,
                    color: c.onOrangeC,
                  ),
                  Text(
                    '离线',
                    style: ui
                        .style(ui.type.caption, color: c.onOrangeC)
                        .copyWith(fontWeight: KTypeTokens.medium),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTitleText(KUi ui, {bool centered = false}) {
    final c = ui.colors;
    final recycledGroup =
        model.compact && inRecycle && model.scope.kind == ScopeKindView.group;
    return Row(
      mainAxisSize: centered ? MainAxisSize.min : MainAxisSize.max,
      mainAxisAlignment: centered
          ? MainAxisAlignment.center
          : MainAxisAlignment.start,
      crossAxisAlignment: CrossAxisAlignment.center,
      spacing: KSpace.related,
      children: [
        if (recycledGroup)
          Text(
            '回收站 ›',
            semanticsLabel: '回收站',
            style: ui
                .style(ui.type.caption, color: c.onSurfaceVariant)
                .copyWith(fontWeight: KTypeTokens.medium),
          ),
        Flexible(
          child: Text(
            scopeTitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: recycledGroup
                ? ui.style(KTypeTokens.dialogTitle)
                : ui
                      .style(ui.type.title)
                      .copyWith(fontWeight: KTypeTokens.semibold),
          ),
        ),
        if (model.offlineCache) _buildOfflinePill(ui),
      ],
    );
  }

  List<Widget> _buildHistoryActions(bool compact) {
    final undo = model.undoState;
    if (!model.canWrite || undo == null) return const [];
    final style = compact
        ? KIconActionStyle.liquidToolbar
        : KIconActionStyle.standard;
    return [
      if (undo.canUndo)
        KIconAction(
          key: const Key('workspace-structure-undo'),
          style: style,
          glyph: Glyph.undo,
          label: '撤销',
          onPressed: () => actions.onSubmitUndo(
            undo.reference,
            StructureUndoDirectionView.undo,
          ),
        ),
      if (undo.canRedo)
        KIconAction(
          key: const Key('workspace-structure-redo'),
          style: style,
          glyph: Glyph.redo,
          label: '重做',
          onPressed: () => actions.onSubmitUndo(
            undo.reference,
            StructureUndoDirectionView.redo,
          ),
        ),
    ];
  }

  Widget? _buildStructureAction(BrowseScopeView scope, BrowsePageView? page) {
    if (model.canWrite && scope.kind == ScopeKindView.group && page != null) {
      return GroupStructureMenu(
        key: ValueKey((scope, model.refreshToken)),
        group: scope.value!,
        name: scopeTitle,
        recycled: inRecycle,
        removeMenu: page.removeMenu,
        onOpen: actions.onOpenStructure,
      );
    }
    return null;
  }

  Widget? _buildPrimaryAction(bool empty, bool compact, BrowseScopeView scope) {
    if (scope.kind == ScopeKindView.totp) {
      if (!compact || !model.canWrite || actions.onBeginNewTotp == null) {
        return null;
      }
      return KIconAction(
        key: const Key('workspace-add-totp'),
        style: KIconActionStyle.liquidToolbar,
        focusNode: controls.newEntryFocus,
        glyph: Glyph.plus,
        label: '添加验证码',
        onPressed: actions.onBeginNewTotp,
      );
    }
    if (model.canWrite && !inRecycle && !compact) {
      return KTooltip(
        message: '新建条目',
        child: KButton(
          '新建',
          key: const Key('workspace-new-entry'),
          focusNode: controls.newEntryFocus,
          glyph: Glyph.plus,
          kind: KButtonKind.tonal,
          invertOnHover: true,
          layout: KButtonLayout.compact,
          onPressed: actions.onBeginNewEntry,
        ),
      );
    }
    if (model.canWrite && !empty && scope.kind == ScopeKindView.recycle) {
      return KButton(
        '清空回收站',
        key: const Key('workspace-empty-recycle'),
        kind: KButtonKind.danger,
        layout: KButtonLayout.compact,
        capsule: true,
        onPressed: () => actions.onOpenStructure(
          const StructureRequest(
            StructureIntentView(kind: StructureIntentKindView.emptyRecycle),
          ),
        ),
      );
    }
    return null;
  }

  Widget _buildSortMenu(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    return KOptionMenu<BrowseOrderView>(
      alignEnd: true,
      outerWidth: KPopover.sortWidth,
      sheetTitle: '排序方式',
      value: model.order,
      options: {
        for (final order in BrowseOrderView.values)
          order: browseOrderLabel(order),
      },
      onChanged: actions.onSortChanged,
      leadingCheck: true,
      selectedStatus: Semantics(
        label: model.descending ? '降序' : '升序',
        child: RotatedBox(
          quarterTurns: model.descending ? 0 : 2,
          child: GlyphIcon(
            Glyph.chevron,
            size: KIconSize.sm,
            color: c.onPrimaryContainer,
          ),
        ),
      ),
      builder: (_, menu, focus) {
        final button = KIconAction(
          key: const Key('workspace-sort'),
          focusNode: focus,
          style: KIconActionStyle.liquidToolbar,
          glyph: Glyph.sort,
          label:
              '排序：${browseOrderLabel(model.order)}，${model.descending ? '降序' : '升序'}',
          onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        );
        return SizedBox.square(dimension: ui.fieldExtent, child: button);
      },
    );
  }

  Widget _buildSearchSortRow(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    return Row(
      children: [
        Expanded(
          child: KInputSurface(
            key: const Key('workspace-search'),
            pill: true,
            controller: controls.searchController,
            focusNode: controls.searchFocus,
            leading: GlyphIcon(
              Glyph.search,
              size: ui.metrics.buttonIcon,
              color: c.onSurfaceVariant,
            ),
            hint: model.scope.kind == ScopeKindView.totp ? '搜索二次验证码' : '搜索条目',
            semanticLabel: model.scope.kind == ScopeKindView.totp
                ? '搜索二次验证码'
                : '搜索条目',
            onChanged: actions.onQueryChanged,
            onSubmitted: (_) => controls.searchFocus.unfocus(),
            trailing: ValueListenableBuilder<TextEditingValue>(
              valueListenable: controls.searchController,
              builder: (context, value, _) => value.text.isEmpty
                  ? SizedBox(width: ui.metrics.fieldPadH - KSpace.xs)
                  : KIconAction(
                      key: const Key('workspace-search-clear'),
                      label: '清除搜索',
                      glyph: Glyph.close,
                      onPressed: actions.onClearQuery,
                    ),
            ),
          ),
        ),
        const SizedBox(width: KSpace.sm),
        _buildSortMenu(context),
      ],
    );
  }
}
