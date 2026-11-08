import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'platform/contracts.dart';
import 'vault_name_label.dart';

enum VaultMenuAction { switchVault, closeVault, createVault }

enum _RecentMenuAction { clear, retry }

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
    this.showCreate = true,
  }) : _recentOnly = false,
       recentError = null,
       onRetry = null,
       onClear = null;

  const VaultSwitchMenu.recentToolbar({
    super.key,
    required this.enabled,
    required this.recent,
    required this.onOpenRecent,
    required this.onClear,
    this.recentError,
    this.onRetry,
  }) : _recentOnly = true,
       name = '',
       onSelected = null,
       onForgetRecent = null,
       canSwitch = false,
       canClose = false,
       canCreate = false,
       showCreate = false;
  final String name;
  final List<RecentLocation> recent;
  final ValueChanged<String>? onOpenRecent, onForgetRecent;
  final bool canCreate, showCreate;
  final bool enabled, canSwitch, canClose;
  final ValueChanged<VaultMenuAction>? onSelected;
  final bool _recentOnly;
  final String? recentError;
  final VoidCallback? onRetry, onClear;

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
      child: KMenu<Object>(
        tooltip: _recentOnly ? '最近打开' : '切换密码库',
        icon: _recentOnly
            ? const Icon(Icons.history, semanticLabel: '最近打开')
            : null,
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
            onSelected?.call(value);
          } else if (value == _RecentMenuAction.clear) {
            onClear?.call();
          } else if (value == _RecentMenuAction.retry) {
            onRetry?.call();
          }
        },
        itemBuilder: (menuContext) => [
          if (recentError case final error?) ...[
            KMenuItem<Object>(enabled: false, child: Text(error)),
            if (onRetry != null)
              const KMenuItem<Object>(
                value: _RecentMenuAction.retry,
                child: Text('重试…'),
              ),
          ],
          if (_recentOnly && recent.isEmpty && recentError == null)
            const KMenuItem<Object>(enabled: false, child: Text('尚无最近打开的密码库')),
          for (final location in recent)
            KMenuItem<Object>(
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
                      _recentOnly
                          ? location.name
                          : location.name.replaceFirst(
                              RegExp(r'\.kdbx$', caseSensitive: false),
                              '',
                            ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: d.typography.control,
                    ),
                  ),
                  if (!_recentOnly)
                    KIconButton(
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
          if (_recentOnly &&
              recent.isNotEmpty &&
              recentError == null &&
              onClear != null) ...[
            const KMenuDivider(),
            const KMenuItem<Object>(
              value: _RecentMenuAction.clear,
              child: Text('清除最近记录'),
            ),
          ],
          if (!_recentOnly) ...[
            if (recent.isNotEmpty) const KMenuDivider(),
            item(
              d,
              menu,
              VaultMenuAction.switchVault,
              Icons.folder_open_outlined,
              '打开其他密码库…',
              canSwitch,
            ),
            if (showCreate)
              item(
                d,
                menu,
                VaultMenuAction.createVault,
                Icons.add,
                '新建密码库',
                canCreate,
              ),
            if (canClose)
              item(
                d,
                menu,
                VaultMenuAction.closeVault,
                Icons.close,
                '关闭密码库',
                true,
              ),
          ],
        ],
        child: _recentOnly
            ? null
            : ConstrainedBox(
                constraints: BoxConstraints(minHeight: d.metrics.target),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  child: VaultNameLabel(name, enabled: enabled),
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
