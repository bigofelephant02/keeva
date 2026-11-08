import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/entry_order.dart';
import 'package:keeplune/application/workspace_entry_query.dart';
import 'package:keeplune/bridge/entry_page.dart';

void main() {
  test('a changed Rust snapshot restarts at the first visible page', () async {
    final offsets = <int>[];
    final result = await readWorkspaceEntryPage(
      read: (offset) async {
        offsets.add(offset);
        final revision = offsets.length == 1 ? 1 : 2;
        return BridgeEntryPage(
          epoch: 1,
          revision: revision,
          total: 101,
          offset: offset,
          entries: [
            for (var index = offset; index < (offset == 0 ? 100 : 101); index++)
              {
                'id': 'entry-$index',
                'title': 'Revision $revision entry $index',
              },
          ],
        );
      },
      isCurrent: () => true,
      expectedEpoch: 1,
      order: EntryOrder.title,
      descending: false,
      recent: const [],
      offset: 100,
    );

    expect(offsets, [0, 100, 0, 100]);
    expect(result?.offset, 0);
    expect(result?.total, 101);
    expect(result?.entries, hasLength(100));
    expect(
      result?.entries.every(
        (entry) => (entry['title'] as String).startsWith('Revision 2 '),
      ),
      isTrue,
    );
  });
}
