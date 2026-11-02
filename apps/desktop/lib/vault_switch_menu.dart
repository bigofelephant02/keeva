import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

enum VaultMenuAction { switchVault, closeVault }

class VaultSwitchMenu extends StatelessWidget {
  const VaultSwitchMenu({
    super.key,
    required this.name,
    required this.onSelected,
    required this.canSwitch,
    required this.canClose,
    required this.enabled,
  });
  final String name;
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
      child: PopupMenuButton<VaultMenuAction>(
        tooltip: '切换或关闭密码库',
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
        onSelected: onSelected,
        itemBuilder: (_) => [
          item(
            d,
            menu,
            VaultMenuAction.switchVault,
            Icons.folder_open_outlined,
            '切换密码库…',
            canSwitch,
          ),
          item(
            d,
            menu,
            VaultMenuAction.closeVault,
            Icons.close,
            '关闭密码库',
            canClose,
          ),
        ],
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: d.metrics.target),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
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

  PopupMenuItem<VaultMenuAction> item(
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
