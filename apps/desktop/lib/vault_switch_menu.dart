import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'platform/contracts.dart';
import 'vault_info_popup.dart';
import 'vault_name_label.dart';

enum VaultMenuAction { switchVault, createVault }

class VaultSwitchMenu extends StatefulWidget {
  const VaultSwitchMenu({
    super.key,
    required this.name,
    required this.current,
    required this.recent,
    required this.unavailable,
    required this.onRecent,
    this.onRemoveRecent,
    required this.onSelected,
    required this.canSwitch,
    required this.enabled,
    this.canCreate = false,
  });

  final String name;
  final RecentVaultLocation? current;
  final List<RecentVaultLocation> recent;
  final Set<String> unavailable;
  final ValueChanged<String>? onRecent;
  final Future<void> Function(String)? onRemoveRecent;
  final bool canCreate, enabled, canSwitch;
  final ValueChanged<VaultMenuAction>? onSelected;

  @override
  State<VaultSwitchMenu> createState() => _VaultSwitchMenuState();
}

class _VaultSwitchMenuState extends State<VaultSwitchMenu> {
  final portal = OverlayPortalController();
  final query = TextEditingController();
  final listScroll = ScrollController();
  final triggerFocus = FocusNode();
  final searchFocus = FocusNode();
  final listFocus = FocusNode();
  bool open = false;
  String? removing;
  String? removalError;

  void close({bool restoreFocus = true}) {
    if (!open) return;
    portal.hide();
    setState(() => open = false);
    if (restoreFocus &&
        FocusManager.instance.highlightMode == FocusHighlightMode.traditional) {
      triggerFocus.requestFocus();
    }
  }

