import 'vault_detail_field.dart' show entryFieldRevealDuration;
import 'package:keeplune_ui/keeplune_ui.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'src/rust/api.dart'
    show
        BridgeHistoryPage,
        BridgeHistoryDetail,
        BridgeHistorySummary,
        BridgeEntryField;

class HistoryRestoreSaveResult {
  const HistoryRestoreSaveResult({
    required this.saved,
    required this.staged,
    this.error,
    this.retryBlocked = false,
  });
  final bool saved, staged, retryBlocked;
  final String? error;
}

String historyErrorMessage(
  Object error, {
  bool staged = false,
  bool deleting = false,
}) {
  if (error is! PlatformException)
    return staged
        ? '修改已保留，尚未写入密码库，请重试保存'
        : deleting
        ? '无法读取或删除历史记录，请重试'
        : '无法读取或恢复历史记录，请重试';
  return switch (error.code) {
    'core_10' => '条目已改变，请刷新历史记录后重试',
    'history_save_authorization' => '修改已保留，尚未写入密码库。请授权后重试保存',
    'history_authorization' => deleting ? '尚未授权保存，未删除历史版本' : '尚未授权保存，未恢复历史版本',
    'external_modification' => '密码库文件已改变，不能覆盖。请关闭后处理当前修改',
    'stale' ||
    'closed' ||
    'core_2' ||
    'core_3' ||
    'core_4' => '密码库已锁定或切换，请重新解锁',
    'core_11' => '此历史版本已不存在，请刷新历史记录',
    'core_9' => '历史内容超出可处理范围',
    'history_field_too_large' => '此历史字段超过可显示长度（8 KiB），请使用兼容的密码库应用查看或导出',
    'core_13' || 'file_access' || 'storage' =>
      staged
          ? '修改已保留，尚未写入密码库，请检查空间与权限后重试保存'
          : deleting
          ? '无法保留删除修改，请检查空间与权限后重试'
          : '无法保留恢复修改，请检查空间与权限后重试',
    'backup' || 'core_16' =>
      staged
          ? '修改已保留，尚未写入密码库。无法创建备份，请检查备份位置的空间与权限后重试保存'
          : deleting
          ? '未删除历史版本。无法创建安全备份，请检查备份位置的空间与权限后重试'
          : '未恢复历史版本。无法创建安全备份，请检查备份位置的空间与权限后重试',
    'core_15' || 'save_unconfirmed' =>
      staged ? '修改已保留，但无法确认是否完成保存，请重试保存' : '保存结果需要检查，请关闭后重新打开密码库并按提示恢复',
    'core_14' => '保存结果需要检查，请关闭后重新打开密码库并按提示恢复',
    _ =>
      staged
          ? '修改已保留，尚未写入密码库，请重试保存'
          : deleting
          ? '无法读取或删除历史记录，请重试'
          : '无法读取或恢复历史记录，请重试',
  };
}

class HistoryDialog extends StatefulWidget {
  const HistoryDialog({
    super.key,
    required this.controllers,
    required this.initialRevision,
    required this.page,
    required this.detail,
    required this.field,
    required this.refreshRevision,
    this.restore,
    this.remove,
    this.copyField,
  });
  final List<TextEditingController> controllers;
  final int initialRevision;
  final Future<BridgeHistoryPage?> Function(int offset, int revision) page;
  final Future<BridgeHistoryDetail?> Function(int index, int revision) detail;
  final Future<String?> Function(int index, int revision, String name) field;
  final Future<int?> Function() refreshRevision;
  final Future<HistoryRestoreSaveResult> Function(int, int)? restore;
  final Future<HistoryRestoreSaveResult> Function(int, int)? remove;
  final Future<bool> Function(
    int index,
    int revision,
    String name,
    bool Function() isCurrent,
  )? copyField;
  @override
  State<HistoryDialog> createState() => _HistoryDialogState();
}

class _HistoryDialogState extends State<HistoryDialog> {
  List<BridgeHistorySummary> history = [];
  List<BridgeEntryField> fields = [];
  int? previousOffset, nextOffset;
  int total = 0, revision = 0, view = 0;
  int? selected;
  int copyRequest = 0;
  bool loading = true,
      restoring = false,
      confirm = false,
      staged = false,
      deleting = false,
      retryBlocked = false,
      readFailed = false;
  String? error;
  final Set<int> shown = {};
  final Map<int, Timer> timers = {};
  final Map<int, int> requests = {};
  @override
  void initState() {
    super.initState();
    revision = widget.initialRevision;
    unawaited(load(0));
  }

  void wipe() {
    for (final timer in timers.values) {
      timer.cancel();
    }
    timers.clear();
    shown.clear();
    requests.clear();
    for (final controller in widget.controllers) {
      controller.clear();
    }
  }

