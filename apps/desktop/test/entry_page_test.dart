import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/bridge/entry_page.dart';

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
    expect(BridgeEntryPage.parse({'epoch': 1, 'total': 0, 'entries': [{}]}), isNull);
    expect(BridgeEntryPage.parse({'epoch': 1, 'entries': []}), isNull);
  });
}
