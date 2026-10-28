import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/bridge/entry_page.dart';
import 'package:keeplune/src/rust/api.dart' as frb;

void main() {
  test('typed entry page keeps the visible page boundary', () {
    final page = BridgeEntryPage.parse({
      'epoch': 1,
      'total': 2,
      'entries': [
        {'id': 'a', 'title': 'A'},
      ],
    });
    expect(page, isNotNull);
    expect(page!.entries.single['title'], 'A');
    expect(
      BridgeEntryPage.parse({
        'epoch': 1,
        'total': 0,
        'entries': [{}],
      }),
      isNull,
    );
    expect(BridgeEntryPage.parse({'epoch': 1, 'entries': []}), isNull);
  });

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
          ),
        ],
      ),
    );
    expect(page!.entries.single.keys, containsAll(['id', 'title', 'username']));
    expect(page.entries.single.keys, hasLength(3));
    expect(page.epoch, 1);
    expect(page.total, 1);
  });
}