  @override
  void dispose() {
    wipe();
    super.dispose();
  }

  String message(Object error) =>
      historyErrorMessage(error, staged: staged, deleting: deleting);
  bool current(int request) =>
      mounted &&
      request == view &&
      (ModalRoute.of(context)?.isCurrent ?? false);
  Future<void> load(int next, {bool refresh = false}) async {
    if (restoring || staged || retryBlocked) return;
    final request = ++view;
    wipe();
    setState(() {
      loading = true;
      selected = null;
      fields = [];
      history = [];
      readFailed = false;
      error = null;
      confirm = false;
    });
    try {
      final expected = refresh ? await widget.refreshRevision() : revision;
      if (!mounted || request != view) return;
      if (expected == null) throw PlatformException(code: 'history_read');
      final data = await widget.page(next, expected);
      if (!current(request)) return;
      if (data == null) throw PlatformException(code: 'history_read');
      if (!refresh && next > 0 && data.total.toInt() != total)
        throw PlatformException(code: 'core_10');
      setState(() {
        history = data.history;
        revision = data.revision.toInt();
        total = data.total.toInt();
        previousOffset = data.previousOffset?.toInt();
        nextOffset = data.nextOffset?.toInt();
      });
    } on UnimplementedError {
      rethrow;
    } catch (e) {
      if (current(request)) setState(() {
        readFailed = true;
        error = message(e);
      });
    } finally {
      if (current(request)) setState(() => loading = false);
    }
  }

  bool sensitive(int position) {
    final field = fields[position];
    final name = field.name.toLowerCase();
    return field.protected || name == 'password' || name == 'otp' ||
        name == 'totp' || name.startsWith('otp') || name.startsWith('timeotp');
  }

  Future<void> choose(int index) async {
    if (restoring || staged || retryBlocked) return;
    final request = ++view;
    wipe();
    setState(() {
      selected = index;
      readFailed = false;
      fields = [];
      error = null;
      confirm = false;
      loading = true;
    });
    try {
      final data = await widget.detail(index, revision);
      if (!current(request) || data == null) return;
      final items = data.fields;
      if (items.length > widget.controllers.length)
        throw StateError('bounded metadata');
      setState(() => fields = items);
      // Ordinary historical fields are readable without a reveal action.
      // Metadata retains the original protection flag; no KDBX edits occur.
      for (var position = 0; position < items.length; position++) {
        if (!current(request)) return;
        if (sensitive(position)) continue;
        try {
          final value = await widget.field(index, revision, items[position].name);
          if (!current(request)) return;
          if (value != null) {
            widget.controllers[position].text = value;
            setState(() => shown.add(position));
          }
        } on UnimplementedError {
          rethrow;
        } catch (e) {
          if (!current(request)) return;
          setState(() => error = message(e));
        }
      }
    } on UnimplementedError {
      rethrow;
    } catch (e) {
      if (current(request)) setState(() {
        readFailed = true;
        error = message(e);
      });
    } finally {
      if (current(request)) setState(() => loading = false);
    }
  }

  Future<void> reveal(int position) async {
    final request = view, index = selected;
    if (index == null || restoring || staged || retryBlocked) return;
    final attempt = (requests[position] ?? 0) + 1;
    requests[position] = attempt;
    if (shown.remove(position)) {
      timers.remove(position)?.cancel();
      widget.controllers[position].clear();
      setState(() {});
      return;
    }
    try {
      final data = await widget.field(index, revision, fields[position].name);
      if (!current(request) || requests[position] != attempt || data == null)
        return;
      widget.controllers[position].text = data;
      setState(() => shown.add(position));
      timers[position] = Timer(entryFieldRevealDuration, () {
        widget.controllers[position].clear();
        if (current(request)) {
          setState(() => shown.remove(position));
        }
      });
    } on UnimplementedError {
      rethrow;
    } catch (e) {
      if (current(request)) setState(() => error = message(e));
    }
  }

  Future<void> copy(int position) async {
    final request = view, index = selected, copyField = widget.copyField;
    if (index == null || copyField == null || restoring || staged || retryBlocked) {
      return;
    }
    final attempt = ++copyRequest;
    bool isCurrent() => current(request) &&
        copyRequest == attempt &&
        selected == index &&
        !restoring &&
        !staged &&
        !retryBlocked;
    try {
      await copyField(
        index,
        revision,
        fields[position].name,
        isCurrent,
      );
    } on UnimplementedError {
      rethrow;
    } catch (e) {
      if (isCurrent()) setState(() => error = message(e));
    }
  }

