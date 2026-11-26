enum EntryOrder {
  title('标题'),
  created('创建日期'),
  modified('修改日期');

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

String entryOrderGroup(Map<String, dynamic> entry, EntryOrder order) {
  if (order == EntryOrder.title) return entry['titleGroup'] as String? ?? '#';
  final value =
      entry[order == EntryOrder.created ? 'createdAt' : 'modifiedAt'] as int?;
  if (value == null || value.abs() > 8640000000000) return '日期未知';
  final date = DateTime.fromMillisecondsSinceEpoch(
    value * 1000,
    isUtc: true,
  ).toLocal();
  return '${date.year}年${date.month}月';
}
