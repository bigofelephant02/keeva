import 'package:lpinyin/lpinyin.dart';

enum EntryOrder {
  title('标题'), created('创建日期'), modified('修改日期'), recent('最近使用');
  const EntryOrder(this.label);
  final String label;
  bool get defaultDescending => this != EntryOrder.title;
}

class EntryListSort {
  const EntryListSort({this.order = EntryOrder.title, this.descending = false});

  final EntryOrder order;
  final bool descending;

  EntryListSort select(EntryOrder next) => EntryListSort(
    order: next,
    descending: next == order ? !descending : next.defaultDescending,
  );
}

String titleOrderKey(String title) => PinyinHelper.getPinyinE(
  title.trim(), separator: '', defPinyin: '#', format: PinyinFormat.WITHOUT_TONE,
).toUpperCase();

void orderEntries(List<Map<String, dynamic>> entries, EntryOrder order,
    bool descending, List<String> recent) {
  final positions = {for (var i = 0; i < recent.length; i++) recent[i]: i};
  final keys = {for (final entry in entries) entry['id']: titleOrderKey(entry['title'] as String? ?? '')};
  entries.sort((a, b) {
    int result;
    if (order == EntryOrder.title) {
      final ak = keys[a['id']]!, bk = keys[b['id']]!;
      final ag = _letterGroup(ak), bg = _letterGroup(bk);
      result = ag == bg ? ak.compareTo(bk) : (ag == '#' ? 1 : bg == '#' ? -1 : ag.compareTo(bg));
    } else if (order == EntryOrder.recent) {
      final ap = positions[a['id']], bp = positions[b['id']];
      if (ap == null || bp == null) {
        result = ap == bp ? 0 : ap == null ? 1 : -1;
        if (result != 0) return result; // Unused entries always remain last.
      } else {
        result = bp.compareTo(ap); // Ascending: least recent first.
      }
    } else {
      final key = order == EntryOrder.created ? 'createdAt' : 'modifiedAt';
      final at = a[key] as int?, bt = b[key] as int?;
      if (at == null || bt == null) {
        result = at == bt ? 0 : at == null ? 1 : -1;
        if (result != 0) return result;
      } else {
        result = at.compareTo(bt);
      }
    }
    if (result == 0) result = keys[a['id']]!.compareTo(keys[b['id']]!);
    if (result == 0) result = (a['id'] as String).compareTo(b['id'] as String);
    return descending ? -result : result;
  });
}

String _letterGroup(String key) => key.isNotEmpty && RegExp(r'^[A-Z]').hasMatch(key) ? key[0] : '#';
String entryOrderGroup(Map<String, dynamic> entry, EntryOrder order, List<String> recent) {
  if (order == EntryOrder.title) return _letterGroup(titleOrderKey(entry['title'] as String? ?? ''));
  if (order == EntryOrder.recent) return recent.contains(entry['id']) ? '最近使用' : '暂无使用记录';
  final value = entry[order == EntryOrder.created ? 'createdAt' : 'modifiedAt'] as int?;
  if (value == null || value.abs() > 8640000000000) return '日期未知';
  final date = DateTime.fromMillisecondsSinceEpoch(value * 1000, isUtc: true).toLocal();
  return '${date.year}年${date.month}月';
}
