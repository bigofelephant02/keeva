import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'platform/contracts.dart';

enum VaultMenuAction { switchVault, closeVault, createVault }

class VaultSwitchMenu extends StatelessWidget {
  const VaultSwitchMenu({
    super.key,
    required this.name,
    required this.onSelected,
    required this.canSwitch,
    required this.canClose,
    required this.enabled,
    this.recent = const [],
    this.onOpenRecent,
    this.onForgetRecent,
    this.canCreate = false,
  });
  final String name;
  final List<RecentLocation> recent;
  final ValueChanged<String>? onOpenRecent, onForgetRecent;
  final bool canCreate;
  final bool enabled, canSwitch, canClose;
  final ValueChanged<VaultMenuAction> onSelected;

  @override
  Widget build(BuildContext context) {
    final host = Theme.of(context);
    final profile = switch (host.platform) {
      TargetPlatform.iOS => KProfile.ios,
      TargetPlatform.android => KProfile.android,
      _ => KProfile.desktop,
    };
    final d = KDesign(profile: profile, brightness: host.brightness);
    final menu = KMenuMetrics(profile);
    return Theme(
      data: d.theme(),
      child: PopupMenuButton<Object>(
        tooltip: '切换密码库',
        enabled: enabled,
        position: PopupMenuPosition.under,
        offset: const Offset(0, 6),
        constraints: BoxConstraints(
          minWidth: menu.width,
          maxWidth: menu.width + 80,
        ),
        menuPadding: const EdgeInsets.all(KMenuMetrics.inset),
        color: d.elevated,
        surfaceTintColor: Colors.transparent,
        elevation: KMenuMetrics.elevation,
        shadowColor: d.shadow,
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(KRadius.popover),
          side: BorderSide(color: d.separator),
        ),
        onSelected: (value) {
          if (value is String) {
            onOpenRecent?.call(value);
          } else if (value is VaultMenuAction) {
            onSelected(value);
          }
        },
        itemBuilder: (menuContext) => [
          for (final location in recent)
            PopupMenuItem<Object>(
              value: location.id,
              height: menu.rowHeight,
              child: Row(
                children: [
                  Icon(
                    Icons.folder_outlined,
                    size: menu.icon,
                    color: d.secondary,
                  ),
                  const SizedBox(width: KMenuMetrics.iconGap),
                  Expanded(
                    child: Text(
                      location.name.replaceFirst(
                        RegExp(r'\.kdbx$', caseSensitive: false),
                        '',
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: d.typography.control,
                    ),
                  ),
                  IconButton(
                    tooltip: '移除记录',
                    icon: Icon(Icons.close, size: menu.icon),
                    onPressed: onForgetRecent == null
                        ? null
                        : () {
                            Navigator.of(menuContext).pop();
                            onForgetRecent!(location.id);
                          },
                  ),
                ],
              ),
            ),
          if (recent.isNotEmpty) const PopupMenuDivider(),

          item(
            d,
            menu,
            VaultMenuAction.switchVault,
            Icons.folder_open_outlined,
            '打开其他密码库…',
            canSwitch,
          ),
          item(
            d,
            menu,
            VaultMenuAction.createVault,
            Icons.add,
            '新建密码库',
            canCreate,
          ),
        ],
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: d.metrics.target),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(width: 22),
                Flexible(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: d.typography.control.copyWith(
                      color: enabled ? d.secondary : d.disabled,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Icon(
                  Icons.expand_more,
                  size: 16,
                  color: enabled ? d.secondary : d.disabled,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  PopupMenuItem<Object> item(
    KDesign d,
    KMenuMetrics menu,
    VaultMenuAction action,
    IconData icon,
    String label,
    bool enabled,
  ) => PopupMenuItem(
    value: action,
    enabled: enabled,
    height: menu.rowHeight,
    padding: const EdgeInsets.symmetric(
      horizontal: KMenuMetrics.horizontalPadding,
    ),
    labelTextStyle: WidgetStatePropertyAll(
      d.typography.control.copyWith(color: enabled ? d.text : d.disabled),
    ),
    child: Row(
      children: [
        Icon(icon, size: menu.icon, color: enabled ? d.secondary : d.disabled),
        const SizedBox(width: KMenuMetrics.iconGap),
        Flexible(child: Text(label)),
      ],
    ),
  );
}
