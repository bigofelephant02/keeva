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
    list.publish((revision: 1, entries: [{'id': 'old'}], total: 101, offset: 100, previousOffset: 0, nextOffset: null));
    list.beginSearch(() async {});
    expect(list.request, request + 1);
    expect(list.entries, isEmpty);
    expect(list.total, 0);
    expect(list.offset, 0);
    expect(list.loading, isTrue);
    list.reset();
    expect(list.request, request + 2);
    expect(list.loading, isFalse);
  });

  test('an older query failure cannot clear a newer pending or visible page', () async {
    final list = WorkspaceEntryListState();
    final older = Completer<BridgeEntryPage>();
    final newer = Completer<BridgeEntryPage>();
    Future<void> load(Completer<BridgeEntryPage> result) => list.load(
      read: (_, {query = '', group, tag, favoritesOnly = false, order = EntryOrder.title, descending = false}) => result.future,
      location: const VaultNavigationLocation(VaultNavigationSection.all),
      query: '',
      order: EntryOrder.title,
      descending: false,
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
      read: (offset, {query = '', group, tag, favoritesOnly = false, order = EntryOrder.title, descending = false}) async {
        expect(query, 'match');
        expect(group, isNull);
        expect(tag, isNull);
        expect(favoritesOnly, isTrue);
        return BridgeEntryPage(
          epoch: 1,
          revision: 1,
          total: 1,
          offset: offset,
          entries: const [
            {'id': 'favorite', 'title': 'Favorite'},
          ],
        );
      },
      isCurrent: () => true,
      order: EntryOrder.title,
      descending: false,
      offset: 0,
    );
    expect(result?.entries.single['id'], 'favorite');
    expect(result?.total, 1);
  });

  test('workspace takes the single Rust page and keeps both search and group', () async {
    final offsets = <int>[];
    final result = await readWorkspaceEntryPage(
      location: const VaultNavigationLocation(VaultNavigationSection.group, group: 'group-id'),
      query: 'needle',
      read: (offset, {query = '', group, tag, favoritesOnly = false, order = EntryOrder.title, descending = false}) async {
        offsets.add(offset);
        expect(query, 'needle');
        expect(group, 'group-id');
        expect(order, EntryOrder.created);
        expect(descending, isTrue);
        return BridgeEntryPage(
          epoch: 1, revision: 2, total: 1, offset: 0,
          entries: const [{'id': 'entry', 'title': 'Needle'}],
        );
      },
      isCurrent: () => true,
      order: EntryOrder.created,
      descending: true,
      offset: 100,
    );
    expect(offsets, [100]);
    expect(result?.offset, 0);
    expect(result?.entries.single['id'], 'entry');
  });
}
