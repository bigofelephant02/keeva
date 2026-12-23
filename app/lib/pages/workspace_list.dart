import 'package:material_ui/material_ui.dart';

import '../src/rust/api/workspace.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';
import 'access_feedback.dart';
import 'shared/entry_visuals.dart';
import 'workspace_list_header.dart';
import 'workspace_list_rows.dart';
import 'workspace_models.dart';
import 'workspace_text_layout.dart';
import 'workspace_totp_list.dart';

class WorkspaceEntryList extends StatefulWidget {
  const WorkspaceEntryList({
    super.key,
    required this.model,
    required this.controls,
    required this.actions,
  });

  final WorkspaceListModel model;
  final WorkspaceListControls controls;
  final WorkspaceListActions actions;

  @override
  State<WorkspaceEntryList> createState() => _WorkspaceEntryListState();
}

class _WorkspaceEntryListState extends State<WorkspaceEntryList> {
  WorkspaceTextLayoutCache? _localTextCache;

  WorkspaceListModel get model => widget.model;
  WorkspaceListControls get controls => widget.controls;
  WorkspaceListActions get actions => widget.actions;

  @override
  void dispose() {
    _localTextCache?.clear();
    super.dispose();
  }

  String get _scopeTitle => switch (model.scope.kind) {
    ScopeKindView.all => '全部',
    ScopeKindView.favorites => '收藏',
    ScopeKindView.totp => '二次验证码',
    ScopeKindView.tag => model.scope.value ?? '标签',
    ScopeKindView.recycle => '回收站',
    ScopeKindView.group => model.page?.scopeName ?? '分组',
  };

  String _emptyMessage(String query) {
    if (model.error != null) return '条目列表读取失败：${errorText(model.error)}';
    if (query.isNotEmpty) {
      if (model.scope.kind == ScopeKindView.totp) {
        return '未找到匹配的验证码';
      }
      return '在「$_scopeTitle」中未找到匹配「$query」的条目';
    }
    return switch (model.scope.kind) {
      ScopeKindView.favorites => '暂无收藏',
      ScopeKindView.totp => '还没有二次验证码',
      ScopeKindView.recycle => '回收站为空',
      ScopeKindView.group => '分组为空',
      _ => '暂无条目',
    };
  }

  @override
  Widget build(BuildContext context) {
    final inheritedCache = WorkspaceTextLayoutScope.maybeOf(context);
    final page = model.page;
    final inRecycle = page?.inRecycle ?? model.inRecycle;
    final compact = model.compact;
    final single = model.single;
    final chrome = KWindowChrome.directionalPaddingOf(context);
    final hasFooter = page != null && model.error == null && !compact;
    const horizontal = KSpace.lg;

    final content = Stack(
      fit: StackFit.expand,
      children: [
        KScrollUnderBar(
          headerPadding: EdgeInsetsDirectional.fromSTEB(
            horizontal + (compact ? chrome.start : 0),
            KWindowChrome.topBarSpacing(context),
            horizontal + (single ? chrome.end : 0),
            KSpace.sm,
          ),
          header: WorkspaceListHeader(
            model: model,
            controls: controls,
            actions: actions,
            scopeTitle: _scopeTitle,
            inRecycle: inRecycle,
          ),
          body: _buildBody(context, page, inRecycle, chrome, hasFooter),
        ),
        if (compact &&
            model.canWrite &&
            !inRecycle &&
            model.scope.kind != ScopeKindView.totp)
          _buildNewEntryFab(chrome),
      ],
    );
    if (inheritedCache != null) return content;
    return WorkspaceTextLayoutScope(
      cache: _localTextCache ??= WorkspaceTextLayoutCache(),
      child: content,
    );
  }

