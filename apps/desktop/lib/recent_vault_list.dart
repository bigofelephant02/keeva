import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'platform/contracts.dart';

class RecentVaultList extends StatelessWidget {
  const RecentVaultList({
    super.key,
    required this.items,
    this.error,
    this.onRetry,
    this.onOpen,
    this.onForget,
  });
  final List<RecentLocation> items;
  final String? error;
  final VoidCallback? onRetry;
  final ValueChanged<String>? onOpen, onForget;
  @override
  Widget build(BuildContext context) {
    final d = Theme.of(context).extension<KDesign>()!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('最近使用', style: d.typography.body.copyWith(color: d.secondary)),
        const SizedBox(height: 8),
        if (error != null)
          Row(
            children: [
              Expanded(
                child: Text(
                  error!,
                  style: d.typography.body.copyWith(color: d.secondary),
                ),
              ),
              KIconButton(
                tooltip: '刷新记录',
                onPressed: onRetry,
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
        for (final item in items)
          Row(
            children: [
              Expanded(
                child: KTextAction(
                  onPressed: onOpen == null ? null : () => onOpen!(item.id),
                  style: TextButton.styleFrom(
                    alignment: Alignment.centerLeft,
                    foregroundColor: d.text,
                    padding: d.metrics.rowPadding,
                    minimumSize: Size(0, d.metrics.rowHeight),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.folder_outlined, size: d.metrics.icon),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          item.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: d.typography.body,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              KIconButton(
                tooltip: '移除记录',
                onPressed: onForget == null ? null : () => onForget!(item.id),
                icon: Icon(
                  Icons.close,
                  size: d.metrics.buttonIcon,
                  color: d.secondary,
                ),
              ),
            ],
          ),
      ],
    );
  }
}
