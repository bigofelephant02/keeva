import 'package:keeplune_ui/keeplune_ui.dart';
import 'package:flutter/material.dart';

import 'src/rust/api.dart' as frb;

class BackupBrowserDialog extends StatefulWidget {
  const BackupBrowserDialog({
    super.key,
    required this.initial,
    required this.loadPage,
    required this.onOpen,
  });
  final frb.BridgeBackupList initial;
  final Future<frb.BridgeBackupList> Function(int offset) loadPage;
  final void Function(frb.BridgeBackupItem) onOpen;
  @override
  State<BackupBrowserDialog> createState() => _BackupBrowserDialogState();
}

class _BackupBrowserDialogState extends State<BackupBrowserDialog> {
  late final items = [...widget.initial.items];
  late BigInt total = widget.initial.total;
  bool loading = false, listStale = false;
  String? error, notice;
  Future<void> more() async {
    if (loading) return;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      if (listStale) {
        final fresh = await widget.loadPage(0);
        if (!mounted) return;
        setState(() {
          items
            ..clear()
            ..addAll(fresh.items);
          total = fresh.total;
          listStale = false;
          notice = '备份列表已更新。';
        });
        return;
      }
      final next = await widget.loadPage(items.length);
      if (!mounted) return;
      if (next.total != total ||
          next.items.any((item) => items.any((old) => old.name == item.name))) {
        // Pagination no longer describes one list. Re-read instead of merging
        // old rows with a changed backup catalogue.
        setState(() => listStale = true);
        final fresh = await widget.loadPage(0);
        if (!mounted) return;
        setState(() {
          items
            ..clear()
            ..addAll(fresh.items);
          total = fresh.total;
          listStale = false;
          notice = '备份列表已更新。';
        });
      } else {
        setState(() => items.addAll(next.items));
      }
    } catch (_) {
      if (mounted) setState(() => error = '暂时无法加载备份，请重试。');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  String size(BigInt bytes) {
    final value = bytes.toInt();
    if (value < 1024) return '$value 字节';
    if (value < 1024 * 1024) return '${(value / 1024).toStringAsFixed(1)} KB';
    return '${(value / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  String timestamp(BigInt seconds) {
    final date = DateTime.fromMillisecondsSinceEpoch(seconds.toInt() * 1000)
        .toLocal();
    String pad(int value) => value.toString().padLeft(2, '0');
    return '${date.year}-${pad(date.month)}-${pad(date.day)} ${pad(date.hour)}:${pad(date.minute)}';
  }

  @override
  Widget build(BuildContext context) => KAlertDialog(
    key: const Key('backup-list-dialog'),
    title: const Text('密码库备份'),
    content: SizedBox(
      width: 520,
      height: 300,
      child: items.isEmpty
          ? const Center(child: Text('还没有自动备份。'))
          : ListView(
              children: [
                for (final item in items)
                  KItem(
                    key: ValueKey('backup-${item.name}'),
                    leading: const Icon(Icons.inventory_2_outlined),
                    title: Text(timestamp(item.unixSeconds)),
                    subtitle: Text(
                      '${item.kind == frb.BridgeBackupKind.highRisk ? '高风险操作前' : '每日自动'} · ${size(item.bytes)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: loading || listStale ? null : () => widget.onOpen(item),
                  ),
                if (notice != null && error == null)
                  Text(notice!),
                if (error != null)
                  Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                if (BigInt.from(items.length) < total || error != null)
                  KTextAction(
                    key: const Key('backup-load-more'),
                    onPressed: loading ? null : more,
                    child: loading
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Text(error == null ? '加载更多备份' : '重试'),
                  ),
              ],
            ),
    ),
    actions: [
      KTextAction(
        onPressed: () => Navigator.pop(context),
        child: const Text('关闭'),
      ),
    ],
  );
}
