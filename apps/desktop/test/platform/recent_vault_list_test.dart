import 'dart:async';

import 'package:flutter/material.dart';
import 'package:keeplune/application/vault_open_flow.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/action_registry.dart';
import 'package:keeplune/application/vault_access_page.dart';
import 'package:keeplune/platform/contracts.dart';

void main() {
  test('a late open releases the selected file without adopting it', () async {
    final selection = Completer<String?>();
    final released = <String>[];
    var current = true;
    final flow = VaultOpenFlow<String>(
      choose: () => selection.future,
      reopen: (id) async => id,
      reload: (id) async => id,
      readRecent: () async => [],
    );
    final opening = flow.open(
      recentId: null,
      isCurrent: () => current,
      adopt: (_) => fail('the old selection must never be adopted'),
      release: (value) async { released.add(value); },
    );
    current = false;
    selection.complete('old-selection');
    await opening;
    expect(released, ['old-selection']);
  });

  test('a newer recent refresh supersedes pending startup restoration', () async {
    const latest = RecentLocation(id: 'latest', name: 'Latest.kdbx');
    final preference = Completer<bool>();
    var reads = 0;
    final flow = VaultOpenFlow<String>(
      choose: () async => null,
      reopen: (id) async => id,
      reload: (id) async => id,
      readRecent: () async {
        reads++;
        return [latest];
      },
    );
    final restoration = flow.restore(
      readPreference: () => preference.future,
      active: () => true,
      isCurrent: () => true,
      changed: () {},
      canReopen: () => true,
      open: (_) async => fail('a superseded restore cannot reopen a vault'),
    );
    await flow.refresh(active: () => true, changed: () {});
    expect(flow.restoring, isTrue);
    preference.complete(true);
    await restoration;

    expect(flow.restoring, isFalse);
    expect(reads, 1);
    expect(flow.records, [latest]);
  });

  test('forget closes the selected vault without reopening stale records', () async {
    const forgotten = RecentLocation(id: 'old', name: 'Old.kdbx');
    const next = RecentLocation(id: 'next', name: 'Next.kdbx');
    final removalRead = Completer<List<RecentLocation>>();
    final newerRead = Completer<List<RecentLocation>>();
    var reads = 0;
    final flow = VaultOpenFlow<String>(
      choose: () async => null,
      reopen: (id) async => id,
      reload: (id) async => id,
      readRecent: () => switch (++reads) {
        1 => Future.value([forgotten]),
        2 => removalRead.future,
        _ => newerRead.future,
      },
    );
    await flow.refresh(active: () => true, changed: () {});
    var closed = false;
    final removal = flow.forget(
      remove: () async => true,
      active: () => true,
      changed: () {},
      canClose: () => true,
      close: () async => closed = true,
      open: (_) async => fail('a superseded snapshot cannot choose the next vault'),
    );
    await Future<void>.delayed(Duration.zero);
    final refresh = flow.refresh(active: () => true, changed: () {});
    removalRead.complete([next]);
    await removal;
    expect(closed, isTrue);
    expect(flow.records, [forgotten]);

    newerRead.complete([next]);
    expect(await refresh, isTrue);
    expect(flow.records, [next]);
  });

  testWidgets(
    'shared unlock page exposes independent open and forget targets on narrow screens',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      String? opened, forgotten;
      final password = TextEditingController();
      addTearDown(password.dispose);
      var closed = false;
      final commands = ActionRegistry({
        AppCommand.closeVault: CommandBinding(
          enabled: () => true,
          execute: () => closed = true,
        ),
      })
        ..registerRecentVaultCommands(
          enabled: () => true,
          select: (id) async { opened = id; },
          forget: (id) async { forgotten = id; },
        );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VaultAccessPage.forSession(
              state: const VaultAccessState(hasRecords: true, hasSelection: false),
              commands: commands,
              password: password,
              onUnlock: null,
              recent: const [
                RecentLocation(id: 'synthetic-a', name: 'Synthetic.kdbx'),
              ],
            ),
          ),
        ),
      );
      final menu = find.byTooltip('切换密码库');
      await tester.ensureVisible(menu);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Synthetic').last);
      await tester.pumpAndSettle();
      expect(opened, 'synthetic-a');
      expect(forgotten, isNull);
      opened = null;
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('移除记录'));
      await tester.pumpAndSettle();
      expect(forgotten, 'synthetic-a');
      expect(opened, isNull);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('关闭密码库'));
      await tester.pumpAndSettle();
      expect(closed, isTrue);
      expect(opened, isNull);
      expect(tester.takeException(), isNull);
    },
  );
}