  Widget _buildBody(
    BuildContext context,
    BrowsePageView? page,
    bool inRecycle,
    EdgeInsetsDirectional chrome,
    bool hasFooter,
  ) {
    final query = controls.searchController.text.trim();
    final empty = page == null || (page.groups.isEmpty && page.entries.isEmpty);
    const horizontal = KSpace.lg;
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        horizontal + (model.compact ? chrome.start : 0),
        0,
        horizontal + (model.single ? chrome.end : 0),
        hasFooter ? KSpace.md + chrome.bottom : 0,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: empty
                ? _buildEmptyState(context, query)
                : model.scope.kind == ScopeKindView.totp
                ? WorkspaceTotpList(
                    model: model,
                    controls: controls,
                    actions: actions,
                    entries: page.entries,
                    query: query,
                    padding: EdgeInsets.only(
                      bottom:
                          (hasFooter ? KSpace.sm : KSpace.sm) + chrome.bottom,
                    ),
                  )
                : _buildListView(
                    context,
                    page,
                    query,
                    inRecycle,
                    chrome,
                    hasFooter,
                  ),
          ),
          if (hasFooter && page != null) _buildFooter(context, page),
        ],
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context, String query) {
    final ui = KUi.of(context);
    final isTotp = model.scope.kind == ScopeKindView.totp;
    if (model.error != null) {
      return WorkspaceMessage(_emptyMessage(query), retry: actions.onRetry);
    }
    if (query.isNotEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: KSpace.md,
          children: [
            WorkspaceMessage(_emptyMessage(query)),
            if (isTotp)
              Text(
                '换个名称、账号或网址关键词试试。',
                style: ui.style(
                  ui.type.caption,
                  color: ui.colors.onSurfaceVariant,
                ),
              ),
            KButton(
              '清除搜索',
              key: const Key('workspace-empty-clear-search'),
              kind: KButtonKind.tonal,
              onPressed: actions.onClearQuery,
            ),
          ],
        ),
      );
    }
    if (isTotp) {
      final canAdd = model.canWrite && actions.onBeginNewTotp != null;
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: KSpace.md,
          children: [
            Container(
              padding: const EdgeInsets.all(KSpace.md),
              decoration: BoxDecoration(
                color: ui.colors.tealC,
                borderRadius: BorderRadius.circular(KRadius.entryDetail),
              ),
              child: IdentityGlyphIcon(
                IdentityGlyph.timer,
                color: ui.colors.onTealC,
                size: KIconSize.lg,
              ),
            ),
            Text(
              '还没有二次验证码',
              style: ui
                  .style(ui.type.rowTitle, color: ui.colors.onSurface)
                  .copyWith(fontWeight: KTypeTokens.semibold),
            ),
            Text(
              model.canWrite
                  ? '扫码、导入图片或粘贴密钥即可添加，也可以在现有登录条目中开启。'
                  : '当前密码库为只读，无法新增条目。',
              textAlign: TextAlign.center,
              style: ui.style(
                ui.type.caption,
                color: ui.colors.onSurfaceVariant,
              ),
            ),
            if (canAdd)
              KButton(
                '添加验证码',
                key: const Key('workspace-totp-empty-add'),
                glyph: Glyph.plus,
                kind: KButtonKind.primary,
                onPressed: actions.onBeginNewTotp,
              ),
          ],
        ),
      );
    }
    return WorkspaceMessage(_emptyMessage(query));
  }

  Widget _buildListView(
    BuildContext context,
    BrowsePageView page,
    String query,
    bool inRecycle,
    EdgeInsetsDirectional chrome,
    bool hasFooter,
  ) {
    final ui = KUi.of(context);
    final showSections = page.showSections;
    return ListView.separated(
      key: PageStorageKey(model.scope),
      controller: controls.scrollController,
      padding: EdgeInsets.only(
        bottom: hasFooter
            ? KSpace.sm
            : (model.compact && model.canWrite && !inRecycle
                      ? KSpace.fabClearance
                      : KSpace.sm) +
                  chrome.bottom,
      ),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: page.groups.length + page.entries.length,
      separatorBuilder: (_, index) =>
          _buildSeparator(ui, page, index, showSections),
      itemBuilder: (_, index) {
        if (index < page.groups.length) {
          final group = page.groups[index];
          return WorkspaceListGroupRow(
            group: group,
            scope: model.scope,
            compact: model.compact,
            canWrite: model.canWrite,
            inRecycle: inRecycle,
            refreshToken: model.refreshToken,
            onOpenStructure: actions.onOpenStructure,
            onTap: () => actions.onNavigateScope(
              BrowseScopeView(kind: ScopeKindView.group, value: group.id),
              drill: true,
            ),
          );
        }
        final offset = index - page.groups.length;
        final entry = page.entries[offset];
        final section = showSections
            ? browseEntrySection(entry, model.order)
            : null;
        final showHeading =
            section != null &&
            (offset == 0 ||
                browseEntrySection(page.entries[offset - 1], model.order) !=
                    section);
        return WorkspaceListEntryRow(
          entry: entry,
          scope: model.scope,
          query: query,
          compact: model.compact,
          canWrite: model.canWrite,
          selected: model.selectedEntryId == entry.id,
          section: showHeading ? section : null,
          session: model.session ?? '',
          refreshToken: model.refreshToken,
          savedEntryKey: controls.savedEntryKey,
          savedEntryId: model.savedEntryId,
          onTap: () => actions.onSelectEntry(entry),
          onOpenStructure: actions.onOpenStructure,
        );
      },
    );
  }

  Widget _buildSeparator(
    KUi ui,
    BrowsePageView page,
    int index,
    bool showSections,
  ) {
    final offset = index - page.groups.length;
    final before = offset < 0 ? null : page.entries[offset];
    final after = offset + 1 < 0 ? null : page.entries[offset + 1];
    if (showSections &&
        after != null &&
        (before == null ||
            browseEntrySection(before, model.order) !=
                browseEntrySection(after, model.order))) {
      return const SizedBox(height: KSpace.sm);
    }
    final selected = model.selectedEntryId;
    if (selected != null && (before?.id == selected || after?.id == selected)) {
      return const SizedBox(height: KStroke.border);
    }
    return Divider(
      height: KStroke.border,
      thickness: KStroke.border,
      indent: KSpace.sm + KIconSize.listBadge + KSpace.rowGap,
      endIndent: KSpace.sm,
      color: ui.colors.outline,
    );
  }

  Widget _buildFooter(BuildContext context, BrowsePageView page) {
    final ui = KUi.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: KSpace.sm),
      child: Row(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: KSpace.sm),
              child: Text(
                [
                  if (page.groups.isNotEmpty) '${page.groups.length} 个分组',
                  '${page.total} 个条目',
                ].join(' · '),
                style: ui
                    .style(ui.type.caption, color: ui.colors.onSurfaceVariant)
                    .copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNewEntryFab(EdgeInsetsDirectional chrome) =>
      PositionedDirectional(
        end: KSpace.fabEdgeMargin + chrome.end,
        bottom: KSpace.fabEdgeMargin + chrome.bottom,
        child: Semantics(
          button: true,
          label: '新建条目',
          child: KButton(
            '新建',
            key: const Key('workspace-new-entry'),
            focusNode: controls.newEntryFocus,
            glyph: Glyph.plus,
            kind: KButtonKind.primary,
            capsule: true,
            layout: KButtonLayout.fab,
            onPressed: actions.onBeginNewEntry,
          ),
        ),
      );
}
