import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'entry_theme.dart';
import 'vault_name_label.dart';

enum VaultMenuAction { switchVault, closeVault, createVault }

class VaultSwitchMenu extends StatelessWidget {
  const VaultSwitchMenu({
    super.key,
    required this.name,
    required this.onSelected,
    required this.canSwitch,
    required this.canClose,
    required this.enabled,
    this.canCreate = false,
    this.showCreate = true,
  });
  final String name;
  final bool canCreate, showCreate;
  final bool enabled, canSwitch, canClose;
  final ValueChanged<VaultMenuAction>? onSelected;

  @override
  Widget build(BuildContext context) {
    final design = entryDesign(context);
    final menu = KMenuMetrics(design.profile);
    return Theme(
      data: design.theme().copyWith(platform: Theme.of(context).platform),
      child: KMenu<VaultMenuAction>(
        tooltip: '切换密码库',
        enabled: enabled,
        position: PopupMenuPosition.under,
        offset: const Offset(0, 6),
        constraints: BoxConstraints(
          minWidth: menu.width,
          maxWidth: menu.width + 80,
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
        onSelected: onSelected,
        itemBuilder: (_) => [
          item(
            design,
            menu,
            VaultMenuAction.switchVault,
            Icons.folder_open_outlined,
            '打开其他密码库…',
            canSwitch,
          ),
          if (showCreate)
            item(
              design,
              menu,
              VaultMenuAction.createVault,
              Icons.add,
              '新建密码库',
              canCreate,
            ),
          if (canClose)
            item(
              design,
              menu,
              VaultMenuAction.closeVault,
              Icons.close,
              '关闭密码库',
              true,
            ),
        ],
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: design.metrics.target),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: VaultNameLabel(name, enabled: enabled),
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
  ) => KMenuItem(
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
