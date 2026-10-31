import 'dart:convert';

import 'package:flutter/services.dart';

import '../src/rust/api.dart' as frb;
import 'editing_state.dart';
import 'history.dart' show historyTransportInt;

const attachmentPageLimit = 100;
Future<frb.BridgeAttachmentPage> readEntryAttachments(
  BridgeUnlockState session,
  String id,
  int revision,
  int offset, {
  required bool Function() isCurrent,
}) async {
  PlatformException revoked() =>
      PlatformException(code: 'core_4', message: '密码库已锁定或切换，请重新解锁');
  if (!isCurrent()) throw revoked();
  if (id.isEmpty || utf8.encode(id).length > 256 || revision < 0 || offset < 0)
    throw PlatformException(code: 'core_1', message: '附件参数无效，请重新打开条目');
  try {
    final page = await frb.queryEntryAttachments(
      hostHandle: BigInt.from(session.host),
      sessionHandle: BigInt.from(session.handle),
      epoch: BigInt.from(session.epoch),
      entryId: id,
      expectedRevision: BigInt.from(revision),
      offset: BigInt.from(offset),
      limit: attachmentPageLimit,
    );
    if (!isCurrent() || page.epoch != BigInt.from(session.epoch))
      throw revoked();
    if (page.revision != BigInt.from(revision))
      throw PlatformException(code: 'core_10', message: '条目已改变，请刷新附件列表');
    final total = historyTransportInt(page.total);
    if (historyTransportInt(page.offset) != offset ||
        page.attachments.length > attachmentPageLimit ||
        offset > total ||
        page.attachments.length !=
            (total - offset).clamp(0, attachmentPageLimit) ||
        offset + page.attachments.length > total ||
        page.attachments.map((x) => x.name).toSet().length !=
            page.attachments.length ||
        page.attachments.any((x) => utf8.encode(x.name).length > 4096))
      throw StateError('Invalid bounded attachment page');
    for (final item in page.attachments) {
      historyTransportInt(item.bytes);
    }
    return page;
  } on frb.BridgeReadError catch (e) {
    throw PlatformException(
      code: switch (e) {
        frb.BridgeReadError.invalidHandle => 'core_2',
        frb.BridgeReadError.locked => 'core_3',
        frb.BridgeReadError.staleEpoch => 'core_4',
        frb.BridgeReadError.conflict => 'core_10',
        frb.BridgeReadError.notFound => 'core_11',
        frb.BridgeReadError.resourceLimit => 'core_9',
        _ => 'core_255',
      },
      message: '无法读取附件列表，请刷新或重新打开条目',
    );
  } on PlatformException {
    rethrow;
  } catch (_) {
    throw PlatformException(
      code: 'bridge_unavailable',
      message: '无法读取附件列表，请刷新或重新打开条目',
    );
  }
}
