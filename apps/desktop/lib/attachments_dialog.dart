import 'package:keeplune_ui/keeplune_ui.dart';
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
    this.action,
    this.export,
    this.preview,
    this.allowAdd = true,
    this.isSavePending,
  }) : assert(!editable || action != null);
  final bool editable, allowAdd;
  final bool Function()? isSavePending;
  final Future<BridgeAttachmentPage?> Function(int, int) request;
  final int initialRevision;
  final Future<int?> Function() refreshRevision;
  final Future<bool> Function(String, Map<String, dynamic>)? action;
  final Future<String?> Function(String, int)? preview;
  final Future<bool> Function(String, int)? export;
  @override
  State<AttachmentsDialog> createState() => _AttachmentsDialogState();
}

class _AttachmentsDialogState extends State<AttachmentsDialog> {
  List<BridgeAttachmentSummary> items = [];
  int offset = 0, total = 0, revision = 0, request = 0;
  bool loading = true, working = false, submissionBlocked = false, readFailed = false;
  String? error, status, removing, previewName;
  final previewText = TextEditingController();
  bool get savePending => widget.isSavePending?.call() ?? false;

  @override
  void dispose() {
    previewText.clear();
    previewText.dispose();
    super.dispose();
  }

  bool canPreview(BridgeAttachmentSummary item) =>
      widget.preview != null && item.bytes <= BigInt.from(256 * 1024) &&
      const {'txt', 'md', 'csv', 'json', 'xml', 'yaml', 'yml', 'ini', 'conf', 'log'}
          .contains(item.name.split('.').last.toLowerCase());

