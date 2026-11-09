import 'dart:convert';

import 'package:flutter/services.dart';

import '../src/rust/api.dart' as frb;
import 'editing_state.dart';

PlatformException _error(frb.BridgeReadError error) => PlatformException(
  code: switch (error) {
    frb.BridgeReadError.invalidArgument => 'core_1',
    frb.BridgeReadError.invalidHandle => 'core_2',
    frb.BridgeReadError.locked => 'core_3',
    frb.BridgeReadError.staleEpoch => 'core_4',
    frb.BridgeReadError.conflict => 'core_10',
    frb.BridgeReadError.notFound => 'core_11',
    frb.BridgeReadError.resourceLimit => 'field_too_large',
    _ => 'core_255',
  },
  message: switch (error) {
    frb.BridgeReadError.invalidHandle ||
    frb.BridgeReadError.locked ||
    frb.BridgeReadError.staleEpoch => '密码库已锁定或切换，请重新解锁',
    frb.BridgeReadError.conflict => '条目已改变，请重新选择条目后重试',
    frb.BridgeReadError.notFound => '字段已不存在，请重新选择条目',
    frb.BridgeReadError.resourceLimit => '此字段超过可显示长度（8 KiB），请使用兼容的密码库应用查看或导出',
    _ => '无法读取字段，请重新打开条目',
  },
);
Future<String> readEntryField(
  BridgeUnlockState session,
  String id,
  String name,
  int expectedRevision, {
  required bool Function() isCurrent,
}) async {
  void current() {
    if (!isCurrent()) throw _error(frb.BridgeReadError.staleEpoch);
  }

  current();
  if (id.isEmpty ||
      id.contains('\u0000') ||
      utf8.encode(id).length > 256 ||
      name.contains('\u0000') ||
      utf8.encode(name).length > 4096 ||
      expectedRevision < 0 ||
      expectedRevision > 0x7fffffffffffffff)
    throw _error(frb.BridgeReadError.invalidArgument);
  try {
    final value = await frb.queryEntryField(
      hostHandle: BigInt.from(session.host),
      sessionHandle: BigInt.from(session.handle),
      epoch: BigInt.from(session.epoch),
      entryId: id,
      fieldName: name,
      expectedRevision: BigInt.from(expectedRevision),
    );
    current();
    if (value.epoch != BigInt.from(session.epoch))
      throw frb.BridgeReadError.staleEpoch;
    if (value.revision != BigInt.from(expectedRevision))
      throw frb.BridgeReadError.conflict;
    if (utf8.encode(value.value).length > 8192)
      throw frb.BridgeReadError.resourceLimit;
    return value.value;
  } on frb.BridgeReadError catch (e) {
    throw _error(e);
  } on PlatformException {
    rethrow;
  } on UnimplementedError {
    rethrow;
  } catch (_) {
    throw PlatformException(
      code: 'bridge_unavailable',
      message: '无法读取字段，请重新打开条目',
    );
  }
}

/// Read the exact revision at the copy gesture and hand it to the host only
/// while the requesting selection and clipboard authority are still current.
Future<bool> copyEntryField(
  BridgeUnlockState session,
  String id,
  String name,
  int revision, {
  required bool Function() isCurrent,
  required Future<bool> Function(String) copy,
}) async {
  if (!isCurrent()) return false;
  final value = await readEntryField(
    session,
    id,
    name,
    revision,
    isCurrent: isCurrent,
  );
  if (!isCurrent()) return false;
  final copied = await copy(value);
  return isCurrent() && copied;
}
