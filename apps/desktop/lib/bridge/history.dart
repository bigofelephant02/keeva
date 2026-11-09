import 'dart:convert';

import 'package:flutter/services.dart';

import '../platform/safe_write_access.dart';
import '../src/rust/api.dart' as frb;
import 'editing_state.dart';
import 'safe_save.dart';

const historyPageLimit = 100;
const _maximum = 0x7fffffffffffffff;
PlatformException historyReadError(
  frb.BridgeReadError error, {
  bool field = false,
}) => PlatformException(
  code: switch (error) {
    frb.BridgeReadError.invalidArgument => 'core_1',
    frb.BridgeReadError.invalidHandle => 'core_2',
    frb.BridgeReadError.locked => 'core_3',
    frb.BridgeReadError.staleEpoch => 'core_4',
    frb.BridgeReadError.conflict => 'core_10',
    frb.BridgeReadError.notFound => 'core_11',
    frb.BridgeReadError.resourceLimit =>
      field ? 'history_field_too_large' : 'core_9',
    _ => 'core_255',
  },
  message: field && error == frb.BridgeReadError.resourceLimit
      ? '此历史字段超过可显示长度（8 KiB），请使用兼容的密码库应用查看或导出'
      : '无法读取历史记录，请刷新或重新打开密码库',
);
void _current(bool Function() current) {
  if (!current()) throw historyReadError(frb.BridgeReadError.staleEpoch);
}

void _input(String id, int revision) {
  if (id.isEmpty ||
      utf8.encode(id).length > 256 ||
      revision < 0 ||
      revision > _maximum)
    throw historyReadError(frb.BridgeReadError.invalidArgument);
}

int historyTransportInt(BigInt value) {
  if (value < BigInt.zero || value > BigInt.from(_maximum))
    throw StateError('Invalid bounded history integer');
  return value.toInt();
}

void _identity(
  BigInt epoch,
  BigInt revision,
  BridgeUnlockState session,
  int expected,
) {
  if (epoch != BigInt.from(session.epoch))
    throw historyReadError(frb.BridgeReadError.staleEpoch);
  if (revision != BigInt.from(expected))
    throw historyReadError(frb.BridgeReadError.conflict);
}

Future<T> _read<T>(Future<T> Function() action, {bool field = false}) async {
  try {
    return await action();
  } on frb.BridgeReadError catch (e) {
    throw historyReadError(e, field: field);
  } on UnimplementedError {
    rethrow;
  } on PlatformException {
    rethrow;
  } catch (_) {
    throw PlatformException(
      code: 'bridge_unavailable',
      message: '无法读取历史记录，请刷新或重新打开密码库',
    );
  }
}

Future<frb.BridgeHistoryPage> readHistoryPage(
  BridgeUnlockState session,
  String id,
  int revision,
  int offset, {
  int limit = historyPageLimit,
  required bool Function() isCurrent,
}) async {
  _current(isCurrent);
  _input(id, revision);
  if (offset < 0 || limit < 1 || limit > historyPageLimit)
    throw historyReadError(frb.BridgeReadError.invalidArgument);
  return _read(() async {
    final page = await frb.queryEntryHistoryPage(
      hostHandle: BigInt.from(session.host),
      sessionHandle: BigInt.from(session.handle),
      epoch: BigInt.from(session.epoch),
      entryId: id,
      expectedRevision: BigInt.from(revision),
      offset: BigInt.from(offset),
      limit: limit,
    );
    _current(isCurrent);
    _identity(page.epoch, page.revision, session, revision);
    final total = historyTransportInt(page.total);
    if (historyTransportInt(page.offset) != offset ||
        page.history.length > limit ||
        offset > total ||
        page.history.length != (total - offset).clamp(0, limit) ||
        offset + page.history.length > total ||
        page.history.map((x) => x.index).toSet().length != page.history.length)
      throw StateError('Invalid bounded history page');
    for (final item in page.history) {
      if (historyTransportInt(item.index) >= total ||
          historyTransportInt(item.fields) > 256 ||
          (item.modified != null && utf8.encode(item.modified!).length > 4096))
        throw StateError('Invalid history summary');
      historyTransportInt(item.attachments);
    }
    return page;
  });
}

