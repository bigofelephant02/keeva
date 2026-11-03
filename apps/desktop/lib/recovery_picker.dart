import 'package:keeplune_ui/keeplune_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class RecoveryPicker extends StatefulWidget {
  const RecoveryPicker({super.key, required this.load});
  final Future<Map<String, dynamic>?> Function(int) load;
  @override
  State<RecoveryPicker> createState() => _RecoveryPickerState();
}

class _RecoveryPickerState extends State<RecoveryPicker> {
  List<Map<String, dynamic>> items = [];
  final List<int> previous = [];
  int offset = 0, request = 0, lastRequested = 0;
  List<int> pendingHistory = [];
  int? next;
  bool loading = true;
  String? error;
  @override
  void initState() {
    super.initState();
    fetch(0);
  }

  Future<void> fetch(int start, {List<int>? history}) async {
    final current = ++request;
    lastRequested = start;
    final nextHistory = List<int>.of(history ?? previous);
    pendingHistory = nextHistory;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final page = await widget.load(start);
      if (!mounted || current != request) return;
      if (page == null) throw const FormatException();
      final values = (page['items'] as List).cast<Map>();
      final following = page['next'] as int?;
      if (values.length > 20 ||
          (following != null && (following <= start || following > 8192))) {
        throw const FormatException();
      }
      setState(() {
        items = values
            .map((value) => Map<String, dynamic>.from(value))
            .toList();
        previous
          ..clear()
          ..addAll(nextHistory);
        offset = start;
        next = following;
        loading = false;
      });
    } on PlatformException catch (e) {
      if (mounted && current == request)
        setState(() {
          loading = false;
          error = e.message ?? '无法检查保留的修改，请重试。';
        });
    } catch (_) {
      if (mounted && current == request)
        setState(() {
          loading = false;
          error = '无法检查保留的修改，请重试。';
        });
    }
  }

  @override
  Widget build(BuildContext context) => KAlertDialog(
    title: const Text('恢复未保存的修改'),
    content: SizedBox(
      width: 480,
      height: 360,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('选择保留的修改，使用最后一次设置的主密码验证，再保存为新密码库。无需打开原文件。'),
          const SizedBox(height: 16),
          Expanded(
            child: loading
                ? const Center(child: CircularProgressIndicator())
                : error != null
                ? Center(child: Text(error!))
                : items.isEmpty
                ? Center(
                    child: Text(
                      next == null && previous.isEmpty
                          ? '没有保留的修改'
                          : '这一页没有保留的修改',
                    ),
                  )
                : ListView.builder(
                    itemCount: items.length,
                    itemBuilder: (context, index) {
                      final item = items[index];
                      return KItem(
                        key: Key('recovery-item-$index'),
                        leading: const Icon(Icons.restore_outlined),
                        title: Text(
                          item['name'] as String,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          item['unavailable'] == true
                              ? '暂时无法检查，选择后可重试'
                              : '验证后保存为新密码库',
                        ),
                        onTap: () =>
                            Navigator.pop(context, item['id'] as String),
                      );
                    },
                  ),
          ),
          if (!loading && error == null && (next != null || previous.isNotEmpty))
            Row(
              children: [
                KTextAction(
                  onPressed: previous.isEmpty
                      ? null
                      : () {
                          fetch(
                            previous.last,
                            history: previous.sublist(0, previous.length - 1),
                          );
                        },
                  child: const Text('上一页'),
                ),
                const Spacer(),
                KTextAction(
                  onPressed: next == null
                      ? null
                      : () {
                          fetch(next!, history: [...previous, offset]);
                        },
                  child: const Text('继续查找'),
                ),
              ],
            ),
        ],
      ),
    ),
    actions: [
      if (error != null)
        KTextAction(
          onPressed: () => fetch(lastRequested, history: pendingHistory),
          child: const Text('重试'),
        ),
      KTextAction(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
    ],
  );
}
