import 'package:flutter/services.dart';

import '../src/rust/api.dart' as frb;
import 'editing_state.dart';

/// Bounded group metadata from the same Rust session as entry queries.
Future<frb.BridgeGroupPage> readGroupPage(
  BridgeUnlockState session,
  int offset,
) async {
  try {
    final page = await frb.queryGroupPage(
      hostHandle: BigInt.from(session.host),
      sessionHandle: BigInt.from(session.handle),
      epoch: BigInt.from(session.epoch),
      offset: BigInt.from(offset),
    );
    final maxInt = BigInt.from(0x7fffffffffffffff);
    if (page.epoch != BigInt.from(session.epoch) ||
        page.offset != BigInt.from(offset) ||
        page.total < BigInt.zero ||
        page.total > maxInt ||
        page.revision < BigInt.zero || page.revision > maxInt ||
        page.groups.length > 100 ||
        offset < 0 || BigInt.from(offset) > page.total ||
        page.groups.length != (page.total.toInt() - offset).clamp(0, 100) ||
        page.groups.map((item) => item.id).toSet().length != page.groups.length ||
        page.groups.any(
          (group) => group.id.isEmpty || group.parent == group.id ||
              group.depth < 0 || group.entries < BigInt.zero || group.entries > maxInt,
        )) {
      throw StateError('Invalid typed group projection');
    }
    return page;
  } on frb.BridgeReadError catch (error) {
    throw PlatformException(
      code: error.name,
      message: switch (error) {
        frb.BridgeReadError.invalidHandle ||
        frb.BridgeReadError.locked ||
        frb.BridgeReadError.staleEpoch => '密码库已锁定，请重新打开',
        frb.BridgeReadError.conflict => '密码库状态已改变，请重新载入',
        frb.BridgeReadError.resourceLimit => '密码库内容超出可处理范围',
        _ => '无法读取分组，请重新打开密码库',
      },
    );
  } on UnimplementedError {
    rethrow;
  } catch (_) {
    throw PlatformException(
      code: 'bridge_unavailable',
      message: '无法读取分组，请重新打开密码库',
    );
  }
}

const workspaceGroupPageSize = 100;

/// A coherent slice of the Rust group tree. Never publish a partially read
/// slice when a later page belongs to a different revision or request.
Future<({List<frb.BridgeGroupSummary> groups, BigInt revision, int total})?>
readGroupSlice({
  required Future<frb.BridgeGroupPage> Function(int offset) read,
  required bool Function() isCurrent,
  required int count,
  Set<String> previousIDs = const {},
  BigInt? previousRevision,
  int? previousTotal,
  int? maximumTotal,
}) async {
  if (!isCurrent()) return null;
  final ids = {...previousIDs};
  final groups = <frb.BridgeGroupSummary>[];
  var revision = previousRevision;
  var total = previousTotal;
  do {
    final page = await read(ids.length);
    if (!isCurrent()) return null;
    final pageTotal = page.total.toInt();
    revision ??= page.revision;
    total ??= pageTotal;
    if (maximumTotal != null && total > maximumTotal) {
      throw PlatformException(code: 'resourceLimit', message: '密码库分组超出可处理范围');
    }
    if (page.revision != revision ||
        pageTotal != total ||
        (page.groups.isEmpty && ids.length < total) ||
        page.groups.any((item) => !ids.add(item.id))) {
      throw PlatformException(code: 'core_10', message: '分组已改变，请重试加载');
    }
    groups.addAll(page.groups);
  } while (groups.length < count && ids.length < total);
  return (groups: groups, revision: revision, total: total);
}


/// Retry a changed Rust snapshot from the root. An invalidated append must
/// replace the previous projection, even if the retry returns the same IDs.
Future<({
  List<frb.BridgeGroupSummary> groups,
  BigInt revision,
  int total,
  bool append,
})?> readWorkspaceGroups({
  required Future<frb.BridgeGroupPage> Function(int offset) read,
  required bool Function() isCurrent,
  required int count,
  Set<String> previousIDs = const {},
  BigInt? previousRevision,
  int? previousTotal,
  int? maximumTotal,
}) async {
  for (var retry = false; isCurrent(); retry = true) {
    try {
      final result = await readGroupSlice(
        read: read,
        isCurrent: isCurrent,
        count: retry ? previousIDs.length + count : count,
        previousIDs: retry ? const {} : previousIDs,
        previousRevision: retry ? null : previousRevision,
        previousTotal: retry ? null : previousTotal,
        maximumTotal: maximumTotal,
      );
      if (result == null || !isCurrent()) return null;
      return (
        groups: result.groups,
        revision: result.revision,
        total: result.total,
        append: !retry && previousIDs.isNotEmpty,
      );
    } on PlatformException catch (failure) {
      if (!isCurrent()) return null;
      if (retry || !{'core_10', 'conflict'}.contains(failure.code)) rethrow;
    }
  }
  return null;
}
