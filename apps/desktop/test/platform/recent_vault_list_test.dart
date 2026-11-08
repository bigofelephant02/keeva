import 'dart:async';

import 'package:flutter/material.dart';
import 'package:keeplune/application/vault_open_flow.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/welcome_page.dart';
import 'package:keeplune/platform/contracts.dart';

void main() {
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
    'welcome exposes independent open and forget targets on narrow screens',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      String? opened, forgotten;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WelcomePage(
              recent: const [
                RecentLocation(id: 'synthetic-a', name: 'Synthetic.kdbx'),
              ],
              onOpenRecent: (id) => opened = id,
              onForgetRecent: (id) => forgotten = id,
            ),
          ),
        ),
      );
      await tester.ensureVisible(find.text('Synthetic.kdbx'));
      await tester.tap(find.text('Synthetic.kdbx'));
      expect(opened, 'synthetic-a');
      expect(forgotten, isNull);
      opened = null;
      await tester.tap(find.byTooltip('移除记录'));
      expect(forgotten, 'synthetic-a');
      expect(opened, isNull);
      expect(tester.takeException(), isNull);
    },
  );
}
