import 'package:flutter/services.dart';

import '../bridge/entry_page.dart';
import 'entry_order.dart';

/// Collects one stable, bounded Rust projection for sorting and local filters.
Future<List<Map<String, dynamic>>?> collectWorkspaceEntries({
  required Future<BridgeEntryPage> Function(int offset) read,
  required bool Function() isCurrent,
  int? expectedEpoch,
  Set<String>? wanted,
}) async {
  final matches = <Map<String, dynamic>>[];
  if (wanted?.isEmpty == true) return matches;
  final seen = <String>{};
  int? revision, epoch, total;
  var offset = 0;
  do {
    final page = await read(offset);
    if (!isCurrent() ||
        (expectedEpoch != null && page.epoch != expectedEpoch)) {
      return null;
    }
    if (page.revision == null ||
        (revision != null && revision != page.revision) ||
        (epoch != null && epoch != page.epoch) ||
        (total != null && total != page.total)) {
      throw PlatformException(code: 'core_10', message: '条目列表已改变，请重试加载');
    }
    revision = page.revision;
    epoch = page.epoch;
    total = page.total;
    if (total > 50000) {
      throw PlatformException(code: 'list_limit', message: '条目较多，请先缩小搜索或分组范围');
    }
    for (final entry in page.entries) {
      final id = entry['id'] as String;
      if (!seen.add(id)) {
        throw PlatformException(code: 'core_10', message: '条目列表已改变，请重试加载');
      }
      if (wanted == null || wanted.contains(id)) matches.add(entry);
    }
    offset += page.entries.length;
    if (page.entries.isEmpty && offset < total) {
      throw PlatformException(code: 'core_10', message: '条目列表已改变，请重试加载');
    }
  } while (offset < total &&
      (wanted == null || matches.length < wanted.length));
  return matches;
}

const workspaceEntryPageSize = 100;

({List<Map<String, dynamic>> entries, int total, int offset})
sortWorkspaceEntryPage(
  List<Map<String, dynamic>> matches, {
  required EntryOrder order,
  required bool descending,
  required List<String> recent,
  required int offset,
}) {
  orderEntries(matches, order, descending, recent);
  final last = matches.isEmpty ? 0
      : (matches.length - 1) ~/ workspaceEntryPageSize * workspaceEntryPageSize;
  final start = offset.clamp(0, last);
  return (
    entries: matches.skip(start).take(workspaceEntryPageSize).toList(),
    total: matches.length,
    offset: start,
  );
}