  String stamp(String? raw) {
    final value = DateTime.tryParse(raw ?? '')?.toLocal();
    if (value == null) return '日期未记录';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${value.year}-${two(value.month)}-${two(value.day)} ${two(value.hour)}:${two(value.minute)}';
  }

  String selectedVersionLabel() {
    for (final item in history) {
      if (item.index.toInt() == selected) return stamp(item.modified);
    }
    return '所选时间';
  }

  Future<void> apply(bool remove) async {
    final action = remove ? widget.remove : widget.restore;
    if (action == null ||
        selected == null ||
        retryBlocked ||
        loading ||
        restoring ||
        (staged && deleting != remove))
      return;
    if ((!confirm || deleting != remove) && !staged) {
      setState(() {
        confirm = true;
        deleting = remove;
      });
      return;
    }
    final request = ++view, index = selected!;
    wipe();
    setState(() {
      restoring = true;
      error = null;
    });
    try {
      final result = await action(index, revision);
      if (!current(request)) return;
      if (result.saved) {
        Navigator.pop(context, true);
      } else {
        setState(() {
          staged = result.staged;
          retryBlocked = result.retryBlocked;
          error =
              result.error ?? (staged ? '修改已保留，尚未写入密码库，请重试保存' : '尚未确认修改，请重试');
        });
      }
    } on UnimplementedError {
      rethrow;
    } catch (e) {
      if (current(request)) setState(() => error = message(e));
    } finally {
      if (current(request)) setState(() => restoring = false);
    }
  }

  void showVersions() {
    if (restoring || staged || retryBlocked) return;
    ++view;
    wipe();
    setState(() {
      selected = null;
      fields = [];
      confirm = false;
      loading = false;
      readFailed = false;
      error = null;
    });
  }

  Widget versionList() => loading && history.isEmpty
                      ? const Center(child: CircularProgressIndicator())
                      : readFailed && history.isEmpty
                      ? const Center(child: Icon(Icons.error_outline))
                      : history.isEmpty
                      ? const Center(child: Text('此条目还没有历史记录'))
                      : ListView(
                          children: [
                            for (final item in history)
                              KItem(
                                key: ValueKey('history-${item.index.toInt()}'),
                                selected: selected == item.index.toInt(),
                                title: Text(stamp(item.modified)),
                                subtitle: Text(
                                  '${item.fields} 个字段 · ${item.attachments} 个附件',
                                ),
                                onTap: restoring || staged || retryBlocked
                                    ? null
                                    : () => choose(item.index.toInt()),
                              ),
                          ],
                        );

