import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class HistoryDialog extends StatefulWidget {
  const HistoryDialog({
    super.key,
    required this.controllers,
    required this.request,
    required this.restore,
    required this.editable,
  });
  final List<TextEditingController> controllers;
  final Future<Map<String, dynamic>?> Function(String, Map<String, dynamic>)
  request;
  final Future<bool> Function(int, int) restore;
  final bool editable;
  @override
  State<HistoryDialog> createState() => _HistoryDialogState();
}

class _HistoryDialogState extends State<HistoryDialog> {
  List<Map<String, dynamic>> history = [], fields = [];
  int offset = 0, total = 0, revision = 0, view = 0;
  int? selected;
  bool loading = true, restoring = false, confirm = false;
  String? error;
  final Set<int> shown = {};
  final Map<int, Timer> timers = {};
  final Map<int, int> requests = {};
  @override
  void initState() {
    super.initState();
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
    for (final timer in timers.values) {
      timer.cancel();
    }
    super.dispose();
  }

  String message(Object e) => e is PlatformException && e.code == 'core_10'
      ? '条目已改变，请刷新历史记录后重试'
      : e is PlatformException
      ? e.message ?? '无法读取历史记录，请重试'
      : '无法读取历史记录，请重试';
  bool current(int request) =>
      mounted &&
      request == view &&
      (ModalRoute.of(context)?.isCurrent ?? false);
  Future<void> load(int next) async {
    final request = ++view;
    wipe();
    setState(() {
      loading = true;
      selected = null;
      fields = [];
      history = [];
      error = null;
      confirm = false;
    });
    try {
      final data = await widget.request('history', {'offset': next});
      if (!current(request) || data == null) return;
      setState(() {
        history = (data['history'] as List).cast<Map<String, dynamic>>();
        revision = data['revision'] as int;
        total = data['total'] as int;
        offset = next;
      });
    } catch (e) {
      if (current(request)) setState(() => error = message(e));
    } finally {
      if (current(request)) setState(() => loading = false);
    }
  }

  Future<void> choose(int index) async {
    final request = ++view;
    wipe();
    setState(() {
      selected = index;
      fields = [];
      error = null;
      confirm = false;
      loading = true;
    });
    try {
      final data = await widget.request('historyDetail', {
        'index': index,
        'revision': revision,
      });
      if (!current(request) || data == null) return;
      final items = (data['fields'] as List).cast<Map<String, dynamic>>();
      if (items.length > widget.controllers.length)
        throw StateError('bounded metadata');
      setState(() => fields = items);
    } catch (e) {
      if (current(request)) setState(() => error = message(e));
    } finally {
      if (current(request)) setState(() => loading = false);
    }
  }

  Future<void> reveal(int position) async {
    final request = view, index = selected;
    if (index == null || restoring) return;
    final attempt = (requests[position] ?? 0) + 1;
    requests[position] = attempt;
    if (shown.remove(position)) {
      timers.remove(position)?.cancel();
      widget.controllers[position].clear();
      setState(() {});
      return;
    }
    try {
      final data = await widget.request('historyField', {
        'index': index,
        'revision': revision,
        'field': fields[position]['name'],
      });
      if (!current(request) || requests[position] != attempt || data == null)
        return;
      widget.controllers[position].text = data['value'] as String;
      setState(() => shown.add(position));
      timers[position] = Timer(const Duration(seconds: 30), () {
        widget.controllers[position].clear();
        if (current(request)) {
          setState(() => shown.remove(position));
        }
      });
    } catch (e) {
      if (current(request)) setState(() => error = message(e));
    }
  }

  String stamp(String? raw) {
    final value = DateTime.tryParse(raw ?? '')?.toLocal();
    if (value == null) return '日期未记录';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${value.year}-${two(value.month)}-${two(value.day)} ${two(value.hour)}:${two(value.minute)}';
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('历史记录'),
    content: SizedBox(
      width: 760,
      height: 400,
      child: Column(
        children: [
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 220,
                  child: loading && history.isEmpty
                      ? const Center(child: CircularProgressIndicator())
                      : history.isEmpty
                      ? const Center(child: Text('此条目还没有历史记录'))
                      : ListView(
                          children: [
                            for (final item in history)
                              ListTile(
                                key: ValueKey('history-${item['index']}'),
                                selected: selected == item['index'],
                                title: Text(stamp(item['modified'] as String?)),
                                subtitle: Text(
                                  '${item['fields']} 个字段 · ${item['attachments']} 个附件',
                                ),
                                onTap: restoring
                                    ? null
                                    : () => choose(item['index'] as int),
                              ),
                          ],
                        ),
                ),
                const VerticalDivider(),
                Expanded(
                  child: selected == null
                      ? const Center(child: Text('选择版本查看详情'))
                      : loading
                      ? const Center(child: CircularProgressIndicator())
                      : ListView(
                          children: [
                            for (var i = 0; i < fields.length; i++)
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
                                                }[fields[i]['name']] ??
                                                fields[i]['name'] as String,
                                          ),
                                        ),
                                        IconButton(
                                          key: ValueKey('history-field-$i'),
                                          tooltip: shown.contains(i)
                                              ? '隐藏历史字段'
                                              : '查看历史字段',
                                          onPressed: restoring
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
                                        child: TextField(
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
                                          canRequestFocus: false,
                                          enableInteractiveSelection: false,
                                          maxLines: 3,
                                          minLines: 1,
                                          decoration: const InputDecoration(
                                            hintText: '（空）',
                                            border: InputBorder.none,
                                          ),
                                        ),
                                      )
                                    else
                                      const Text('••••••••'),
                                  ],
                                ),
                              ),
                          ],
                        ),
                ),
              ],
            ),
          ),
          if (error != null)
            Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          if (confirm)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Text('将此版本恢复为当前内容，恢复前的内容会另存为一份历史。应用后仍需保存密码库。'),
            ),
          Row(
            children: [
              IconButton(
                tooltip: '上一页历史',
                onPressed: offset > 0 && !loading && !restoring
                    ? () => load(offset - 100)
                    : null,
                icon: const Icon(Icons.chevron_left, semanticLabel: '上一页历史'),
              ),
              Expanded(
                child: Text('$total 个历史版本', textAlign: TextAlign.center),
              ),
              IconButton(
                tooltip: '下一页历史',
                onPressed:
                    offset + history.length < total && !loading && !restoring
                    ? () => load(offset + 100)
                    : null,
                icon: const Icon(Icons.chevron_right, semanticLabel: '下一页历史'),
              ),
            ],
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: restoring ? null : () => load(offset),
        child: const Text('刷新历史记录'),
      ),
      TextButton(
        onPressed: restoring ? null : () => Navigator.pop(context, false),
        child: const Text('关闭'),
      ),
      if (widget.editable)
        FilledButton(
          key: const Key('restore-history'),
          onPressed: selected == null || loading || restoring
              ? null
              : () async {
                  if (!confirm) {
                    setState(() => confirm = true);
                    return;
                  }
                  final request = view, index = selected!;
                  setState(() {
                    restoring = true;
                    error = null;
                  });
                  try {
                    final success = await widget.restore(index, revision);
                    if (current(request) && success)
                      Navigator.pop(context, true);
                  } catch (e) {
                    if (current(request)) setState(() => error = message(e));
                  } finally {
                    if (current(request)) setState(() => restoring = false);
                  }
                },
          child: Text(
            restoring
                ? '正在恢复…'
                : confirm
                ? '确认恢复'
                : '恢复此版本…',
          ),
        ),
    ],
  );
}
