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
    final pointerRail = rail && !ui.touch;
    final rows = <Widget>[];
    void addAction(Widget action, {double railGap = 0}) {
      if (pointerRail && railGap > 0) rows.add(SizedBox(height: railGap));
      rows.add(
        pointerRail
            ? ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: KIconSize.navSlot + 2 * KSpace.sm,
                ),
                child: action,
              )
            : action,
      );
    }

    void addScope(
      Key key,
      BrowseScopeView scope,
      String label,
      Widget icon,
      Color fill,
      Color ink,
      Color iconSolid, {
      int depth = 0,
      int? count,
      double railGap = 0,
    }) {
      addAction(
        _NavigationRow(
          key: key,
          label: label,
          icon: icon,
          fill: fill,
          ink: ink,
          iconSolid: iconSolid,
          rail: rail,
          drawer: drawer,
          depth: depth,
          group: scope.kind == ScopeKindView.group,
          count: count,
          selected: _scope == scope,
          onTap: () => _navigate(scope),
        ),
        railGap: railGap,
      );
    }

    void addGroups(List<GroupNodeView> groups, int depth) {
      for (final (index, group) in groups.indexed) {
        final (fill, ink, solid) = switch ((index + depth) % 4) {
          0 => (c.blueC, c.onBlueC, c.blue),
          1 => (c.orangeC, c.onOrangeC, c.orange),
          2 => (c.tealC, c.onTealC, c.teal),
          _ => (c.roseC, c.onRoseC, c.rose),
        };
        final initial = rail ? entryMonogram(group.name) : '';
        final scope = BrowseScopeView(
          kind: ScopeKindView.group,
          value: group.id,
        );
        addScope(
          Key('group-${group.id}'),
          scope,
          group.name,
          initial.isEmpty
              ? const IdentityGlyphIcon(IdentityGlyph.folder)
              : FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    initial,
                    maxLines: 1,
                    style: ui
                        .style(
                          ui.type.navigation,
                          color: _scope == scope ? solid : ink,
                        )
                        .copyWith(fontWeight: KTypeTokens.semibold),
                  ),
                ),
          fill,
          ink,
          solid,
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
      c.primaryContainer,
      c.onPrimaryContainer,
      c.primary,
      count: results?.totalEntries ?? start?.totalEntries,
    );
    if (!drawer && !rail) rows.add(const SizedBox(height: KSpace.xs));
    addScope(
      const Key('workspace-favorites'),
      const BrowseScopeView(kind: ScopeKindView.favorites),
      '收藏',
      const IdentityGlyphIcon(IdentityGlyph.star),
      c.roseC,
      c.onRoseC,
      c.rose,
      railGap: KSpace.xs,
      count: results?.favoriteEntries ?? start?.favoriteEntries,
    );
    if (!drawer && !rail) rows.add(const SizedBox(height: KSpace.xs));
    final tags = start?.tags ?? [];
    Widget tagRow(VoidCallback press, [FocusNode? focus]) => _NavigationRow(
      key: const Key('workspace-tags'),
      label: '标签',
      icon: const IdentityGlyphIcon(IdentityGlyph.tag),
      fill: c.tealC,
      ink: c.onTealC,
      iconSolid: c.teal,
      rail: rail,
      drawer: drawer,
      selected: _scope.kind == ScopeKindView.tag,
      onTap: press,
      focusNode: focus,
    );
    addAction(
      drawer
          ? tagRow(_openTagSheet)
          : KOptionMenu<BrowseScopeView>(
              alignBeside: true,
              width: KPopover.tagFilterWidth,
              maxHeight:
                  MediaQuery.sizeOf(context).height *
                  KLayout.tagMenuViewportFraction,
              value: _scope,
              options: _tagFilterOptions(tags, _scope),
              optionKey: _tagOptionKey,
              optionLeading: (option) => _tagOptionIcon(ui, option),
              footer: tags.isEmpty ? const KMenuRow(label: '暂无标签') : null,
              onChanged: _navigate,
              openOnArrow: true,
              builder: (_, menu, focus) =>
                  tagRow(() => menu.isOpen ? menu.close() : menu.open(), focus),
            ),
      railGap: KSpace.xs,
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
            drawer: drawer,
            focusNode: _generatorFocus,
            onTap: _openGenerator,
          );
    if (!drawer && generator != null) {
      if (!rail) {
        rows.add(const SizedBox(height: KSpace.sm));
      } else if (!pointerRail) {
        rows.add(Divider(color: c.outline, height: KSpace.lg));
      }
      addAction(generator, railGap: KSpace.sm);
    }
    final hasGroupsSection =
        start != null && (start.groups.children.isNotEmpty || _canWrite);
    if (hasGroupsSection) {
      void openCreateGroup() => _openStructure(
        _StructureRequest(
          StructureIntentView(
            kind: StructureIntentKindView.createGroup,
            group: start.groups.id,
          ),
          nameTitle: '新建分组',
        ),
      );
      final addGroup = _canWrite
          ? KIconAction(
              key: const Key('workspace-new-group'),
              label: '新建分组',
              glyph: Glyph.plus,
              onPressed: openCreateGroup,
            )
          : null;
      if (!rail) {
        rows.add(const SizedBox(height: KSpace.sm));
        rows.add(Divider(color: c.outline, height: KStroke.border));
      } else if (!pointerRail) {
        rows.add(Divider(color: c.outline, height: KSpace.xl));
      }
      if (pointerRail) {
        rows.add(const SizedBox(height: KSpace.sm));
        rows.add(
          Divider(
            color: c.outline,
            height: KStroke.border,
            thickness: KStroke.border,
          ),
        );
        rows.add(
          Padding(
            padding: const EdgeInsets.symmetric(vertical: KSpace.xs),
            child: addGroup == null ? null : Center(child: addGroup),
          ),
        );
      } else if (rail) {
        if (addGroup != null) rows.add(Center(child: addGroup));
      } else {
        rows.add(
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: KSpace.sm,
              vertical: KSpace.xs,
            ),
            child: Text(
              '分组',
              style: ui
                  .style(ui.type.caption)
                  .copyWith(fontWeight: KTypeTokens.semibold),
            ),
          ),
        );
      }
      addGroups(start.groups.children, 0);
      if (!rail && _canWrite) {
        addAction(
          _NavigationRow(
            key: const Key('workspace-new-group'),
            label: '新建分组',
            icon: const GlyphIcon(Glyph.plus),
            fill: c.neutralC,
            ink: c.onSurfaceVariant,
            rail: false,
            drawer: drawer,
            group: true,
            onTap: openCreateGroup,
          ),
        );
      }
    }
    if (drawer && generator != null) {
      rows.add(
        Divider(
          key: const Key('workspace-drawer-generator-rule'),
          color: c.outline,
          thickness: KStroke.border,
          height: KSpace.lg,
        ),
      );
      rows.add(generator);
    }
    rows.add(
      pointerRail
          ? Padding(
              padding: const EdgeInsets.only(
                top: KSpace.sm,
                bottom: KSpace.md - KStroke.border,
              ),
              child: Divider(
                color: c.outline,
                height: KStroke.border,
                thickness: KStroke.border,
              ),
            )
          : Divider(
              color: c.outline,
              height: KSpace.lg,
              thickness: KStroke.border,
            ),
    );
    addScope(
      const Key('workspace-recycle'),
      const BrowseScopeView(kind: ScopeKindView.recycle),
      '回收站',
      const IdentityGlyphIcon(IdentityGlyph.trash),
      c.roseC,
      c.onRoseC,
      c.rose,
    );
    final chrome = KWindowChrome.directionalPaddingOf(context);
    final dragTop = drawer ? 0.0 : chrome.top;
    return KGlassSurface.workspaceSidebar(
      ui,
      drawer: drawer,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (dragTop > 0)
            SizedBox(height: dragTop, child: const KWindowDragArea()),
          Expanded(
            child: Padding(
              padding: EdgeInsetsDirectional.fromSTEB(
                (drawer ? KSpace.lg : KSpace.md) + chrome.start,
                KWindowChrome.topBarSpacing(context) - dragTop,
                drawer ? KSpace.lg : KSpace.md,
                math.max(KSpace.lg, chrome.bottom + KSpace.sm),
              ),
              child: Column(
                children: [
                  ConstrainedBox(
                    key: const Key('workspace-vault-heading'),
                    constraints: BoxConstraints(
                      minHeight: ui.metrics.settingsRow,
                    ),
                    child: Center(
                      heightFactor: 1,
                      child: _vaultIdentity(
                        context,
                        rail: rail,
                        drawer: drawer,
                      ),
                    ),
                  ),
                  if (!drawer) const SizedBox(height: KSpace.lg),
                  Expanded(
                    child: ListView(
                      key: PageStorageKey(rail ? 'rail' : 'navigation'),
                      children: [
                        for (final (index, row) in rows.indexed) ...[
                          if (rail && !pointerRail && index > 0)
                            const SizedBox(height: KSpace.xs),
                          row,
                        ],
                      ],
                    ),
                  ),
                  Divider(
                    key: const Key('workspace-navigation-footer-rule'),
                    color: ui.liquid || drawer
                        ? c.outline.withValues(
                            alpha: KStateOpacity.navigationDivider,
                          )
                        : c.outline,
                    thickness: KStroke.border,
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
                      drawer: drawer,
                      onTap: () {
                        if (drawer) _scaffold.currentState?.closeDrawer();
                        openSettings();
                      },
                    ),
                    const SizedBox(height: KSpace.xs),
                  ],
                  _NavigationRow(
                    key: const Key('lock'),
                    label: '锁定',
                    icon: const GlyphIcon(Glyph.lock),
                    fill: c.primaryContainer,
                    ink: c.onPrimaryContainer,
                    rail: rail,
                    drawer: drawer,
                    tonalCommand: true,
                    onTap: widget.onLock,
                  ),
                ],
              ),
            ),
          ),
        ],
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
          ClipRRect(
            borderRadius: BorderRadius.circular(KRadius.chip),
            child: Image.asset(
              'assets/branding/keelune-mark.png',
              width: KIconSize.entrySlot,
              height: KIconSize.entrySlot,
              semanticLabel: rail ? (readOnly ? '$label，只读' : label) : null,
            ),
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
        : _WorkspaceVaultInfo(
            vault: vault,
            onVisibilityChanged: _vaultInfoVisibilityChanged,
            rail: rail,
            writeRestriction: restriction,
            status: switch (restriction) {
              WriteRestrictionView.offlineCache => '离线缓存 · 只读',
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
                style: ui.style(KTypeTokens.workspaceVaultTitle),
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
}

class _WorkspaceVaultInfo extends StatefulWidget {
  const _WorkspaceVaultInfo({
    required this.vault,
    required this.rail,
    required this.status,
    required this.writeRestriction,
    required this.onVisibilityChanged,
  });

  final VaultSummary vault;
  final bool rail;
  final String? status;
  final WriteRestrictionView? writeRestriction;
  final void Function(VoidCallback dismiss, bool visible) onVisibilityChanged;

  @override
  State<_WorkspaceVaultInfo> createState() => _WorkspaceVaultInfoState();
}

class _WorkspaceVaultInfoState extends State<_WorkspaceVaultInfo> {
  final _portal = OverlayPortalController();
  final _focus = FocusNode();
  DialogRoute<void>? _route;

  bool get _showing => _portal.isShowing || _route != null;

  void _dismiss() {
    if (_portal.isShowing) {
      setState(_portal.hide);
      widget.onVisibilityChanged(_dismiss, false);
    }
    final route = _route;
    if (route != null) {
      _route = null;
      widget.onVisibilityChanged(_dismiss, false);
      if (route.isActive) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (route.isActive) route.navigator?.removeRoute(route);
        });
      }
    }
  }

  void _close() {
    _dismiss();
    _focus.requestFocus();
  }

  Future<void> _openCompactDialog() async {
    if (_route != null) return;
    final navigator = Navigator.of(context);
    final route = DialogRoute<void>(
      context: context,
      themes: InheritedTheme.capture(
        from: context,
        to: Navigator.of(context, rootNavigator: true).context,
      ),
      useSafeArea: false,
      barrierColor: Colors.transparent,
      barrierDismissible: false,
      builder: (dialogContext) => VaultInfoPanel(
        vault: widget.vault,
        anchor: Rect.zero,
        beside: widget.rail ? KLayout.rail : null,
        alignLeft: KSpace.sm,
        groupId: _portal,
        status: widget.status,
        writeRestriction: widget.writeRestriction,
        onClose: () => Navigator.of(dialogContext).pop(),
        showReveal: false,
      ),
    );
    setState(() => _route = route);
    widget.onVisibilityChanged(_dismiss, true);
    try {
      await navigator.push(route);
    } finally {
      if (_route == route) {
        if (mounted) {
          setState(() => _route = null);
        } else {
          _route = null;
        }
        widget.onVisibilityChanged(_dismiss, false);
        if (mounted) _focus.requestFocus();
      }
    }
  }

  void _toggle() {
    if (_showing) {
      _close();
      return;
    }
    if (MediaQuery.sizeOf(context).width < KBreakpoint.medium) {
      unawaited(_openCompactDialog());
      return;
    }
    setState(_portal.show);
    widget.onVisibilityChanged(_dismiss, true);
  }

  @override
  void dispose() {
    widget.onVisibilityChanged(_dismiss, false);
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return OverlayPortal.overlayChildLayoutBuilder(
      controller: _portal,
      overlayChildBuilder: (context, info) {
        final anchor = MatrixUtils.transformRect(
          info.childPaintTransform,
          Offset.zero & info.childSize,
        );
        return VaultInfoPanel(
          vault: widget.vault,
          anchor: anchor,
          beside: widget.rail ? KLayout.rail : null,
          alignLeft: KSpace.sm,
          groupId: _portal,
          status: widget.status,
          writeRestriction: widget.writeRestriction,
          onClose: _close,
          showReveal: false,
        );
      },
      child: TapRegion(
        groupId: _portal,
        child: KIconAction(
          key: const Key('workspace-library-info'),
          glyph: Glyph.info,
          label: '密码库信息',
          focusNode: _focus,
          selected: _showing,
          onPressed: _toggle,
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
    required this.drawer,
    required this.onTap,
    this.depth = 0,
    this.group = false,
    this.count,
    this.selected = false,
    this.tonalCommand = false,
    this.iconSolid,
    this.focusNode,
  });
  final String label;
  final Widget icon;
  final Color fill, ink;
  final Color? iconSolid;
  final bool rail, drawer, selected, tonalCommand, group;
  final int depth;
  final int? count;
  final VoidCallback onTap;
  final FocusNode? focusNode;
  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final liquidLock = tonalCommand && ui.liquid;
    final radius = liquidLock
        ? KRadius.pill
        : ui.liquid
        ? KRadius.row
        : KRadius.control;
    final selectedInk = iconSolid ?? ink;
    final mark = _NavigationIcon(
      fill: tonalCommand
          ? Colors.transparent
          : selected
          ? c.surface
          : fill,
      ink: liquidLock
          ? c.primary
          : selected
          ? selectedInk
          : ink,
      border: selected
          ? selectedInk.withValues(alpha: KStateOpacity.selectionRim)
          : null,
      child: icon,
    );
    Widget row = KListAction(
      minHeight: rail
          ? null
          : drawer
          ? KControlShared.compactSingleRow
          : group
          ? KControlMetrics.pointer.target
          : KControlMetrics.pointer.field,
      label: count == null ? label : '$label，$count 个条目',
      selected: selected,
      liquidSelection: true,
      cornerRadius: radius,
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
                      style: ui
                          .style(
                            ui.type.navigation,
                            color: tonalCommand
                                ? ink
                                : selected
                                ? ui.colors.onPrimaryContainer
                                : ui.colors.onSurface,
                          )
                          .copyWith(
                            fontWeight: tonalCommand || selected
                                ? KTypeTokens.medium
                                : null,
                          ),
                    ),
                  ),
                  if (count case final value?) ...[
                    const SizedBox(width: KSpace.sm),
                    Text(
                      '$value',
                      style: ui
                          .style(
                            ui.type.caption,
                            color: selected
                                ? c.onPrimaryContainer
                                : c.onSurfaceVariant,
                          )
                          .copyWith(
                            fontFeatures: const [FontFeature.tabularFigures()],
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
          gradient: liquidLock
              ? KSurfaceGradient(
                  KLiquid.actionAngle,
                  colors: [
                    Color.lerp(
                      c.primaryContainer,
                      c.surface,
                      KStateOpacity.buttonTop,
                    )!,
                    Color.lerp(
                      c.primaryContainer,
                      c.primary,
                      KStateOpacity.tonalBottom,
                    )!,
                  ],
                )
              : null,
          borderRadius: BorderRadius.circular(radius),
          border: liquidLock
              ? Border.all(
                  color: Color.lerp(
                    ui.workspaceRim,
                    c.primary,
                    KStateOpacity.tonalRim,
                  )!,
                )
              : null,
        ),
        child: row,
      );
    }
    return rail || tonalCommand
        ? KTooltip(message: label, excludeFromSemantics: true, child: row)
        : row;
  }
}