  void toggle() {
    if (open) {
      close();
      return;
    }
    query.clear();
    removalError = null;
    portal.show();
    setState(() => open = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && open) {
        listFocus.requestFocus();
      }
    });
  }

  @override
  void didUpdateWidget(covariant VaultSwitchMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (open &&
        (!widget.enabled || oldWidget.current?.id != widget.current?.id)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) close(restoreFocus: false);
      });
    }
  }

  @override
  void dispose() {
    query.dispose();
    listScroll.dispose();
    triggerFocus.dispose();
    searchFocus.dispose();
    listFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final design = KDesign.of(context);
    return OverlayPortal.overlayChildLayoutBuilder(
      controller: portal,
      overlayChildBuilder: (context, layout) {
        final anchor = MatrixUtils.transformRect(
          layout.childPaintTransform,
          Offset.zero & layout.childSize,
        );
        final bottomInset = MediaQueryData.fromView(View.of(context))
            .viewInsets
            .bottom;
        final below =
            layout.overlaySize.height - bottomInset - anchor.bottom - 14;
        final above = anchor.top - 14;
        final showAbove = below < 300 && above > below;
        final available = showAbove ? above : below;
        final detached = available < 220;
        final height = math.max(
          0.0,
          math.min(
            407.0,
            detached ? layout.overlaySize.height - bottomInset - 28 : available,
          ),
        );
        if (height < 135) return const SizedBox.shrink();
        final screen = layout.overlaySize.width;
        final width = math.min(anchor.width, screen - 20);
        if (width <= 0) return const SizedBox.shrink();
        return Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                excludeFromSemantics: true,
                behavior: HitTestBehavior.opaque,
                onTap: () => close(restoreFocus: false),
                child: const SizedBox.expand(),
              ),
            ),
            Positioned(
              left: anchor.left.clamp(10.0, screen - width - 10),
              width: width,
              top: detached
                  ? 14
                  : showAbove
                  ? null
                  : anchor.bottom + 6,
              bottom: !detached && showAbove
                  ? layout.overlaySize.height - anchor.top + 6
                  : null,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: height),
                child: _history(context, design),
              ),
            ),
          ],
        );
      },
      child: Material(
        color: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(KRadius.control),
        ),
        child: KTextAction(
          focusNode: triggerFocus,
          focusIndicator: KActionFocus.fill,
          onPressed: widget.enabled ? toggle : null,
          style: ButtonStyle(
            minimumSize: const WidgetStatePropertyAll(Size(0, 46)),
            padding: const WidgetStatePropertyAll(
              EdgeInsets.symmetric(horizontal: KSpace.md),
            ),
            foregroundColor: WidgetStatePropertyAll(design.text),
            textStyle: WidgetStateProperty.resolveWith(
              (states) => design.typography.control.copyWith(
                decoration:
                    states.contains(WidgetState.focused) &&
                        FocusManager.instance.highlightMode ==
                            FocusHighlightMode.traditional
                    ? TextDecoration.underline
                    : TextDecoration.none,
              ),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  widget.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Icon(open ? Icons.expand_less : Icons.expand_more, size: 18),
            ],
          ),
        ),
      ),
    );
  }

  Widget _history(BuildContext context, KDesign design) {
    final search = query.text.trim().toLowerCase();
    final matches = widget.recent
        .where(
          (entry) => [
            entry.title,
            entry.filename,
            entry.directory,
          ].any((value) => value?.toLowerCase().contains(search) ?? false),
        )
        .toList(growable: false);
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): close},
      child: Focus(
        focusNode: listFocus,
        child: Material(
          color: design.elevated,
          elevation: KDepth.popover,
          shadowColor: design.shadow,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(KRadius.popover),
            side: BorderSide(color: design.separator),
          ),
          child: Padding(
            padding: const EdgeInsets.all(KSpace.xs),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.recent.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: KSpace.sm,
                      vertical: KSpace.xs,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('最近打开', style: design.typography.caption),
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            search.isEmpty
                                ? '${matches.length} 个'
                                : '${matches.length} / ${widget.recent.length}',
                            textDirection: TextDirection.ltr,
                            style: design.typography.caption.copyWith(
                              color: design.secondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (widget.recent.length > 7)
                    KTextInput(
                      key: const Key('recent-vault-search'),
                      controller: query,
                      focusNode: searchFocus,
                      autocorrect: false,
                      enableSuggestions: false,
                      enableIMEPersonalizedLearning: false,
                      decoration: const InputDecoration(
                        hintText: '搜索密码库',
                        prefixIcon: Icon(Icons.search, size: 17),
                      ),
                      onChanged: (_) {
                        if (listScroll.hasClients) listScroll.jumpTo(0);
                        setState(() {});
                      },
                    ),
                  if (matches.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(KSpace.sm),
                      child: Text('没有匹配的密码库'),
                    )
                  else
                    Flexible(
                      child: Scrollbar(
                        controller: listScroll,
                        thumbVisibility: widget.recent.length > 7,
                        child: ListView.builder(
                          primary: false,
                          controller: listScroll,
                          shrinkWrap: true,
                          padding: const EdgeInsetsDirectional.only(
                            end: KSpace.xs,
                          ),
                          itemCount: matches.length,
                          findChildIndexCallback: (key) {
                            final index = matches.indexWhere(
                              (entry) => ValueKey(entry.id) == key,
                            );
                            return index == -1 ? null : index;
                          },
                          itemBuilder: (_, index) =>
                              _row(design, matches[index]),
                        ),
                      ),
                    ),
                  const Divider(height: 1),
                ],
                if (removalError case final message?)
                  Text(message, style: TextStyle(color: design.danger)),
                _command(
                  '打开其他密码库…',
                  Icons.folder_open_outlined,
                  VaultMenuAction.switchVault,
                  widget.canSwitch,
                ),
                _command(
                  '新建密码库',
                  Icons.add,
                  VaultMenuAction.createVault,
                  widget.canCreate,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> removeRecent(String id) async {
    final remove = widget.onRemoveRecent;
    if (remove == null || removing != null) return;
    setState(() {
      removing = id;
      removalError = null;
    });
    try {
      await remove(id);
      if (mounted && open) listFocus.requestFocus();
    } on PlatformFailure catch (failure) {
      if (mounted) setState(() => removalError = failure.message);
    } finally {
      if (mounted) setState(() => removing = null);
    }
  }

  Widget _row(KDesign design, RecentVaultLocation entry) {
    final name = entry.title ?? vaultFileLabel(entry.filename);
    final current = entry.current;
    final palette = design.palette;
    const tones = [
      KColorRole.workspaceRose,
      KColorRole.workspaceMint,
      KColorRole.workspaceAmber,
    ];
    final toneIndex = entry.id.codeUnits.fold(
      0,
      (hash, char) => (hash * 31 + char) % tones.length,
    );
    final fill = palette[tones[toneIndex]];
    final unavailable = widget.unavailable.contains(entry.id);
    final status = unavailable
        ? '不可用'
        : entry.readOnly
        ? '只读'
        : null;
    return Container(
      key: ValueKey(entry.id),
      margin: const EdgeInsets.only(bottom: 3),
      decoration: BoxDecoration(
        color: current
            ? design.navigationSelection
            : Color.alphaBlend(fill.withValues(alpha: .65), design.elevated),
        borderRadius: BorderRadius.circular(KRadius.control),
      ),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              selected: current,
              child: KTextAction(
                key: ValueKey('select-${entry.id}'),
                onPressed: widget.onRecent == null
                    ? null
                    : () {
                        close(restoreFocus: false);
                        widget.onRecent!(entry.id);
                      },
                style: ButtonStyle(
                  minimumSize: WidgetStatePropertyAll(
                    Size(0, design.profile.touch ? 44 : 39),
                  ),
                  padding: const WidgetStatePropertyAll(
                    EdgeInsets.symmetric(horizontal: KSpace.sm),
                  ),
                  foregroundColor: WidgetStatePropertyAll(
                    current ? design.onNavigationSelection : design.text,
                  ),
                  textStyle: WidgetStatePropertyAll(
                    design.typography.control.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (status != null)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color:
                              palette[unavailable
                                  ? KColorRole.workspaceRose
                                  : KColorRole.workspaceAmber],
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          status,
                          style: design.typography.caption.copyWith(
                            color:
                                palette[unavailable
                                    ? KColorRole.onWorkspaceRose
                                    : KColorRole.onWorkspaceAmber],
                          ),
                        ),
                      ),
                    if (current)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(
                          start: KSpace.xs,
                        ),
                        child: Icon(
                          Icons.check,
                          size: 16,
                          color: design.onNavigationSelection,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          VaultInfoButton(
            key: ValueKey('recent-info-${entry.id}'),
            name: name,
            location: entry,
            beside: true,
          ),
          if (widget.onRemoveRecent != null)
            KIconButton(
              key: ValueKey('remove-recent-vault-${entry.id}'),
              tooltip: '从最近打开中移除$name',
              icon: const Icon(Icons.close, size: 18),
              style: kFieldIconStyle(context, destructive: true),
              onPressed: widget.enabled && removing == null ? () => removeRecent(entry.id) : null,
            ),
        ],
      ),
    );
  }

  Widget _command(
    String label,
    IconData icon,
    VaultMenuAction action,
    bool enabled,
  ) => KTextAction.icon(
    style: ButtonStyle(
      alignment: AlignmentDirectional.centerStart,
      foregroundColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.disabled)
            ? KDesign.of(context).disabled
            : KDesign.of(context).text,
      ),
    ),
    onPressed: enabled
        ? () {
            close();
            widget.onSelected?.call(action);
          }
        : null,
    icon: Icon(icon, size: 17),
    label: Text(label),
  );
}