  Widget versionDetail({bool showBack = false}) => selected == null
                      ? const Center(child: Text('选择版本查看详情'))
                      : loading && !showBack
                      ? const Center(child: CircularProgressIndicator())
                      : ListView(
                          children: [
                            if (showBack)
                              Align(
                                alignment: Alignment.centerLeft,
                                child: KTextAction.icon(
                                  onPressed: restoring || staged || retryBlocked
                                      ? null
                                      : showVersions,
                                  icon: const Icon(Icons.arrow_back),
                                  label: const Text('历史版本'),
                                ),
                              ),
                            if (loading)
                              const Center(child: CircularProgressIndicator()),
                            for (var i = 0; !loading && i < fields.length; i++)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            const {
                                                  'Title': '标题',
                                                  'UserName': '用户名',
                                                  'Password': '密码',
                                                  'URL': '网址',
                                                  'Notes': '备注',
                                                }[fields[i].name] ??
                                                fields[i].name,
                                          ),
                                        ),
                                        KIconButton(
                                          key: ValueKey(
                                            'copy-history-field-$i',
                                          ),
                                          preventRepeat: true,
                                          tooltip: '复制历史字段',
                                          onPressed:
                                              widget.copyField == null ||
                                                  restoring ||
                                                  staged ||
                                                  retryBlocked
                                              ? null
                                              : () => copy(i),
                                          icon: const Icon(
                                            Icons.copy_outlined,
                                            semanticLabel: '复制历史字段',
                                          ),
                                        ),
                                        if (sensitive(i))
                                          KIconButton(
                                          key: ValueKey('history-field-$i'),
                                          tooltip: shown.contains(i)
                                              ? '隐藏历史字段'
                                              : '查看历史字段',
                                          onPressed:
                                              restoring ||
                                                  staged ||
                                                  retryBlocked
                                              ? null
                                              : () => reveal(i),
                                          icon: Icon(
                                            shown.contains(i)
                                                ? Icons.visibility_off_outlined
                                                : Icons.visibility_outlined,
                                            semanticLabel: shown.contains(i)
                                                ? '隐藏历史字段'
                                                : '查看历史字段',
                                          ),
                                        ),
                                      ],
                                    ),
                                    if (shown.contains(i))
                                      Semantics(
                                        label: '历史字段内容',
                                        child: KTextInput(
                                          autofillHints: null,
                                          enableIMEPersonalizedLearning: false,
                                          enableSuggestions: false,
                                          autocorrect: false,
                                          smartDashesType:
                                              SmartDashesType.disabled,
                                          smartQuotesType:
                                              SmartQuotesType.disabled,
                                          spellCheckConfiguration:
                                              const SpellCheckConfiguration.disabled(),
                                          controller: widget.controllers[i],
                                          readOnly: true,
                                          canRequestFocus: true,
                                          enableInteractiveSelection: true,
                                          maxLines: 3,
                                          minLines: 1,
                                          decoration: const InputDecoration(
                                            hintText: '（空）',
                                            border: InputBorder.none,
                                          ),
                                        ),
                                      )
                                    else
                                      Text(sensitive(i) ? '••••••••' : '暂时无法读取'),
                                  ],
                                ),
                              ),
                          ],
                        );

  @override
  Widget build(BuildContext context) {
    final previous = previousOffset;
    final next = nextOffset;
    return KAlertDialog(
    title: const Text('历史记录'),
    constraints: const BoxConstraints(maxWidth: 808),
    content: SizedBox(
      width: 760,
      height: 400,
      child: Column(
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
                if (constraints.maxWidth < 560 * textScale.clamp(1, 2)) {
                  if (selected == null) return versionList();
                  return versionDetail(showBack: true);
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(width: 220, child: versionList()),
                    const VerticalDivider(),
                    Expanded(child: versionDetail()),
                  ],
                );
              },
            ),
          ),
          if (error != null)
            Semantics(
              liveRegion: true,
              child: Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (confirm || staged)
            Padding(
              padding: EdgeInsets.only(top: 12),
              child: Text(
                staged
                    ? deleting
                          ? '删除修改已保留。重试保存不会再次删除历史。'
                          : '恢复修改已保留。重试保存不会再次恢复或增加历史。'
                    : deleting
                    ? '永久删除${selectedVersionLabel()}的历史版本？不影响当前条目或其他版本。'
                    : '恢复${selectedVersionLabel()}的版本？当前内容会先保留为历史。',
              ),
            ),
          if (!loading && !readFailed && (previous != null || next != null))
            Row(
            children: [
              KIconButton(
                tooltip: '上一页历史',
                onPressed:
                    previous != null &&
                        !loading &&
                        !restoring &&
                        !staged &&
                        !retryBlocked
                    ? () => load(previous)
                    : null,
                icon: const Icon(Icons.chevron_left, semanticLabel: '上一页历史'),
              ),
              Expanded(
                child: Text('$total 个历史版本', textAlign: TextAlign.center),
              ),
              KIconButton(
                tooltip: '下一页历史',
                onPressed:
                    next != null &&
                        !loading &&
                        !restoring &&
                        !staged &&
                        !retryBlocked
                    ? () => load(next)
                    : null,
                icon: const Icon(Icons.chevron_right, semanticLabel: '下一页历史'),
              ),
            ],
          ),
        ],
      ),
    ),
    actions: [
      if (readFailed || (error != null && !staged && !retryBlocked))
        KTextAction(
          onPressed: loading || restoring || staged || retryBlocked
              ? null
              : () => load(0, refresh: true),
          child: const Text('重试加载'),
        ),
      if (confirm && !staged)
        KTextAction(
          onPressed: restoring ? null : () => setState(() => confirm = false),
          child: const Text('取消操作'),
        ),
      KTextAction(
        onPressed: restoring
            ? null
            : () => Navigator.pop(context, false),
        child: const Text('关闭'),
      ),
      if (widget.remove != null)
        KTextAction(
          key: const Key('delete-history'),
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.error,
          ),
          onPressed:
              selected == null ||
                  retryBlocked ||
                  loading ||
                  restoring ||
                  (staged && !deleting)
              ? null
              : () => apply(true),
          child: Text(
            restoring && deleting
                ? '正在保存…'
                : staged && deleting
                ? '重试保存'
                : confirm && deleting
                ? '确认删除'
                : '删除此版本…',
          ),
        ),
      if (widget.restore != null)
        KPrimaryAction(
          key: const Key('restore-history'),
          onPressed:
              selected == null ||
                  retryBlocked ||
                  loading ||
                  restoring ||
                  (staged && deleting)
              ? null
              : () => apply(false),
          child: Text(
            restoring && !deleting
                ? '正在保存…'
                : staged && !deleting
                ? '重试保存'
                : confirm && !deleting
                ? '确认恢复'
                : '恢复此版本…',
          ),
        ),
    ],
    );
  }
}