class _NavigationIcon extends StatelessWidget {
  const _NavigationIcon({
    required this.fill,
    required this.ink,
    this.border,
    required this.child,
  });

  final Color fill, ink;
  final Color? border;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    width: KIconSize.navSlot,
    height: KIconSize.navSlot,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: fill,
      borderRadius: BorderRadius.circular(KRadius.tag),
      border: border == null ? null : Border.all(color: border!),
    ),
    child: IconTheme.merge(
      data: IconThemeData(size: KIconSize.md, color: ink),
      child: child,
    ),
  );
}

Map<BrowseScopeView, String> _tagFilterOptions(
  List<String> tags,
  BrowseScopeView scope,
) => {
  if (scope.kind == ScopeKindView.tag)
    const BrowseScopeView(kind: ScopeKindView.all): '取消筛选',
  for (final tag in tags)
    BrowseScopeView(kind: ScopeKindView.tag, value: tag): tag,
};

Key? _tagOptionKey(BrowseScopeView option) => option.kind == ScopeKindView.tag
    ? Key('workspace-tag-${option.value}')
    : null;

Widget _tagOptionIcon(KUi ui, BrowseScopeView option) {
  final tag = option.kind == ScopeKindView.tag;
  return _NavigationIcon(
    fill: tag ? ui.colors.tealC : ui.colors.blueC,
    ink: tag ? ui.colors.onTealC : ui.colors.onBlueC,
    child: IdentityGlyphIcon(tag ? IdentityGlyph.tag : IdentityGlyph.vault),
  );
}

