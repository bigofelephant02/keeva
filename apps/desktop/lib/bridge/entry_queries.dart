import 'package:flutter/services.dart';

import '../src/rust/api.dart' as frb;
import 'editing_state.dart';
import 'entry_page.dart';

/// All list reads share the same typed Rust session and bounded page contract.
Future<BridgeEntryPage> readEntryPage(
  BridgeUnlockState session,
  int offset, {
  String query = '',
  String? group,
  String? tag,
}) async {
  final request = query.isNotEmpty
      ? frb.BridgeEntryQuery(
          kind: frb.BridgeEntryQueryKind.search,
          value: query,
        )
      : tag != null
      ? frb.BridgeEntryQuery(kind: frb.BridgeEntryQueryKind.tag, value: tag)
      : group != null
      ? frb.BridgeEntryQuery(kind: frb.BridgeEntryQueryKind.group, value: group)
      : const frb.BridgeEntryQuery(
          kind: frb.BridgeEntryQueryKind.all,
          value: '',
        );
  try {
    final typed = await frb.queryEntryPage(
      hostHandle: BigInt.from(session.host),
      sessionHandle: BigInt.from(session.handle),
      epoch: BigInt.from(session.epoch),
      offset: BigInt.from(offset),
      query: request,
    );
    if (typed.epoch != BigInt.from(session.epoch)) {
      throw PlatformException(
        code: 'staleEpoch',
        message: entryPageErrorMessage(frb.BridgeReadError.staleEpoch),
      );
    }
    final page = BridgeEntryPage.fromFrb(typed);
    if (page == null || page.offset != offset) throw StateError('Invalid typed entry projection');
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
