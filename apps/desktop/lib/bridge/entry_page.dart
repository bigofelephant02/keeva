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
  frb.BridgeReadError.permissionDenied => '没有权限读取密码库。',
  frb.BridgeReadError.storageUnavailable => '暂时无法读取密码库，请重试。',
  frb.BridgeReadError.recoveryRequired => '上次保存需要核对，请重新打开密码库。',
  frb.BridgeReadError.commitUncertain => '无法确认保存结果，请重新打开密码库核对。',
  frb.BridgeReadError.authenticationFailed ||
  frb.BridgeReadError.invalidDatabase ||
  frb.BridgeReadError.invalidKeyFile ||
  frb.BridgeReadError.internal ||
  frb.BridgeReadError.retirementUnconfirmed => '无法读取条目列表，请重新打开密码库',
};

/// Minimal list projection from the typed Rust query.
class BridgeEntryPage {
  const BridgeEntryPage({
    required this.epoch,
    required this.total,
    required this.entries,
    required this.revision,
    this.offset = 0,
    this.previousOffset,
    this.nextOffset,
  });
  final int epoch;
  final int revision;
  final int offset;
  final int total;
  final int? previousOffset, nextOffset;
  final List<Map<String, dynamic>> entries;

  static BridgeEntryPage? fromFrb(frb.BridgeEntryPage page) {
    final maxInt = BigInt.from(0x7fffffffffffffff);
    bool invalidOffset(BigInt? offset) =>
        offset != null && (offset < BigInt.zero || offset > maxInt);
    if (invalidOffset(page.previousOffset) ||
        invalidOffset(page.nextOffset) ||
        page.epoch < BigInt.zero ||
        page.epoch > maxInt ||
        page.offset < BigInt.zero ||
        page.offset > maxInt ||
        page.total < BigInt.zero ||
        page.total > maxInt ||
        page.revision < BigInt.zero ||
        page.revision > maxInt) {
      return null;
    }
    return BridgeEntryPage(
      epoch: page.epoch.toInt(),
      revision: page.revision.toInt(),
      offset: page.offset.toInt(),
      total: page.total.toInt(),
      previousOffset: page.previousOffset?.toInt(),
      nextOffset: page.nextOffset?.toInt(),
      entries: [
        for (final entry in page.entries)
          {
            'id': entry.id,
            'title': entry.title,
            'titleGroup': entry.titleGroup,
            'username': entry.username,
            'iconIndex': entry.iconIndex,
            'entryType': entry.entryType,
            'createdAt': entry.createdAt?.toInt(),
            'modifiedAt': entry.modifiedAt?.toInt(),
            if (entry.recycleOrigin != null)
              'recycleOrigin': entry.recycleOrigin,
          },
      ],
    );
  }
}
