import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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
  bool loading = false;
  String? error;
  Future<void> more() async {
    if (loading) return;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final next = await widget.loadPage(items.length);
      if (!mounted) return;
      if (next.total != total ||
          next.items.any((item) => items.any((old) => old.name == item.name))) {
        throw PlatformException(
          code: 'backup_changed',
          message: '备份列表已改变，请关闭后重新浏览',
        );
      }
      setState(() => items.addAll(next.items));
    } on PlatformException catch (e) {
      if (mounted) setState(() => error = e.message ?? '无法读取备份，请重试');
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
  Widget build(BuildContext context) => AlertDialog(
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
                  ListTile(
                    key: ValueKey('backup-${item.name}'),
                    leading: const Icon(Icons.inventory_2_outlined),
                    title: Text(timestamp(item.unixSeconds)),
                    subtitle: Text(
                      '${item.kind == frb.BridgeBackupKind.highRisk ? '高风险操作前' : '每日自动'} · ${size(item.bytes)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: loading ? null : () => widget.onOpen(item),
                  ),
                if (error != null)
                  Semantics(liveRegion: true, child: Text(error!)),
                if (BigInt.from(items.length) < total)
                  TextButton(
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
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('关闭'),
      ),
    ],
  );
}
