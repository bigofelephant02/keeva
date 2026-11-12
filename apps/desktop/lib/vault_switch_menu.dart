import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'entry_theme.dart';
import 'platform/contracts.dart';
import 'vault_name_label.dart' show vaultFileLabel;

enum VaultMenuAction { switchVault, createVault }

class VaultSwitchMenu extends StatelessWidget {
  const VaultSwitchMenu({
    super.key,
    required this.name,
    required this.filename,
    required this.current,
    required this.recent,
    required this.unavailable,
    required this.onRecent,
    required this.onSelected,
    required this.canSwitch,
    required this.enabled,
    this.canCreate = false,
  });

  final String name;
  final String? filename;
  final RecentVaultLocation? current;
  final List<RecentVaultLocation> recent;
  final Set<String> unavailable;
  final ValueChanged<String>? onRecent;
  final bool canCreate;
  final bool enabled, canSwitch;
  final ValueChanged<VaultMenuAction>? onSelected;

  @override
  Widget build(BuildContext context) {
    final design = entryDesign(context);
    final menu = KMenuMetrics(design.profile);
    final location = current;
    return LayoutBuilder(
      builder: (_, bounds) => KMenu<Object>(
        tooltip: filename == null ? '最近打开的密码库' : '切换密码库',
        enabled: enabled,
        position: PopupMenuPosition.under,
        padding: EdgeInsets.zero,
        offset: const Offset(0, 6),
        constraints: BoxConstraints(
          minWidth: bounds.maxWidth,
          maxWidth: bounds.maxWidth,
          maxHeight: 350,
        ),
        menuPadding: const EdgeInsets.all(KMenuMetrics.inset),
        color: design.elevated,
        surfaceTintColor: Colors.transparent,
        elevation: KMenuMetrics.elevation,
        shadowColor: design.shadow,
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(KRadius.popover),
          side: BorderSide(color: design.separator),
        ),
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.hovered) ? design.navigation : design.background),
          padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(
            horizontal: KSpace.md, vertical: KSpace.sm,
          )),
        ),
        onSelected: (item) {
          if (item is RecentVaultLocation) {
            onRecent?.call(item.id);
          } else if (item is VaultMenuAction) {
            onSelected?.call(item);
          }
        },
        itemBuilder: (_) => [
          if (recent.isNotEmpty) ...[
            KMenuItem<Object>(
              enabled: false,
              height: 28,
              padding: const EdgeInsets.symmetric(horizontal: KSpace.sm),
              child: Text('最近打开', style: design.typography.caption.copyWith(color: design.secondary)),
            ),
            for (final entry in recent) recentItem(design, entry),
            const KMenuDivider(height: KSpace.sm),
          ],
          command(design, menu, VaultMenuAction.switchVault,
              Icons.folder_open_outlined, '打开其他密码库…', canSwitch),
          command(design, menu, VaultMenuAction.createVault,
              Icons.add, '新建密码库', canCreate),
        ],
        child: _VaultIdentity(
          name: name,
          subtitle: location == null
              ? filename ?? '选择一个密码库'
              : _subtitle(location),
          identity: location?.id ?? filename,
          trailing: Icon(Icons.expand_more, size: 18,
              color: enabled ? design.secondary : design.disabled),
          enabled: enabled,
        ),
      ),
    );
  }

  String _subtitle(RecentVaultLocation item) =>
      item.directory == null ? item.filename : '${item.filename} · ${item.directory}';

  PopupMenuItem<Object> recentItem(KDesign design, RecentVaultLocation item) {
    final isCurrent = item.id == current?.id;
    final String? status = unavailable.contains(item.id)
        ? '不可用'
        : item.readOnly ? '只读' : null;
    return KMenuItem<Object>(
      key: ValueKey(item.id),
      value: item,
      enabled: onRecent != null,
      height: 48,
      padding: EdgeInsets.zero,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: isCurrent ? design.navigationSelection : null,
          borderRadius: BorderRadius.circular(KRadius.control),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: KSpace.sm, vertical: KSpace.xs),
          child: _VaultIdentity(
            name: item.title ?? vaultFileLabel(item.filename),
            subtitle: _subtitle(item),
            identity: item.id,
            trailing: status != null
                ? Text(status, style: design.typography.caption.copyWith(color: design.secondary))
                : isCurrent ? Icon(Icons.check, size: 16, color: design.onNavigationSelection) : null,
          ),
        ),
      ),
    );
  }

  PopupMenuItem<Object> command(
    KDesign design,
    KMenuMetrics menu,
    VaultMenuAction action,
    IconData icon,
    String label,
    bool enabled,
  ) => KMenuItem<Object>(
    value: action,
    enabled: enabled,
    height: menu.rowHeight,
    padding: const EdgeInsets.symmetric(horizontal: KMenuMetrics.horizontalPadding),
    labelTextStyle: WidgetStatePropertyAll(
      design.typography.control.copyWith(color: enabled ? design.text : design.disabled),
    ),
    child: Row(
      children: [
        Icon(icon, size: menu.icon, color: enabled ? design.secondary : design.disabled),
        const SizedBox(width: KMenuMetrics.iconGap),
        Flexible(child: Text(label)),
      ],
    ),
  );
}

class _VaultIdentity extends StatelessWidget {
  const _VaultIdentity({
    required this.name,
    required this.subtitle,
    required this.identity,
    this.enabled = true,
    this.trailing,
  });

  final String name, subtitle;
  final String? identity;
  final bool enabled;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final design = KDesign.of(context);
    const tones = [
      (KColorRole.workspaceMint, KColorRole.onWorkspaceMint),
      (KColorRole.workspaceRose, KColorRole.onWorkspaceRose),
      (KColorRole.workspaceAmber, KColorRole.onWorkspaceAmber),
    ];
    final index = (identity ?? '').codeUnits.fold(0, (index, unit) => (index + unit) % tones.length);
    final (fill, ink) = tones[index];
    return Row(
      children: [
        ExcludeSemantics(
          child: SizedBox.square(
            dimension: 32,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: enabled ? design.palette[fill] : design.navigation,
                borderRadius: BorderRadius.circular(KRadius.control),
              ),
              child: Icon(Icons.lock_outline, size: 18,
                  color: enabled ? design.palette[ink] : design.disabled),
            ),
          ),
        ),
        const SizedBox(width: KMenuMetrics.iconGap),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(name, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: design.typography.control.copyWith(color: enabled ? design.text : design.disabled)),
              const SizedBox(height: 2),
              Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: design.typography.caption.copyWith(color: design.secondary)),
            ],
          ),
        ),
        if (trailing case final end?) ...[
          const SizedBox(width: KSpace.sm),
          end,
        ],
      ],
    );
  }
}
