import 'dart:convert';

import 'package:flutter/services.dart';

import '../src/rust/api.dart' as frb;
import 'editing_state.dart';

/// Decode only the bounded custom image returned by the detail projection.
Uint8List? decodeEntryIcon(frb.BridgeEntryIcon? icon) {
  final encoded = icon?.base64;
  if (icon?.kind != frb.BridgeEntryIconKind.customPng ||
      encoded == null || encoded.isEmpty || encoded.length > 176 * 1024) {
    return null;
  }
  try {
    return base64Decode(encoded);
  } on FormatException {
    return null;
  }
}

/// Selected metadata from the requesting Rust session, never field values.
/// The caller must also check its window operation/selection request before use.
Future<frb.BridgeEntryDetail> readEntryDetail(
  BridgeUnlockState session,
  String entryID,
) async {
  if (entryID.isEmpty || utf8.encode(entryID).length > 256) {
    throw PlatformException(code: 'invalidArgument', message: '请选择有效的条目');
  }
  try {
    final detail = await frb.queryEntryDetail(
      hostHandle: BigInt.from(session.host),
      sessionHandle: BigInt.from(session.handle),
      epoch: BigInt.from(session.epoch),
      entryId: entryID,
    );
    if (detail.epoch != BigInt.from(session.epoch)) {
      throw frb.BridgeReadError.staleEpoch;
    }
    final icon = detail.icon;
    if (detail.id != entryID ||
        detail.revision < BigInt.zero ||
        detail.revision > BigInt.from(0x7fffffffffffffff) ||
        detail.fields.length > 256 ||
        detail.fields.any((field) => utf8.encode(field.name).length > 4096) ||
        detail.fields.map((field) => field.name).toSet().length !=
            detail.fields.length ||
        (detail.location != null && detail.location!.group.isEmpty) ||
        (icon != null &&
            switch (icon.kind) {
              frb.BridgeEntryIconKind.builtIn =>
                icon.index == null || icon.base64 != null,
              frb.BridgeEntryIconKind.customPng =>
                icon.index != null ||
                    icon.base64 == null ||
                    icon.base64!.length > 176 * 1024,
            })) {
      throw StateError('Invalid selected metadata projection');
    }
    return detail;
  } on frb.BridgeReadError catch (error) {
    throw PlatformException(
      code: error.name,
      message: switch (error) {
        frb.BridgeReadError.invalidHandle ||
        frb.BridgeReadError.locked ||
        frb.BridgeReadError.staleEpoch => '密码库已锁定，请重新解锁',
        frb.BridgeReadError.conflict => '条目已改变，请重新选择',
        frb.BridgeReadError.notFound => '条目已不存在，请重新选择',
        frb.BridgeReadError.resourceLimit => '条目内容超出可处理范围',
        _ => '无法读取条目，请重新打开密码库',
      },
    );
  } on UnimplementedError {
    rethrow;
  } catch (_) {
    throw PlatformException(
      code: 'bridge_unavailable',
      message: '无法读取条目，请重新打开密码库',
    );
  }
}
