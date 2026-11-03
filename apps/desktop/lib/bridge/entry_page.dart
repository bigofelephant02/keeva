import '../src/rust/api.dart' as frb;

String entryPageErrorMessage(frb.BridgeReadError error) => switch (error) {
  frb.BridgeReadError.invalidArgument => '条目列表请求无效，请重试',
  frb.BridgeReadError.invalidHandle ||
  frb.BridgeReadError.locked ||
  frb.BridgeReadError.staleEpoch => '密码库已锁定，请重新打开',
  frb.BridgeReadError.unsupportedFormat => '当前密码库格式不支持读取条目列表',
  frb.BridgeReadError.resourceLimit => '密码库内容超出可处理范围',
  frb.BridgeReadError.conflict => '密码库状态已改变，请重新载入',
  frb.BridgeReadError.notFound => '条目列表已不存在，请重新打开密码库',
  frb.BridgeReadError.authenticationFailed ||
  frb.BridgeReadError.invalidDatabase ||
  frb.BridgeReadError.invalidKeyFile ||
  frb.BridgeReadError.internal => '无法读取条目列表，请重新打开密码库',
};

/// Minimal list projection used by both FRB and the legacy channel.
class BridgeEntryPage {
  const BridgeEntryPage({
    required this.epoch,
    required this.total,
    required this.entries,
    this.revision,
    this.offset = 0,
  });
  final int epoch;
  final int? revision;
  final int offset;
  final int total;
  final List<Map<String, dynamic>> entries;

  static BridgeEntryPage? fromFrb(frb.BridgeEntryPage page) {
    final maxInt = BigInt.from(0x7fffffffffffffff);
    if (page.epoch < BigInt.zero ||
        page.epoch > maxInt ||
        page.offset < BigInt.zero ||
        page.offset > maxInt ||
        page.total < BigInt.zero ||
        page.total > maxInt ||
        page.revision < BigInt.zero || page.revision > maxInt ||
        page.entries.length > 100 ||
        page.entries.map((entry) => entry.id).toSet().length != page.entries.length ||
        page.entries.any((entry) => entry.id.isEmpty)) {
      return null;
    }
    return BridgeEntryPage(
      epoch: page.epoch.toInt(),
      revision: page.revision.toInt(),
      offset: page.offset.toInt(),
      total: page.total.toInt(),
      entries: [
        for (final entry in page.entries)
          {'id': entry.id, 'title': entry.title, 'username': entry.username, 'iconIndex': entry.iconIndex, 'entryType': entry.entryType, 'createdAt': entry.createdAt?.toInt(), 'modifiedAt': entry.modifiedAt?.toInt()},
      ],
    );
  }

  static BridgeEntryPage? parse(Object? raw) {
    if (raw is! Map ||
        raw['epoch'] is! int ||
        raw['total'] is! int ||
        raw['entries'] is! List) {
      return null;
    }
    final entries = <Map<String, dynamic>>[];
    for (final value in raw['entries'] as List) {
      if (value is! Map || value['id'] is! String) return null;
      entries.add(Map<String, dynamic>.from(value));
    }
    return BridgeEntryPage(
      epoch: raw['epoch'] as int,
      total: raw['total'] as int,
      entries: entries,
    );
  }
}