Future<frb.BridgeHistoryDetail> readHistoryDetail(
  BridgeUnlockState session,
  String id,
  int revision,
  int index, {
  required bool Function() isCurrent,
}) async {
  _current(isCurrent);
  _input(id, revision);
  if (index < 0) throw historyReadError(frb.BridgeReadError.invalidArgument);
  return _read(() async {
    final detail = await frb.queryHistoryDetail(
      hostHandle: BigInt.from(session.host),
      sessionHandle: BigInt.from(session.handle),
      epoch: BigInt.from(session.epoch),
      entryId: id,
      expectedRevision: BigInt.from(revision),
      index: BigInt.from(index),
    );
    _current(isCurrent);
    _identity(detail.epoch, detail.revision, session, revision);
    if (detail.index != BigInt.from(index) ||
        detail.fields.length > 256 ||
        detail.fields.map((x) => x.name).toSet().length !=
            detail.fields.length ||
        detail.fields.any((x) => utf8.encode(x.name).length > 4096))
      throw StateError('Invalid bounded history detail');
    return detail;
  });
}

Future<String> readHistoryField(
  BridgeUnlockState session,
  String id,
  int revision,
  int index,
  String name, {
  required bool Function() isCurrent,
}) async {
  _current(isCurrent);
  _input(id, revision);
  if (index < 0 || name.contains('\u0000') || utf8.encode(name).length > 4096)
    throw historyReadError(frb.BridgeReadError.invalidArgument);
  return _read(() async {
    final field = await frb.queryHistoryField(
      hostHandle: BigInt.from(session.host),
      sessionHandle: BigInt.from(session.handle),
      epoch: BigInt.from(session.epoch),
      entryId: id,
      expectedRevision: BigInt.from(revision),
      index: BigInt.from(index),
      fieldName: name,
    );
    _current(isCurrent);
    _identity(field.epoch, field.revision, session, revision);
    if (utf8.encode(field.value).length > 8192)
      throw historyReadError(frb.BridgeReadError.resourceLimit, field: true);
    return field.value;
  }, field: true);
}

Future<int> mutateHistoryVersion(
  BridgeUnlockState session,
  String id,
  int revision,
  int index, {
  required bool deleting,
  required SafeWriteAccess access,
  required bool Function() isCurrent,
}) async {
  _current(isCurrent);
  _input(id, revision);
  if (index < 0) throw historyReadError(frb.BridgeReadError.invalidArgument);
  final scope = await prepareSafeWriteScope(
    session,
    isCurrent: isCurrent,
    access: access,
  );
  final policy = await readSafeWritePolicy(access, isCurrent);
  _current(isCurrent);
  try {
    final state = await frb.mutateEntryContent(
      request: scope.request,
      expectedRevision: BigInt.from(revision),
      mutation: frb.BridgeEntryContentMutation(
        kind: deleting
            ? frb.BridgeEntryContentMutationKind.deleteHistory
            : frb.BridgeEntryContentMutationKind.restoreHistory,
        id: id,
        index: BigInt.from(index),
        name: null,
      ),
      policy: policy,
    );
    _current(isCurrent);
    if (state.epoch != BigInt.from(session.epoch) ||
        state.phase != frb.BridgeSavePhase.dirty ||
        state.revision != BigInt.from(revision) + BigInt.one ||
        state.revision > BigInt.from(_maximum) ||
        state.savedRevision < BigInt.zero ||
        state.savedRevision >= state.revision)
      throw PlatformException(
        code: 'mutation_unconfirmed',
        message: '无法确认历史修改结果，请重新打开密码库核对',
      );
    return state.revision.toInt();
  } on frb.BridgeSaveError catch (e) {
    throw saveError(e);
  } on UnimplementedError {
    rethrow;
  } on PlatformException {
    rethrow;
  } catch (_) {
    throw PlatformException(
      code: 'mutation_unconfirmed',
      message: '无法确认历史修改结果，请重新打开密码库核对',
    );
  }
}
