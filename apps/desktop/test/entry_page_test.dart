import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/bridge/entry_page.dart';
import 'package:keeplune/src/rust/api.dart' as frb;

void main() {
  test('FRB page projects bounded metadata without field values', () {
    final page = BridgeEntryPage.fromFrb(
      frb.BridgeEntryPage(
        epoch: BigInt.one,
        revision: BigInt.zero,
        offset: BigInt.zero,
        total: BigInt.one,
        entries: const [
          frb.BridgeEntrySummary(
            id: 'synthetic-id',
            title: 'Synthetic title',
            username: 'synthetic-user',
            iconIndex: 1,
            entryType: 'login',
            createdAt: null,
            modifiedAt: null,
          ),
        ],
      ),
    );
    expect(page!.entries.single, {
      'id': 'synthetic-id',
      'title': 'Synthetic title',
      'titleGroup': null,
      'username': 'synthetic-user',
      'iconIndex': 1,
      'entryType': 'login',
      'createdAt': null,
      'modifiedAt': null,
    });
    expect(page.epoch, 1);
    expect(page.total, 1);
  });

  test('typed list errors use stable user-facing explanations', () {
    expect(
      entryPageErrorMessage(frb.BridgeReadError.staleEpoch),
      '密码库已锁定，请重新打开',
    );
    expect(
      entryPageErrorMessage(frb.BridgeReadError.resourceLimit),
      '密码库内容超出可处理范围',
    );
    expect(
      entryPageErrorMessage(frb.BridgeReadError.conflict),
      '密码库状态已改变，请重新载入',
    );
  });
}
