import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'src/rust/api.dart' show BridgeAttachmentPage, BridgeAttachmentSummary;

class AttachmentsDialog extends StatefulWidget {
  const AttachmentsDialog({
    super.key,
    required this.editable,
    required this.request,
    required this.initialRevision,
    required this.refreshRevision,
    required this.action,
  });
  final bool editable;
  final Future<BridgeAttachmentPage?> Function(int, int) request;
  final int initialRevision;
  final Future<int?> Function() refreshRevision;
  final Future<bool> Function(String, Map<String, dynamic>) action;
  @override
  State<AttachmentsDialog> createState() => _AttachmentsDialogState();
}

class _AttachmentsDialogState extends State<AttachmentsDialog> {
  List<BridgeAttachmentSummary> items = [];
  int offset = 0, total = 0, revision = 0, request = 0;
  bool loading = true, working = false, submissionBlocked = false;
  String? error, status, removing;
  @override
  void initState() {
    super.initState();
    revision = widget.initialRevision;
    load(0);
  }

  bool current(int id) =>
      mounted && request == id && (ModalRoute.of(context)?.isCurrent ?? false);
  String message(Object e) => e is PlatformException
      ? (e.code == 'core_10'
            ? e.message ?? '条目已改变，请刷新附件列表后重试'
            : e.message ?? '无法完成附件操作，请重试')
      : '无法完成附件操作，请重试';
  Future<void> load(int next, {bool refresh = false}) async {
    final id = ++request;
    setState(() {
      loading = true;
      error = null;
      removing = null;
    });
    try {
      final expected = refresh ? await widget.refreshRevision() : revision;
      if (!mounted || id != request || expected == null) return;
      final data = await widget.request(next, expected);
      if (!current(id) || data == null) return;
      if (!refresh && next > 0 && data.total.toInt() != total)
        throw PlatformException(code: 'core_10');
      setState(() {
        items = data.attachments;
        offset = next;
        total = data.total.toInt();
        revision = data.revision.toInt();
      });
    } catch (e) {
      if (current(id)) setState(() => error = message(e));
    } finally {
      if (current(id)) setState(() => loading = false);
    }
  }

  Future<void> perform(String method, [String? name]) async {
    if (submissionBlocked && method != 'exportAttachment') return;
    final id = request;
    setState(() {
      working = true;
      error = null;
      status = null;
    });
    try {
      final accepted = await widget.action(method, {
        'revision': revision,
        if (name != null) 'name': name,
      });
      if (!current(id) || !accepted) return;
      if (method == 'exportAttachment') {
        setState(() => status = '已导出附件');
      } else {
        await load(0, refresh: true);
      }
    } catch (e) {
      if (current(id))
        setState(() {
          if (e is PlatformException &&
              [
                'workspace_unconfirmed',
                'core_14',
                'core_15',
              ].contains(e.code)) {
            submissionBlocked = true;
            removing = null;
            error = '无法确认提交结果，请关闭后重新打开密码库核对';
          } else {
            error = message(e);
          }
        });
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  String size(int bytes) => bytes >= 1024 * 1024
      ? '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB'
      : bytes >= 1024
      ? '${(bytes / 1024).toStringAsFixed(1)} KB'
      : '$bytes 字节';
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('附件'),
    content: SizedBox(
      width: 600,
      height: 340,
      child: Column(
        children: [
          Expanded(
            child: loading
                ? const Center(child: CircularProgressIndicator())
                : items.isEmpty
                ? const Center(child: Text('此条目没有附件'))
                : ListView(
                    children: [
                      for (final item in items)
                        ListTile(
                          key: ValueKey('attachment-${item.name}'),
                          leading: const Icon(Icons.insert_drive_file_outlined),
                          title: Text(
                            item.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(size(item.bytes.toInt())),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: '导出附件',
                                onPressed: working
                                    ? null
                                    : () => perform(
                                        'exportAttachment',
                                        item.name,
                                      ),
                                icon: const Icon(
                                  Icons.download_outlined,
                                  semanticLabel: '导出附件',
                                ),
                              ),
                              if (widget.editable)
                                IconButton(
                                  tooltip: '删除附件',
                                  onPressed: working || submissionBlocked
                                      ? null
                                      : () => setState(() {
                                          removing = item.name;
                                          status = null;
                                          error = null;
                                        }),
                                  icon: const Icon(
                                    Icons.delete_outline,
                                    semanticLabel: '删除附件',
                                  ),
                                ),
                            ],
                          ),
                        ),
                    ],
                  ),
          ),
          if (removing != null)
            Column(
              children: [
                const Text('删除此附件并保存？历史记录中的附件会保留。'),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: working
                          ? null
                          : () => setState(() => removing = null),
                      child: const Text('取消'),
                    ),
                    TextButton(
                      onPressed: working
                          ? null
                          : () => perform('removeAttachment', removing),
                      child: const Text('确认删除'),
                    ),
                  ],
                ),
              ],
            ),
          if (error != null)
            Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          if (status != null) Text(status!),
          if (working) const LinearProgressIndicator(),
          Row(
            children: [
              IconButton(
                tooltip: '上一页附件',
                onPressed: offset > 0 && !working && !loading
                    ? () => load(offset - 100)
                    : null,
                icon: const Icon(Icons.chevron_left, semanticLabel: '上一页附件'),
              ),
              Expanded(child: Text('$total 个附件', textAlign: TextAlign.center)),
              IconButton(
                tooltip: '下一页附件',
                onPressed: offset + items.length < total && !working && !loading
                    ? () => load(offset + 100)
                    : null,
                icon: const Icon(Icons.chevron_right, semanticLabel: '下一页附件'),
              ),
            ],
          ),
        ],
      ),
    ),
    actions: [
      if (widget.editable)
        TextButton.icon(
          key: const Key('add-attachment'),
          onPressed: working || loading || submissionBlocked
              ? null
              : () => perform('addAttachment'),
          icon: const Icon(Icons.attach_file),
          label: const Text('添加附件…'),
        ),
      TextButton(
        onPressed: working || submissionBlocked
            ? null
            : () => load(0, refresh: true),
        child: const Text('刷新附件列表'),
      ),
      TextButton(
        onPressed: working ? null : () => Navigator.pop(context),
        child: const Text('关闭'),
      ),
    ],
  );
}
