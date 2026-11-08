import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/recent_vault_picker.dart';
import 'package:keeplune/platform/contracts.dart';
import 'package:keeplune/application/action_registry.dart';

void main() {
  testWidgets('close dispatches only the current window close command', (tester) async {
    var closed = 0;
    var opened = 0;
    final commands = ActionRegistry({
      AppCommand.closeVault: CommandBinding(enabled: () => true, execute: () { closed++; }),
      AppCommand.open: CommandBinding(enabled: () => true, execute: () { opened++; }),
    });
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () async {
            final choice = await showRecentVaultPicker(
              context: context,
              records: () => const [],
              unavailable: () => false,
              refresh: () async {},
              isCurrent: () => context.mounted,
              allowClose: true,
            );
            if (choice != null) await dispatchRecentVaultChoice(choice, commands);
          },
          child: const Text('Recent'),
        ),
      )),
    ));
    await tester.tap(find.text('Recent'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('关闭密码库'));
    await tester.pumpAndSettle();
    expect(closed, 1);
    expect(opened, 0);
  });

  testWidgets('retry refreshes the same recent picker without dispatching a choice', (tester) async {
    final pending = Completer<void>();
    var failed = true;
    var refreshes = 0;
    RecentVaultChoice? choice;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              choice = await showRecentVaultPicker(
                context: context,
                records: () => failed ? const [] : const [
                  RecentLocation(id: 'synthetic', name: 'Synthetic vault'),
                ],
                unavailable: () => failed,
                refresh: () async {
                  refreshes++;
                  await pending.future;
                  failed = false;
                },
                isCurrent: () => context.mounted,
              );
            },
            child: const Text('Recent'),
          ),
        )),
      ),
    );

    await tester.tap(find.text('Recent'));
    await tester.pumpAndSettle();
    final picker = tester.element(find.byType(RecentVaultPicker));
    await tester.tap(find.text('重试'));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(refreshes, 1);
    expect(choice, isNull);

    pending.complete();
    await tester.pumpAndSettle();
    expect(tester.element(find.byType(RecentVaultPicker)), same(picker));
    await tester.tap(find.text('Synthetic vault'));
    await tester.pumpAndSettle();
    expect(choice?.id, 'synthetic');
  });

  testWidgets(
    'recent chooser scrolls long names at doubled text in compact window',
    (tester) async {
      tester.view.physicalSize = const Size(520, 652);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(520, 652),
              textScaler: TextScaler.linear(2),
            ),
            child: Scaffold(
              body: RecentVaultPicker(
                vaults: [
                  for (var i = 0; i < 12; i++)
                    (id: '$i', name: '很长的个人密码库名称与工作项目 $i.kdbx'),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('取消'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.drag(
        find.byType(SingleChildScrollView),
        const Offset(0, -1800),
      );
      await tester.pumpAndSettle();
      expect(find.text('很长的个人密码库名称与工作项目 11.kdbx'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
