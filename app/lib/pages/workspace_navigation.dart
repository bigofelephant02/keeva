part of 'app_shell.dart';

extension on _WorkspaceState {
  Widget _navigation(
    BuildContext context, {
    required bool rail,
    required bool drawer,
  }) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final start = _start;
    final results = _results;
    final rows = <Widget>[];
    void addScope(
      Key key,
      BrowseScopeView scope,
      String label,
      Widget icon,
      Color fill,
      Color ink, {
      int depth = 0,
      int? count,
    }) {
      rows.add(
        _NavigationRow(
          key: key,
          label: label,
          icon: icon,
          fill: fill,
          ink: ink,
          rail: rail,
          depth: depth,
          count: count,
          selected: _scope == scope,
          onTap: () => _navigate(scope),
        ),
      );
    }

    void addGroups(List<GroupNodeView> groups, int depth) {
      for (final group in groups) {
        final ink = depth.isEven ? c.onBlueC : c.onTealC;
        final initial = rail ? entryMonogram(group.name) : '';
        addScope(
          Key('group-${group.id}'),
          BrowseScopeView(kind: ScopeKindView.group, value: group.id),
          group.name,
          initial.isEmpty
              ? const IdentityGlyphIcon(IdentityGlyph.folder)
              : FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    initial,
                    maxLines: 1,
                    style: ui
                        .style(ui.type.navigation, color: ink)
                        .copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
          depth.isEven ? c.blueC : c.tealC,
          ink,
          depth: depth,
        );
        if (!rail && !drawer && depth < 2) {
          addGroups(group.children, depth + 1);
        }
      }
    }

