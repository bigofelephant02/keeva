import 'package:flutter/services.dart';

import '../src/rust/api.dart' as frb;
import '../application/entry_order.dart';
import 'editing_state.dart';
import 'entry_page.dart';

/// All list reads share the same typed Rust session and bounded page contract.
Future<BridgeEntryPage> readEntryPage(
  BridgeUnlockState session,
  int offset, {
  String query = '',
  String? group,
  String? tag,
  EntryOrder order = EntryOrder.title,
  bool descending = false,
}) async {
  final (kind, value) = query.isNotEmpty
      ? (frb.BridgeEntryQueryKind.search, query)
      : tag != null
          ? (frb.BridgeEntryQueryKind.tag, tag)
          : group != null
              ? (frb.BridgeEntryQueryKind.group, group)
              : (frb.BridgeEntryQueryKind.all, '');
  final request = frb.BridgeEntryQuery(
    kind: kind,
    value: value,
    workspace: frb.BridgeWorkspaceEntryOptions(
      search: query, group: group, tag: tag,
      order: entryOrderToCore(order),
      descending: descending,
    ),
  );
  return readEntryProjection(session, offset, () => frb.queryEntryPage(
      hostHandle: BigInt.from(session.host),
      sessionHandle: BigInt.from(session.handle),
      epoch: BigInt.from(session.epoch),
      offset: BigInt.from(offset),
      query: request,
  ));
}

frb.BridgeEntryOrder entryOrderToCore(EntryOrder order) => switch (order) {
  EntryOrder.title => frb.BridgeEntryOrder.title,
  EntryOrder.created => frb.BridgeEntryOrder.created,
  EntryOrder.modified => frb.BridgeEntryOrder.modified,
};

Future<BridgeEntryPage> readEntryProjection(
  BridgeUnlockState session,
  int offset,
  Future<frb.BridgeEntryPage> Function() read,
) async {
  try {
    final typed = await read();
    if (typed.epoch != BigInt.from(session.epoch)) {
      throw PlatformException(
        code: 'staleEpoch',
        message: entryPageErrorMessage(frb.BridgeReadError.staleEpoch),
      );
    }
    final page = BridgeEntryPage.fromFrb(typed);
    if (page == null || page.offset > offset) throw StateError('Invalid typed entry projection');
    return page;
  } on frb.BridgeReadError catch (error) {
    throw PlatformException(
      code: error.name,
      message: entryPageErrorMessage(error),
    );
  } on PlatformException {
    rethrow;
  } on UnimplementedError {
    rethrow;
  } catch (_) {
    throw PlatformException(
      code: 'bridge_unavailable',
      message: '无法读取条目列表，请重新打开密码库',
    );
  }
}