class _TagSheet extends StatefulWidget {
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
  State<_TagSheet> createState() => _TagSheetState();
}

class _TagSheetState extends State<_TagSheet> {
  final _initialFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _initialFocus.requestFocus();
      if (_initialFocus.context case final target?) {
        Scrollable.ensureVisible(target);
      }
    });
  }

  @override
  void dispose() {
    _initialFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final options = _tagFilterOptions(widget.tags, widget.scope);
    final initial = options.containsKey(widget.scope)
        ? widget.scope
        : options.keys.firstOrNull;
    return KDialogShell(
      title: '标签',
      showClose: true,
      compact: true,
      onClose: widget.onClose,
      maxWidth: double.infinity,
      maxHeight:
          MediaQuery.sizeOf(context).height * KLayout.tagSheetViewportFraction,
      bodyPadding: const EdgeInsets.all(KControlShared.menuInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final entry in options.entries)
            Semantics(
              selected: entry.key.kind == ScopeKindView.tag
                  ? entry.key == widget.scope
                  : null,
              child: KMenuRow(
                key: _tagOptionKey(entry.key),
                label: entry.value,
                leading: _tagOptionIcon(ui, entry.key),
                selected: entry.key == widget.scope,
                focusNode: entry.key == initial ? _initialFocus : null,
                onPressed: () => widget.onPick(entry.key),
              ),
            ),
          if (widget.tags.isEmpty)
            Focus(
              focusNode: options.isEmpty ? _initialFocus : null,
              canRequestFocus: options.isEmpty,
              child: const KMenuRow(label: '暂无标签'),
            ),
        ],
      ),
    );
  }
}
