import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/keelune_theme.dart';
import 'package:keeplune/platform/contracts.dart';
import 'package:keeplune/vault_switch_menu.dart';

import 'editing_test.dart' show SyntheticCore, prepare;

void main() {
  testWidgets(
    'twenty recent vaults scroll independently and info does not select',
    (tester) async {
      final entries = <RecentVaultLocation>[
        for (var index = 0; index < 20; index++)
          (
            id: '$index',
            filename: 'file-$index.kdbx',
            title: index < 2 ? '同名库' : 'Vault $index',
            directory: '/synthetic/location-$index',
            format: index == 1 ? '4.0' : '4.1',
            current: index == 0,
            readOnly: index == 1,
          ),
      ];
      String? selected;
      await tester.pumpWidget(
        MaterialApp(
          theme: KeepluneTheme.create(Brightness.light),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 340,
                child: VaultSwitchMenu(
                  name: '当前库',
                  filename: entries.first.filename,
                  current: entries.first,
                  recent: entries,
                  unavailable: const {},
                  onRecent: (id) => selected = id,
                  onSelected: (_) {},
                  canSwitch: true,
                  canCreate: true,
                  enabled: true,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('当前库'));
      await tester.pumpAndSettle();
      expect(find.text('20 个'), findsOneWidget);
      final open = find.text('打开其他密码库…').hitTestable();
      final openPosition = tester.getCenter(open);
      await tester.drag(find.byType(ListView), const Offset(0, -600));
      await tester.pumpAndSettle();
      final scrollable = find.descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      );
      expect(
        tester.state<ScrollableState>(scrollable).position.pixels,
        greaterThan(0),
      );
      expect(tester.getCenter(open), openPosition);
      final search = find.byKey(const Key('recent-vault-search'));
      await tester.enterText(search, 'file-1.kdbx');
      await tester.pumpAndSettle();
      expect(find.text('1 / 20'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('recent-info-1')));
      await tester.pumpAndSettle();
      expect(find.text('/synthetic/location-1'), findsOneWidget);
      expect(find.text('KDBX 4.0'), findsOneWidget);
      expect(selected, isNull);
      await tester.tapAt(const Offset(6, 6));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('select-1')));
      await tester.pumpAndSettle();
      expect(selected, '1');
    },
  );

  testWidgets('removes one recent record while keeping the current selection', (
    tester,
  ) async {
    final current = (
      id: 'current',
      filename: 'same.kdbx',
      title: '同名库',
      directory: '/synthetic/current',
      format: '4.1',
      current: true,
      readOnly: false,
    );
    final other = (
      id: 'other',
      filename: 'same.kdbx',
      title: '同名库',
      directory: '/synthetic/other',
      format: '4.1',
      current: false,
      readOnly: false,
    );
    final entries = <RecentVaultLocation>[current, other];
    String? selected;
    var failed = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: KeepluneTheme.create(Brightness.light),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Center(
              child: SizedBox(
                width: 340,
                child: VaultSwitchMenu(
                  name: '当前库',
                  filename: current.filename,
                  current: current,
                  recent: entries.toList(),
                  unavailable: const {},
                  onRecent: (id) => selected = id,
                  onRemoveRecent: (id) async {
                    if (!failed) {
                      failed = true;
                      throw const PlatformFailure(
                        'recent_history',
                        '无法移除最近记录，请重试。',
                      );
                    }
                    setState(
                      () => entries.removeWhere((entry) => entry.id == id),
                    );
                  },
                  onSelected: (_) {},
                  canSwitch: true,
                  enabled: true,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('当前库'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('recent-info-other')));
    await tester.pumpAndSettle();
    final remove = find.byKey(const Key('remove-recent-vault'));
    await tester.tap(remove);
    await tester.pumpAndSettle();
    expect(find.text('无法移除最近记录，请重试。'), findsOneWidget);
    await tester.tap(remove);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('recent-info-other')), findsNothing);
    expect(find.byKey(const ValueKey('recent-info-current')), findsOneWidget);
    expect(find.text('当前库'), findsOneWidget);
    expect(selected, isNull);
    await tester.tap(find.byKey(const ValueKey('recent-info-current')));
    await tester.pumpAndSettle();
    await tester.tap(remove);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('recent-info-current')), findsNothing);
    expect(find.text('当前库'), findsOneWidget);
    expect(selected, isNull);
  });

  testWidgets('standalone generator opens without a selected entry', (
    tester,
  ) async {
    await prepare(tester, SyntheticCore(), selectEntry: false);
    await tester.tap(find.byKey(const Key('workspace-password-generator')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('generated-preview')), findsOneWidget);
    expect(find.byKey(const Key('use-generated-password')), findsNothing);
    expect(find.text('复制密码'), findsOneWidget);
    await tester.tap(find.byKey(const Key('cancel-generated-password')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('generated-preview')), findsNothing);

    await tester.tap(find.byKey(const Key('workspace-password-generator')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('copy-generated-password')));
    await tester.pumpAndSettle();
    expect(find.text('已复制'), findsOneWidget);
    await tester.tap(find.text('易记密码短语'));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('generator-separator')), findsOneWidget);
    final preview = tester.widget<SelectableText>(
      find.byKey(const Key('generated-preview')),
    );
    expect(preview.data?.split('-').length, 6);

    await tester.tap(find.byKey(const Key('cancel-generated-password')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('lock')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('unlock')), findsOneWidget);
    expect(find.text('生成密码'), findsNothing);
    expect(find.byTooltip('生成密码'), findsNothing);
  });
}