    addScope(
      const Key('group-all'),
      const BrowseScopeView(kind: ScopeKindView.all),
      '全部',
      const IdentityGlyphIcon(IdentityGlyph.vault),
      c.primary,
      c.onPrimary,
      count: results?.totalEntries ?? start?.totalEntries,
    );
    addScope(
      const Key('workspace-favorites'),
      const BrowseScopeView(kind: ScopeKindView.favorites),
      '收藏',
      const IdentityGlyphIcon(IdentityGlyph.star),
      c.rose,
      c.surface,
      count: results?.favoriteEntries ?? start?.favoriteEntries,
    );
    final tags = start?.tags ?? [];
    Widget tagRow(VoidCallback press) => _NavigationRow(
      key: const Key('workspace-tags'),
      label: '标签',
      icon: const IdentityGlyphIcon(IdentityGlyph.tag),
      fill: c.teal,
      ink: c.surface,
      rail: rail,
      selected: _scope.kind == ScopeKindView.tag,
      onTap: press,
    );
    rows.add(
      drawer
          ? tagRow(_openTagSheet)
          : KMenuAnchor(
              maxHeight: MediaQuery.sizeOf(context).height * .6,
              menuChildren: [
                if (_scope.kind == ScopeKindView.tag)
                  KMenuRow(
                    label: '取消筛选',
                    onPressed: () => _navigate(
                      const BrowseScopeView(kind: ScopeKindView.all),
                    ),
                  ),
                if (tags.isEmpty) const KMenuRow(label: '暂无标签'),
                for (final tag in tags)
                  KMenuRow(
                    key: Key('workspace-tag-$tag'),
                    label: tag,
                    selected:
                        _scope.kind == ScopeKindView.tag && _scope.value == tag,
                    onPressed: () => _navigate(
                      BrowseScopeView(kind: ScopeKindView.tag, value: tag),
                    ),
                  ),
              ],
              builder: (_, menu) =>
                  tagRow(() => menu.isOpen ? menu.close() : menu.open()),
            ),
    );
    final generator = start == null
        ? null
        : _NavigationRow(
            key: const Key('workspace-generator'),
            label: '生成密码',
            icon: const IdentityGlyphIcon(IdentityGlyph.passwordGenerate),
            fill: c.tealC,
            ink: c.onTealC,
            rail: rail,
            focusNode: _generatorFocus,
            onTap: _openGenerator,
          );
    if (!drawer && generator != null) {
      rows.add(Divider(color: c.outline, height: KSpace.lg));
      rows.add(generator);
    }
    final hasGroupsSection =
        start != null && (start.groups.children.isNotEmpty || _canWrite);
    if (hasGroupsSection) {
      rows.add(Divider(color: c.outline, height: KSpace.xl));
      final addGroup = _canWrite
          ? KIconAction(
              key: const Key('workspace-new-group'),
              label: '新建分组',
              glyph: Glyph.folderAdd,
              onPressed: () => _openStructure(
                _StructureRequest(
                  StructureIntentView(
                    kind: StructureIntentKindView.createGroup,
                    group: start.groups.id,
                  ),
                  nameTitle: '新建分组',
                ),
              ),
            )
          : null;
      if (rail) {
        if (addGroup != null) rows.add(Center(child: addGroup));
      } else {
        rows.add(
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: KSpace.sm,
              vertical: KSpace.xs,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '分组',
                    style: ui.style(ui.type.caption, color: c.onSurfaceVariant),
                  ),
                ),
                ?addGroup,
              ],
            ),
          ),
        );
      }
      addGroups(start.groups.children, 0);
      rows.add(const SizedBox(height: KSpace.sm));
    } else if (drawer || generator == null) {
      rows.add(Divider(color: c.outline, height: KSpace.lg));
    }
    if (drawer && generator != null) rows.add(generator);
    addScope(
      const Key('workspace-recycle'),
      const BrowseScopeView(kind: ScopeKindView.recycle),
      '回收站',
      const IdentityGlyphIcon(IdentityGlyph.trash),
      c.roseC,
      c.onRoseC,
    );
    return ColoredBox(
      color: c.container,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(
          KSpace.md,
          KSpace.lg,
          KSpace.md,
          KSpace.lg,
        ),
        child: Column(
          children: [
            ConstrainedBox(
              key: const Key('workspace-vault-heading'),
              constraints: BoxConstraints(minHeight: ui.metrics.settingsRow),
              child: Center(
                heightFactor: 1,
                child: _vaultIdentity(context, rail: rail, drawer: drawer),
              ),
            ),
            const SizedBox(height: KSpace.lg),
            Expanded(
              child: ListView(
                key: PageStorageKey(rail ? 'rail' : 'navigation'),
                children: [
                  for (final (index, row) in rows.indexed) ...[
                    if (index > 0) const SizedBox(height: KSpace.xs),
                    row,
                  ],
                ],
              ),
            ),
            Divider(
              key: const Key('workspace-navigation-footer-rule'),
              color: c.outline,
              height: KStroke.border,
            ),
            const SizedBox(height: KSpace.sm),
            if (widget.onSettings case final openSettings?) ...[
              _NavigationRow(
                key: const Key('workspace-settings'),
                label: '设置',
                icon: const GlyphIcon(Glyph.settings),
                fill: c.neutralC,
                ink: c.onNeutralC,
                rail: rail,
                onTap: () {
                  if (drawer) _scaffold.currentState?.closeDrawer();
                  openSettings();
                },
              ),
              const SizedBox(height: KSpace.xs),
            ],
            _NavigationRow(
              key: const Key('lock'),
              label: '锁定密码库',
              icon: const GlyphIcon(Glyph.lock),
              fill: c.primaryContainer,
              ink: c.onPrimaryContainer,
              rail: rail,
              tonalCommand: true,
              onTap: widget.onLock,
            ),
          ],
        ),
      ),
    );
  }

  Widget _vaultIdentity(
    BuildContext context, {
    required bool rail,
    required bool drawer,
  }) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final vault = widget.target;
    final label = vault?.label ?? '密码库';
    final restriction = _start?.writeRestriction;
    final readOnly = vault?.readOnly == true || restriction != null;
    final mark = Padding(
      padding: const EdgeInsets.all(KSpace.xs),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Image.asset(
            'assets/branding/keelune-mark.png',
            width: KIconSize.lg,
            height: KIconSize.lg,
            semanticLabel: rail ? (readOnly ? '$label，只读' : label) : null,
          ),
          if (rail && readOnly)
            PositionedDirectional(
              end: -KSpace.xs,
              bottom: -KSpace.xs,
              child: KTooltip(
                message: '只读',
                excludeFromSemantics: true,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: c.blueC,
                    borderRadius: BorderRadius.circular(KRadius.chip),
                    border: Border.all(color: c.container),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(KSpace.xs / 2),
                    child: IdentityGlyphIcon(
                      IdentityGlyph.lock,
                      key: const Key('workspace-vault-read-only'),
                      size: KIconSize.sm,
                      color: c.onBlueC,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    final info = vault == null
        ? null
        : _vaultInfo(
            vault,
            rail: rail,
            status: switch (restriction) {
              WriteRestrictionView.safePublicationUnavailable => '此位置无法安全写入',
              WriteRestrictionView.filePermission => '此文件只允许读取',
              null => null,
            },
          );
    if (rail) {
      return Column(spacing: KSpace.xs, children: [mark, ?info]);
    }
    return Row(
      children: [
        mark,
        const SizedBox(width: KSpace.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: ui.style(ui.type.section),
              ),
              if (readOnly)
                Text(
                  '只读',
                  style: ui.style(ui.type.caption, color: c.onSurfaceVariant),
                ),
            ],
          ),
        ),
        ?info,
        if (drawer)
          KIconAction(
            glyph: Glyph.close,
            label: '关闭菜单',
            onPressed: () => _scaffold.currentState?.closeDrawer(),
          ),
      ],
    );
  }

  Widget _vaultInfo(
    VaultSummary vault, {
    required bool rail,
    required String? status,
  }) {
    return OverlayPortal.overlayChildLayoutBuilder(
      controller: _workspaceInfo,
      overlayChildBuilder: (context, info) {
        final anchor = MatrixUtils.transformRect(
          info.childPaintTransform,
          Offset.zero & info.childSize,
        );
        return VaultInfoPanel(
          vault: vault,
          anchor: anchor,
          beside: rail ? KLayout.rail : null,
          alignLeft: KSpace.sm,
          groupId: _workspaceInfo,
          status: status,
          onClose: () => _closeVaultInfo(restoreFocus: true),
          showReveal: false,
          onSettings: widget.onSettings == null
              ? null
              : () {
                  _closeVaultInfo();
                  _scaffold.currentState?.closeDrawer();
                  widget.onSettings!();
                },
        );
      },
      child: TapRegion(
        groupId: _workspaceInfo,
        child: KIconAction(
          key: const Key('workspace-library-info'),
          glyph: Glyph.info,
          label: '密码库信息',
          focusNode: _workspaceInfoFocus,
          selected: _workspaceInfo.isShowing,
          onPressed: _toggleVaultInfo,
        ),
      ),
    );
  }
}