  Future<void> openPreview(BridgeAttachmentSummary item) async {
    if (working || loading || savePending || previewName != null) return;
    final id = request;
    setState(() { working = true; error = null; status = null; removing = null; });
    try {
      final text = await widget.preview!(item.name, revision);
      if (!current(id) || text == null) return;
      previewText.text = text;
      setState(() => previewName = item.name);
    } catch (_) {
      if (current(id)) {
        setState(() => error = widget.action == null
            ? '无法预览此附件，请重试。'
            : '无法预览此附件，请保存到文件后查看。');
      }
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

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
  Future<void> load(int next, {bool refresh = false, bool afterSavedChange = false}) async {
    final id = ++request;
    setState(() {
      loading = true;
      readFailed = false;
      error = null;
      removing = null;
    });
    try {
      final expected = refresh ? await widget.refreshRevision() : revision;
      if (!mounted || id != request) return;
      if (expected == null) throw PlatformException(code: 'attachment_read');
      final data = await widget.request(next, expected);
      if (!current(id)) return;
      if (data == null) throw PlatformException(code: 'attachment_read');
      if (!refresh && next > 0 && data.total.toInt() != total)
        throw PlatformException(code: 'core_10');
      setState(() {
        items = data.attachments;
        offset = next;
        total = data.total.toInt();
        revision = data.revision.toInt();
      });
    } catch (e) {
      if (current(id)) setState(() {
        readFailed = true;
        error = afterSavedChange
            ? '附件修改已保存，但暂时无法加载列表。请重试加载。'
            : '暂时无法加载附件列表，请重试。';
      });
    } finally {
      if (current(id)) setState(() => loading = false);
    }
  }

  Future<void> perform(String method, [String? name]) async {
    final action = widget.action;
    final export = widget.export;
    final exporting = method == 'exportAttachment';
    if (exporting ? export == null || name == null : action == null || submissionBlocked) {
      return;
    }
    if (savePending) {
      final retry = removing == null
          ? method == 'addAttachment'
          : method == 'removeAttachment' && name == removing;
      if (!retry) return;
    }
    final id = request;
    setState(() {
      working = true;
      error = null;
      status = null;
    });
    try {
      final accepted = exporting
          ? await export!(name!, revision)
          : await action!(method, {
              'revision': revision,
              if (name != null) 'name': name,
            });
      if (!current(id) || !accepted) return;
      if (exporting) {
        setState(() => status = '已导出附件');
      } else {
        setState(() => status = method == 'addAttachment' ? '附件已添加' : '附件已删除');
        await load(0, refresh: true, afterSavedChange: true);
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
  Widget build(BuildContext context) => KAlertDialog(
    title: Text(previewName ?? '附件'),
    content: SizedBox(
      width: 600,
      height: 340,
      child: Column(
        children: [
          Expanded(
            child: previewName != null
                ? KTextInput(
                    controller: previewText,
                    readOnly: true,
                    expands: true,
                    maxLines: null,
                    minLines: null,
                    enableIMEPersonalizedLearning: false,
                    enableSuggestions: false,
                    autocorrect: false,
                    autofillHints: null,
                    style: const TextStyle(fontFamily: 'monospace'),
                    decoration: const InputDecoration(border: InputBorder.none),
                  )
                : loading
                ? const Center(child: CircularProgressIndicator())
                : readFailed
                ? const Center(child: Icon(Icons.error_outline))
                : items.isEmpty
                ? const Center(child: Text('此条目没有附件'))
                : ListView(
                    children: [
                      for (final item in items)
                        KItem(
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
                              if (canPreview(item))
                                KIconButton(
                                  tooltip: '预览附件',
                                  onPressed: working ? null : () => openPreview(item),
                                  icon: const Icon(Icons.preview_outlined),
                                ),
                              if (widget.export != null)
                                KIconButton(
                                  tooltip: '导出附件',
                                  onPressed: working || savePending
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
                                KIconButton(
                                  tooltip: '删除附件',
                                  onPressed: working || submissionBlocked || savePending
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
          if (previewName == null && items.any((item) => item.bytes >= BigInt.from(10 * 1024 * 1024)))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                '大附件可能增加打开、保存和备份时间，历史版本也可能保留附件。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          if (removing != null)
            Column(
              children: [
                Text(savePending
                    ? '附件删除已保留，尚未写入密码库。'
                    : '删除附件“$removing”？历史记录中的附件会保留。'),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    KTextAction(
                      onPressed: working || savePending
                          ? null
                          : () => setState(() => removing = null),
                      child: const Text('取消'),
                    ),
                    KTextAction(
                      onPressed: working
                          ? null
                          : () => perform('removeAttachment', removing),
                      child: Text(savePending ? '重试保存' : '确认删除'),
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
          if (previewName == null && !loading && !readFailed && total > 100)
            Row(
            children: [
              KIconButton(
                tooltip: '上一页附件',
                onPressed: offset > 0 && !working && !loading && !savePending
                    ? () => load(offset - 100)
                    : null,
                icon: const Icon(Icons.chevron_left, semanticLabel: '上一页附件'),
              ),
              Expanded(child: Text('$total 个附件', textAlign: TextAlign.center)),
              KIconButton(
                tooltip: '下一页附件',
                onPressed: offset + items.length < total && !working && !loading && !savePending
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
      if (previewName != null)
        KTextAction.icon(
          onPressed: () => setState(() {
            previewText.clear();
            previewName = null;
          }),
          icon: const Icon(Icons.arrow_back),
          label: const Text('返回附件'),
        ),
      if (widget.editable && widget.allowAdd && previewName == null)
        KTextAction.icon(
          key: const Key('add-attachment'),
          onPressed: working || loading || readFailed || submissionBlocked ||
                  removing != null
              ? null
              : () => perform('addAttachment'),
          icon: const Icon(Icons.attach_file),
          label: Text(savePending && removing == null ? '重试保存' : '添加附件…'),
        ),
      if (readFailed)
        KTextAction(
          onPressed: working || loading || submissionBlocked
              ? null
              : () => load(0, refresh: true),
          child: const Text('重试加载'),
        ),
      KTextAction(
        onPressed: working || savePending ? null : () => Navigator.pop(context),
        child: const Text('关闭'),
      ),
    ],
  );
}
