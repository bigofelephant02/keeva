import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../src/rust/api/workspace.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';
import 'workspace_navigation_items.dart' show kSidebarIndentCap;

class NavigationRow extends StatelessWidget {
  const NavigationRow({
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
    this.showDisclosureSlot = false,
    this.hasChildren = false,
    this.isExpanded = false,
    this.onToggleExpand,
    this.toggleKey,
    this.tooltipMessage,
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

  /// Desktop tree rows reserve a slot for the expand/collapse chevron.
  final bool showDisclosureSlot;
  final bool hasChildren, isExpanded;
  final VoidCallback? onToggleExpand;
  final Key? toggleKey;

  final String? tooltipMessage;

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
    final mark = NavigationIcon(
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
      child: rail ? Center(child: mark) : _buildLabelContent(ui, mark),
    );
    if (tonalCommand) {
      row = _wrapTonalFrame(
        ui,
        radius: radius,
        liquidLock: liquidLock,
        child: row,
      );
    }
    return rail || tooltipMessage != null
        ? KTooltip(
            message: tooltipMessage ?? label,
            excludeFromSemantics: true,
            child: row,
          )
        : row;
  }

  Widget _buildLabelContent(KUi ui, Widget mark) {
    final c = ui.colors;
    final capped = depth.clamp(0, kSidebarIndentCap);
    final start = showDisclosureSlot
        ? KSpace.xs + capped * KSpace.sm
        : KSpace.sm + capped * KSpace.md;
    final content = Padding(
      padding: EdgeInsetsDirectional.only(start: start, end: KSpace.sm),
      child: Row(
        children: [
          if (showDisclosureSlot) ...[
            _buildDisclosure(ui),
            const SizedBox(width: KSpace.xs),
          ],
          mark,
          SizedBox(width: showDisclosureSlot ? KSpace.sm : KSpace.md),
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
                        ? c.onPrimaryContainer
                        : c.onSurface,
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
                    color: selected ? c.onPrimaryContainer : c.onSurfaceVariant,
                  )
                  .copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
            ),
          ],
        ],
      ),
    );
    if (!showDisclosureSlot || depth <= kSidebarIndentCap) return content;
    return Stack(
      alignment: AlignmentDirectional.centerStart,
      children: [
        content,
        PositionedDirectional(
          start: kSidebarIndentCap * KSpace.sm,
          top: 0,
          bottom: 0,
          child: Container(
            key: const Key('group-depth-guide'),
            width: KStroke.border,
            color: c.outline,
          ),
        ),
      ],
    );
  }

  static const double _slotWidth = KIconSize.md;

  Widget _buildDisclosure(KUi ui) {
    if (!hasChildren) return const SizedBox(width: _slotWidth);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: Semantics(
        button: true,
        label: isExpanded ? '收起 $label' : '展开 $label',
        onTap: onToggleExpand,
        excludeSemantics: true,
        child: GestureDetector(
          key: toggleKey,
          behavior: HitTestBehavior.opaque,
          onTap: onToggleExpand,
          child: SizedBox(
            width: _slotWidth,
            height: _slotWidth,
            child: Center(
              child: RotatedBox(
                quarterTurns: isExpanded ? 0 : 3,
                child: GlyphIcon(
                  Glyph.chevron,
                  size: KIconSize.sm,
                  color: ui.colors.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _wrapTonalFrame(
    KUi ui, {
    required double radius,
    required bool liquidLock,
    required Widget child,
  }) {
    final c = ui.colors;
    return DecoratedBox(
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
      child: child,
    );
  }
}

class NavigationIcon extends StatelessWidget {
  const NavigationIcon({
    super.key,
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

Map<BrowseScopeView, String> tagFilterOptions(
  List<String> tags,
  BrowseScopeView scope,
) => {
  if (scope.kind == ScopeKindView.tag)
    const BrowseScopeView(kind: ScopeKindView.all): '清除标签筛选',
  for (final tag in tags)
    BrowseScopeView(kind: ScopeKindView.tag, value: tag): tag,
};

Key? tagOptionKey(BrowseScopeView option) => option.kind == ScopeKindView.tag
    ? Key('workspace-tag-${option.value}')
    : null;

Widget tagOptionIcon(KUi ui, BrowseScopeView option) {
  final tag = option.kind == ScopeKindView.tag;
  return NavigationIcon(
    fill: tag ? ui.colors.tealC : ui.colors.blueC,
    ink: tag ? ui.colors.onTealC : ui.colors.onBlueC,
    child: IdentityGlyphIcon(tag ? IdentityGlyph.tag : IdentityGlyph.vault),
  );
}

class NavigationTagRow extends StatelessWidget {
  const NavigationTagRow({
    super.key,
    required this.tags,
    required this.scope,
    required this.rail,
    required this.drawer,
    required this.onOpenTagSheet,
    required this.onNavigateScope,
  });

  final List<String> tags;
  final BrowseScopeView scope;
  final bool rail;
  final bool drawer;
  final VoidCallback onOpenTagSheet;
  final ValueChanged<BrowseScopeView> onNavigateScope;

  Widget _buildRow(KUi ui, VoidCallback press, [FocusNode? focus]) =>
      NavigationRow(
        key: const Key('workspace-tags'),
        label: '标签',
        icon: const IdentityGlyphIcon(IdentityGlyph.tag),
        fill: ui.colors.tealC,
        ink: ui.colors.onTealC,
        iconSolid: ui.colors.teal,
        rail: rail,
        drawer: drawer,
        selected: scope.kind == ScopeKindView.tag,
        onTap: press,
        focusNode: focus,
      );

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    if (drawer) return _buildRow(ui, onOpenTagSheet);
    return KOptionMenu<BrowseScopeView>(
      alignBeside: true,
      width: KPopover.tagFilterWidth,
      maxHeight:
          MediaQuery.sizeOf(context).height * KLayout.tagMenuViewportFraction,
      value: scope,
      options: tagFilterOptions(tags, scope),
      optionKey: tagOptionKey,
      optionLeading: (option) => tagOptionIcon(ui, option),
      footer: tags.isEmpty ? const KMenuRow(label: '暂无标签') : null,
      onChanged: onNavigateScope,
      openOnArrow: true,
      builder: (_, menu, focus) =>
          _buildRow(ui, () => menu.isOpen ? menu.close() : menu.open(), focus),
    );
  }
}

class WorkspaceTagSheet extends StatefulWidget {
  const WorkspaceTagSheet({
    super.key,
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
  State<WorkspaceTagSheet> createState() => _WorkspaceTagSheetState();
}

class _WorkspaceTagSheetState extends State<WorkspaceTagSheet> {
  final _initialFocus = FocusNode();
  final _scroll = ScrollController();
  int _initialIndex = -1;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _focusInitial());
  }

  void _focusInitial() {
    if (!mounted) return;
    if (_initialFocus.context case final target?) {
      _initialFocus.requestFocus();
      Scrollable.ensureVisible(target);
      return;
    }
    if (_initialIndex <= 0 || !_scroll.hasClients) {
      _initialFocus.requestFocus();
      return;
    }
    final ui = KUi.of(context);
    final rowHeight = math.max(ui.metrics.menuRow, ui.actionExtent);
    _scroll.jumpTo(
      (_initialIndex * rowHeight).clamp(0.0, _scroll.position.maxScrollExtent),
    );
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
    _scroll.dispose();
    _initialFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final options = tagFilterOptions(widget.tags, widget.scope);
    final initial = options.containsKey(widget.scope)
        ? widget.scope
        : options.keys.firstOrNull;
    final optionList = options.entries.toList(growable: false);
    _initialIndex = initial == null
        ? -1
        : optionList.indexWhere((entry) => entry.key == initial);
    return KDialogShell(
      title: '标签',
      showClose: true,
      compact: true,
      scrollable: false,
      onClose: widget.onClose,
      maxWidth: double.infinity,
      maxHeight:
          MediaQuery.sizeOf(context).height * KLayout.tagSheetViewportFraction,
      bodyPadding: const EdgeInsets.all(KControlShared.menuInset),
      child: widget.tags.isEmpty && optionList.isEmpty
          ? Focus(
              focusNode: _initialFocus,
              canRequestFocus: true,
              child: const KMenuRow(label: '暂无标签'),
            )
          : ListView.builder(
              controller: _scroll,
              primary: false,
              shrinkWrap: optionList.length <= 12,
              itemCount: optionList.length + (widget.tags.isEmpty ? 1 : 0),
              itemBuilder: (context, index) {
                if (index == optionList.length) {
                  return const KMenuRow(label: '暂无标签');
                }
                final entry = optionList[index];
                return Semantics(
                  selected: entry.key.kind == ScopeKindView.tag
                      ? entry.key == widget.scope
                      : null,
                  child: KMenuRow(
                    key: tagOptionKey(entry.key),
                    label: entry.value,
                    leading: tagOptionIcon(ui, entry.key),
                    selected: entry.key == widget.scope,
                    focusNode: entry.key == initial ? _initialFocus : null,
                    onPressed: () => widget.onPick(entry.key),
                  ),
                );
              },
            ),
    );
  }
}