class _NavigationRow extends StatelessWidget {
  const _NavigationRow({
    super.key,
    required this.label,
    required this.icon,
    required this.fill,
    required this.ink,
    required this.rail,
    required this.onTap,
    this.depth = 0,
    this.count,
    this.selected = false,
    this.tonalCommand = false,
    this.focusNode,
  });
  final String label;
  final Widget icon;
  final Color fill, ink;
  final bool rail, selected, tonalCommand;
  final int depth;
  final int? count;
  final VoidCallback onTap;
  final FocusNode? focusNode;
  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final artwork = IconTheme.merge(
      data: IconThemeData(size: KIconSize.md, color: ink),
      child: icon,
    );
    final mark = Container(
      width: KIconSize.lg,
      height: KIconSize.lg,
      alignment: Alignment.center,
      decoration: tonalCommand
          ? null
          : BoxDecoration(color: fill, shape: BoxShape.circle),
      child: artwork,
    );
    Widget row = KListAction(
      label: count == null ? label : '$label，$count 个条目',
      selected: selected,
      onPressed: onTap,
      focusNode: focusNode,
      child: rail
          ? Center(child: mark)
          : Padding(
              padding: EdgeInsetsDirectional.only(
                start: KSpace.sm + depth * KSpace.md,
                end: KSpace.sm,
              ),
              child: Row(
                children: [
                  mark,
                  const SizedBox(width: KSpace.md),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ui.style(
                        ui.type.navigation,
                        color: tonalCommand
                            ? ink
                            : selected
                            ? ui.colors.onPrimaryContainer
                            : ui.colors.onSurface,
                      ),
                    ),
                  ),
                  if (count case final value?) ...[
                    const SizedBox(width: KSpace.sm),
                    Text(
                      '$value',
                      style: ui.style(
                        ui.type.caption,
                        color: ui.colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
    );
    if (tonalCommand) {
      row = DecoratedBox(
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(KRadius.control),
        ),
        child: row,
      );
    }
    return rail || tonalCommand
        ? KTooltip(message: label, excludeFromSemantics: true, child: row)
        : row;
  }
}

class _TagSheet extends StatelessWidget {
  const _TagSheet({
    required this.tags,
    required this.scope,
    required this.onClose,
    required this.onPick,
  });
  final List<String> tags;
  final BrowseScopeView scope;
  final VoidCallback onClose;
  final ValueChanged<BrowseScopeView> onPick;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return Semantics(
      scopesRoute: true,
      namesRoute: true,
      label: '标签',
      explicitChildNodes: true,
      child: Material(
        color: ui.colors.surface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(KRadius.dialog),
          side: BorderSide(color: ui.colors.outline, width: KStroke.border),
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .65,
            maxWidth: KLayout.dialogMax,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  KSpace.lg,
                  KSpace.sm,
                  KSpace.sm,
                  0,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text('标签', style: ui.style(ui.type.section)),
                    ),
                    KIconAction(
                      label: '关闭标签筛选',
                      glyph: Glyph.close,
                      autofocus: true,
                      onPressed: onClose,
                    ),
                  ],
                ),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.all(KSpace.sm),
                  children: [
                    if (scope.kind == ScopeKindView.tag)
                      _NavigationRow(
                        label: '取消筛选',
                        icon: const GlyphIcon(Glyph.close),
                        ink: ui.colors.onBlueC,
                        fill: ui.colors.blueC,
                        rail: false,
                        onTap: () => onPick(
                          const BrowseScopeView(kind: ScopeKindView.all),
                        ),
                      ),
                    if (tags.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(KSpace.lg),
                        child: Text('暂无标签', style: ui.style(ui.type.body)),
                      ),
                    for (final tag in tags)
                      _NavigationRow(
                        key: Key('workspace-tag-$tag'),
                        label: tag,
                        icon: const IdentityGlyphIcon(IdentityGlyph.tag),
                        ink: ui.colors.onTealC,
                        fill: ui.colors.tealC,
                        rail: false,
                        selected:
                            scope.kind == ScopeKindView.tag &&
                            scope.value == tag,
                        onTap: () => onPick(
                          BrowseScopeView(kind: ScopeKindView.tag, value: tag),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
