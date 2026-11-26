import 'package:flutter/services.dart';

import '../src/rust/api.dart' as frb;
import 'editing_state.dart';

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
        previousTotal: previousTotal == null
            ? null
            : BigInt.from(previousTotal),
      ),
    );
  } on frb.BridgeReadError catch (error) {
    throw _groupReadError(error);
  } on UnimplementedError {
    rethrow;
  } on PlatformException {
    rethrow;
  } catch (_) {
    throw PlatformException(
      code: 'bridge_unavailable',
      message: '无法读取分组，请重新打开密码库',
    );
  }
}

PlatformException _groupReadError(frb.BridgeReadError error) =>
    PlatformException(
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
