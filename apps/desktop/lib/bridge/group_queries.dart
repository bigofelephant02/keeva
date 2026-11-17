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
        page.revision < BigInt.zero ||
        page.revision > maxInt ||
        page.groups.length > 100 ||
        offset < 0 ||
        BigInt.from(offset) > page.total ||
        page.groups.length != (page.total.toInt() - offset).clamp(0, 100) ||
        page.groups.map((item) => item.id).toSet().length !=
            page.groups.length ||
        page.groups.any(
          (group) =>
              group.id.isEmpty ||
              group.parent == group.id ||
              group.depth < 0 ||
              group.entries < BigInt.zero ||
              group.entries > maxInt,
        )) {
      throw StateError('Invalid typed group projection');
    }
    return page;
  } on frb.BridgeReadError catch (error) {
    throw _groupReadError(error);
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

Future<frb.BridgeGroupSlice> readWorkspaceGroups(
  BridgeUnlockState session, {
  required int count,
  List<String> previousIDs = const [],
  BigInt? previousRevision,
  int? previousTotal,
}) async {
  try {
    return await frb.queryWorkspaceGroups(
      hostHandle: BigInt.from(session.host),
      sessionHandle: BigInt.from(session.handle),
      request: frb.BridgeGroupSliceRequest(
        epoch: BigInt.from(session.epoch),
        count: BigInt.from(count),
        previousIds: previousIDs,
        previousRevision: previousRevision,
        previousTotal:
            previousTotal == null ? null : BigInt.from(previousTotal),
      ),
    );
  } on frb.BridgeReadError catch (error) {
    throw _groupReadError(error);
  }
}

PlatformException _groupReadError(frb.BridgeReadError error) =>
    PlatformException(
      code: error.name,
      message: switch (error) {
        frb.BridgeReadError.invalidHandle ||
        frb.BridgeReadError.locked ||
        frb.BridgeReadError.staleEpoch =>
          '密码库已锁定，请重新打开',
        frb.BridgeReadError.conflict => '密码库状态已改变，请重新载入',
        frb.BridgeReadError.resourceLimit => '密码库内容超出可处理范围',
        _ => '无法读取分组，请重新打开密码库',
      },
    );
