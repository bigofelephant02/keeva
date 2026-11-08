import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/entry_order.dart';
import 'package:keeplune/application/vault_navigation_location.dart';
import 'package:keeplune/application/workspace_entry_query.dart';
import 'package:keeplune/bridge/entry_page.dart';

void main() {
  testWidgets('search coalesces input and retires pending work on reset', (tester) async {
    final list = WorkspaceEntryListState();
    final searches = <String>[];
    list.beginSearch(() async { searches.add('stale'); });
    await tester.pump(const Duration(milliseconds: 100));
    list.beginSearch(() async { searches.add('latest'); });
    await tester.pump(workspaceSearchDelay);
    expect(searches, ['latest']);

    list.beginSearch(() async { searches.add('retired'); });
    list.reset();
    await tester.pump(workspaceSearchDelay);
    expect(searches, ['latest']);
  });

  test('new search clears the old page and advances the request', () {
    final list = WorkspaceEntryListState();
    final request = list.begin();
    list.publish((entries: [{'id': 'old'}], total: 101, offset: 100), ['old']);
    list.beginSearch(() async {});
    expect(list.request, request + 1);
    expect(list.entries, isEmpty);
    expect(list.total, 0);
    expect(list.offset, 0);
    expect(list.loading, isTrue);
    list.reset();
    expect(list.request, request + 2);
    expect(list.displayedRecent, isEmpty);
    expect(list.loading, isFalse);
  });

  test('an older query failure cannot clear a newer pending or visible page', () async {
    final list = WorkspaceEntryListState();
    final older = Completer<BridgeEntryPage>();
    final newer = Completer<BridgeEntryPage>();
    Future<void> load(Completer<BridgeEntryPage> result) => list.load(
      read: (_, {query = '', group, tag}) => result.future,
      location: const VaultNavigationLocation(VaultNavigationSection.all),
      query: '',
      order: EntryOrder.title,
      descending: false,
      recent: const [],
      offset: 0,
      sessionIsCurrent: () => true,
      update: (change) => change(),
      onFailure: () => fail('a superseded query reported an error'),
    );

    final first = load(older);
    final second = load(newer);
    older.completeError(StateError('superseded'));
    await first;
    expect(list.loading, isTrue);
    expect(list.error, isNull);

    newer.complete(BridgeEntryPage(
      epoch: 1,
      revision: 1,
      total: 1,
      offset: 0,
      entries: [{'id': 'new', 'title': 'New'}],
    ));
    await second;
    expect(list.entries.single['id'], 'new');
    expect(list.loading, isFalse);
  });

  test('shared sort toggles the current column and resets new columns', () {
    const initial = EntryListSort();
    final title = initial.select(EntryOrder.title);
    expect(title.descending, isTrue);
    final modified = title.select(EntryOrder.modified);
    expect(modified.descending, isTrue);
    expect(modified.select(EntryOrder.modified).descending, isFalse);
    expect(modified.select(EntryOrder.title).descending, isFalse);
  });

  test('metadata filters keep search and ignore the previous tag', () async {
    final result = await readWorkspaceEntryPage(
      location: const VaultNavigationLocation(VaultNavigationSection.favorites),
      query: 'match',
      tag: 'previous-tag',
      favorites: const ['favorite'],
      read: (offset, {query = '', group, tag}) async {
        expect(query, 'match');
        expect(group, isNull);
        expect(tag, isNull);
        return BridgeEntryPage(
          epoch: 1,
          revision: 1,
          total: 2,
          offset: offset,
          entries: const [
            {'id': 'favorite', 'title': 'Favorite'},
            {'id': 'other', 'title': 'Other'},
          ],
        );
      },
      isCurrent: () => true,
      order: EntryOrder.title,
      descending: false,
      recent: const [],
      offset: 0,
    );
    expect(result?.entries.single['id'], 'favorite');
    expect(result?.total, 1);
  });

  test('a changed Rust snapshot restarts at the first visible page', () async {
    final offsets = <int>[];
    final result = await readWorkspaceEntryPage(
      location: const VaultNavigationLocation(VaultNavigationSection.all),
      query: '',
      read: (offset, {query = '', group, tag}) async {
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
