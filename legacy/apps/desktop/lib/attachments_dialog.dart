import 'package:keeplune_ui/keeplune_ui.dart';
import 'package:material_ui/material_ui.dart';

import 'src/rust/api.dart' show canPreviewAttachmentText;

import 'package:flutter/services.dart';

import 'src/rust/api.dart' show BridgeAttachmentPage, BridgeAttachmentSummary;

class AttachmentsDialog extends StatefulWidget {
  const AttachmentsDialog({
    super.key,
    required this.request,
    required this.initialRevision,
    required this.refreshRevision,
    this.add,
    this.remove,
    required this.export,
    this.preview,
  });
  final Future<BridgeAttachmentPage?> Function(int, int) request;
  final int initialRevision;
  final Future<int?> Function() refreshRevision;
  final Future<bool> Function(int revision)? add;
  final Future<bool> Function(String name, int revision)? remove;
  final Future<String?> Function(String, int)? preview;
  final Future<bool> Function(String, int) export;
  @override
  State<AttachmentsDialog> createState() => _AttachmentsDialogState();
}

class _AttachmentsDialogState extends State<AttachmentsDialog> {
  List<BridgeAttachmentSummary> items = [];
  int? previousOffset, nextOffset;
  int total = 0, revision = 0, request = 0;
  bool loading = true,
      working = false,
      submissionBlocked = false,
      readFailed = false;
  String? error, status, removing, previewName;
  final previewText = TextEditingController();

  @override
  void dispose() {
    previewText.clear();
    previewText.dispose();
    super.dispose();
  }

  bool canPreview(BridgeAttachmentSummary item) =>
      widget.preview != null &&
      canPreviewAttachmentText(name: item.name, size: item.bytes);

  Future<void> openPreview(BridgeAttachmentSummary item) async {
    if (working || loading || previewName != null) return;
    final id = request;
    setState(() {
      working = true;
      error = null;
      status = null;
      removing = null;
    });
    try {
      final text = await widget.preview!(item.name, revision);
      if (!current(id) || text == null) return;
      previewText.text = text;
      setState(() => previewName = item.name);
    } on UnimplementedError {
      rethrow;
    } catch (_) {
      if (current(id)) {
        setState(() => error = '无法预览此附件，请保存到文件后查看。');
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
      ? (e.code == 'external_modification'
            ? e.message ?? '条目已改变，请刷新附件列表后重试'
            : e.message ?? '无法完成附件操作，请重试')
      : '无法完成附件操作，请重试';
  Future<void> load(
    int next, {
    bool refresh = false,
    bool afterSavedChange = false,
  }) async {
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
        previousOffset = data.previousOffset?.toInt();
        nextOffset = data.nextOffset?.toInt();
        total = data.total.toInt();
        revision = data.revision.toInt();
      });
    } on UnimplementedError {
      rethrow;
    } catch (e) {
      if (current(id))
        setState(() {
          readFailed = true;
          error = afterSavedChange
              ? '附件修改已保存，但暂时无法加载列表。请重试加载。'
              : '暂时无法加载附件列表，请重试。';
        });
    } finally {
      if (current(id)) setState(() => loading = false);
    }
  }

  Future<void> perform(
    Future<bool> Function() action, {
    required String success,
    bool reload = true,
  }) async {
    if (working || (reload && submissionBlocked)) return;
    final id = request;
    setState(() {
      working = true;
      error = null;
      status = null;
    });
    try {
      final accepted = await action();
      if (!current(id) || !accepted) return;
      setState(() => status = success);
      if (reload) await load(0, refresh: true, afterSavedChange: true);
    } on UnimplementedError {
      rethrow;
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
  Widget build(BuildContext context) {
    final previous = previousOffset;
    final next = nextOffset;
    return KAlertDialog(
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
                      decoration: const InputDecoration(
                        border: InputBorder.none,
                      ),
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
                            leading: const Icon(
                              Icons.insert_drive_file_outlined,
                            ),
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
                                    onPressed: working
                                        ? null
                                        : () => openPreview(item),
                                    icon: const Icon(Icons.preview_outlined),
                                  ),
                                KIconButton(
                                  tooltip: '导出附件',
                                  onPressed: working
                                      ? null
                                      : () => perform(
                                          () => widget.export(
                                            item.name,
                                            revision,
                                          ),
                                          success: '已导出附件',
                                          reload: false,
                                        ),
                                  icon: const Icon(
                                    Icons.download_outlined,
                                    semanticLabel: '导出附件',
                                  ),
                                ),
                                if (widget.remove != null)
                                  KIconButton(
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
            if (previewName == null &&
                items.any(
                  (item) => item.bytes >= BigInt.from(10 * 1024 * 1024),
                ))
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
                  Text('删除附件“$removing”？历史记录中的附件会保留。'),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      KTextAction(
                        onPressed: working
                            ? null
                            : () => setState(() => removing = null),
                        child: const Text('取消'),
                      ),
                      KTextAction(
                        onPressed: working
                            ? null
                            : () => perform(
                                () => widget.remove!(removing!, revision),
                                success: '附件已删除',
                              ),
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
            if (previewName == null &&
                !loading &&
                !readFailed &&
                (previous != null || next != null))
              Row(
                children: [
                  KIconButton(
                    tooltip: '上一页附件',
                    onPressed: previous != null && !working && !loading
                        ? () => load(previous)
                        : null,
                    icon: const Icon(
                      Icons.chevron_left,
                      semanticLabel: '上一页附件',
                    ),
                  ),
                  Expanded(
                    child: Text('$total 个附件', textAlign: TextAlign.center),
                  ),
                  KIconButton(
                    tooltip: '下一页附件',
                    onPressed: next != null && !working && !loading
                        ? () => load(next)
                        : null,
                    icon: const Icon(
                      Icons.chevron_right,
                      semanticLabel: '下一页附件',
                    ),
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
        if (widget.add != null && previewName == null)
          KTextAction.icon(
            key: const Key('add-attachment'),
            onPressed:
                working ||
                    loading ||
                    readFailed ||
                    submissionBlocked ||
                    removing != null
                ? null
                : () => perform(() => widget.add!(revision), success: '附件已添加'),
            icon: const Icon(Icons.attach_file),
            label: const Text('添加附件…'),
          ),
        if (readFailed)
          KTextAction(
            onPressed: working || loading || submissionBlocked
                ? null
                : () => load(0, refresh: true),
            child: const Text('重试加载'),
          ),
        KTextAction(
          onPressed: working ? null : () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
      ],
    );
  }
}
