import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keeplune/platform/composition.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/main.dart';
import 'package:keeplune/entry_detail_layout.dart' show EntryDetailHeader;
import 'synthetic_macos_host.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Future<void> prepare(
    WidgetTester tester,
    Future<Object?> Function(String, Map) handler,
  ) async {
    tester.view.physicalSize = const Size(1120, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          coreChannel,
          (call) => handler(call.method, (call.arguments as Map?) ?? {}),
        );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(coreChannel, null),
    );
    await tester.pumpWidget(ProviderScope(
      overrides: [
        platformServicesProvider.overrideWithValue(
          syntheticMacosHost(),
        ),
      ],
      child: KeepluneApp(home: buildVaultWindow()),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('password')), 'synthetic-only');
    await tester.tap(find.byKey(const Key('unlock')));
    await tester.pumpAndSettle();
  }

  Object? base(String method, Map args) => switch (method) {
    'syntheticLastOpened' => null,
    'preferences' => {'restoreRecentVault': false},
    'clipboardContext' => 'synthetic-context',
    'adoptSelection' || 'syntheticRemember' || 'interfaceState' => true,
    'open' => {'name': 'synthetic', 'selection': 'synthetic', 'recovery': 0},
    'refreshRecoverySource' => true,
    'prepareRecoveryReadScope' => {
      'host': 2,
      'source': 1,
      'registration': 67,
      'selection': 'synthetic',
    },
    'closeRecoveryReadScope' || 'endUnlockEditingScope' || 'lock' => true,
    'syntheticRecoveryState' => 0,
    'prepareUnlock' => {
      'host': 2,
      'source': 1,
      'selection': 'synthetic',
      'requestEditable': true,
      'ticket': args['attempt'],
      'unlockAttempt': 73,
    },
    'activateUnlocked' => true,
    'unlock' => {
      'host': 2,
      'handle': 1,
      'epoch': 1,
      'editable': true,
      'selection': 'synthetic',
    },
    'writeStatus' => jsonEncode({'epoch': 1}),
    'page' => jsonEncode({
      'epoch': 1,
      'total': 1,
      'entries': [
        {
          'id': 'synthetic-id',
          'title': 'Synthetic title',
          'username': 'Synthetic user',
        },
      ],
    }),
    'detail' => jsonEncode({
      'epoch': 1,
      'fields': [
        {'name': 'Password', 'protected': true},
      ],
    }),
    'snapshot' => jsonEncode({
      'sessions': [
        {'handle': 1, 'epoch': 1, 'unlocked': true},
      ],
    }),
    _ => null,
  };
  testWidgets(
    'vault panes adapt without overflow at wide, medium and narrow widths',
    (tester) async {
      await prepare(tester, (method, args) async => base(method, args));
      expect(find.byKey(const Key('filter')), findsOneWidget);
      expect(find.byKey(const Key('workspace-vault-actions')), findsOneWidget);
      final sidebar = find.byKey(const Key('sidebar-pane'));
      final originalWidth = tester.getSize(sidebar).width;
      await tester.drag(
        find.byKey(const Key('sidebar-divider')),
        const Offset(64, 0),
      );
      await tester.pumpAndSettle();
      expect(tester.getSize(sidebar).width, greaterThan(originalWidth));
      for (final width in [900.0, 700.0]) {
        tester.view.physicalSize = Size(width, 760);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('filter')), findsOneWidget);
      }
      await tester.tap(find.byKey(const Key('workspace-vault-actions')));
      await tester.pumpAndSettle();
      expect(find.text('打开密码库…'), findsOneWidget);
      await tester.tapAt(const Offset(200, 400));
      await tester.pumpAndSettle();
      await tester.tap(find.text('分组'));
      await tester.pumpAndSettle();
      await tester.pumpAndSettle();
      expect(find.text('全部'), findsOneWidget);
      expect(find.byKey(const Key('filter')), findsNothing);
      await tester.tap(find.text('密码库').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('entry-0')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('workspace-sidebar')), findsOneWidget);
      expect(find.byKey(const Key('filter')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('medium window keeps a selected entry visible', (tester) async {
    await prepare(tester, (method, args) async => base(method, args));
    await tester.tap(find.byKey(const Key('entry-0')));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(900, 760);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(EntryDetailHeader, 'Synthetic title'), findsOneWidget);
    expect(find.byKey(const Key('filter')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'selected field is explicit and late secret is discarded after lock',
    (tester) async {
      final pending = Completer<String>();
      var reads = 0;
      await prepare(tester, (method, args) async {
        if (method == 'syntheticEntryField') {
          reads++;
          return pending.future;
        }
        return base(method, args);
      });
      await tester.tap(find.byKey(const Key('entry-0')));
      await tester.pumpAndSettle();
      expect(reads, 0);
      await tester.tap(find.byTooltip('查看'));
      await tester.pump();
      expect(reads, 1);
      await tester.tap(find.byKey(const Key('lock')));
      await tester.pumpAndSettle();
      pending.complete(
        jsonEncode({'epoch': 1, 'value': 'synthetic-private-field'}),
      );
      await tester.pumpAndSettle();
      expect(find.text('synthetic-private-field'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'search uses Core across pages and discards older search responses',
    (tester) async {
      final first = Completer<String>(), second = Completer<String>();
      final queries = <String>[];
      await prepare(tester, (method, args) async {
        if (method == 'search') {
          queries.add(args['query'] as String);
          return queries.length == 1 ? first.future : second.future;
        }
        return base(method, args);
      });
      await tester.enterText(find.byKey(const Key('filter')), 'first');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.enterText(find.byKey(const Key('filter')), 'second');
      await tester.pump(const Duration(milliseconds: 300));
      second.complete(
        jsonEncode({
          'epoch': 1,
          'total': 1,
          'entries': [
            {'id': 'second', 'title': 'Second match'},
          ],
        }),
      );
      await tester.pumpAndSettle();
      first.complete(
        jsonEncode({
          'epoch': 1,
          'total': 1,
          'entries': [
            {'id': 'first', 'title': 'Old match'},
          ],
        }),
      );
      await tester.pumpAndSettle();
      expect(queries, ['first', 'second']);
      expect(find.text('Second match'), findsOneWidget);
      expect(find.text('Old match'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'copy reads the selected typed field and uses the sole native clipboard relay',
    (tester) async {
      Map? copy;
      await prepare(tester, (method, args) async {
        if (method == 'syntheticEntryField') {
          expectSync(args['id'], 'synthetic-id');
          expectSync(args['field'], 'Password');
          return jsonEncode({
            'epoch': 1,
            'revision': 0,
            'value': 'synthetic copied field',
          });
        }
        if (method == 'copyText') {
          copy = args;
          return true;
        }
        return base(method, args);
      });
      await tester.tap(find.byKey(const Key('entry-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('复制'));
      await tester.pumpAndSettle();
      expect(copy, containsPair('context', 'synthetic-context'));
      expect(copy, containsPair('text', 'synthetic copied field'));
      expect(
        (copy!['notAfterUnixSeconds'] as int) -
            (copy!['notBeforeUnixSeconds'] as int),
        30,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'each revealed field expires independently after thirty seconds',
    (tester) async {
      await prepare(tester, (method, args) async {
        if (method == 'detail')
          return jsonEncode({
            'epoch': 1,
            'fields': [
              {'name': 'Password', 'protected': true},
              {'name': 'Notes', 'protected': false},
            ],
          });
        if (method == 'syntheticEntryField')
          return jsonEncode({
            'epoch': 1,
            'value': args['field'] == 'Password'
                ? 'synthetic-secret-one'
                : 'synthetic-secret-two',
          });
        return base(method, args);
      });
      await tester.tap(find.byKey(const Key('entry-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('查看').first);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 20));
      await tester.tap(find.byTooltip('查看').first);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 11));
      expect(find.text('synthetic-secret-one'), findsNothing);
      expect(find.text('synthetic-secret-two'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets('V1 unlock always sends a password and offers no keyfile mode', (
    tester,
  ) async {
    Map? credentials;
    final calls = <String>[];
    await prepare(tester, (method, args) async {
      calls.add(method);
      if (method == 'unlock') credentials = args;
      return base(method, args);
    });
    await tester.tap(find.byKey(const Key('lock')));
    await tester.pumpAndSettle();
    expect(find.text('选择密钥文件'), findsNothing);
    expect(find.text('同时使用主密码'), findsNothing);
    expect(find.byKey(const Key('password')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('password')), 'synthetic-only');
    await tester.tap(find.byKey(const Key('unlock')));
    await tester.pumpAndSettle();
    expect(credentials?['password'], 'synthetic-only');
    expect(credentials?.containsKey('useKeyfile'), false);
    expect(credentials?.containsKey('credentialMode'), false);
    expect(
      calls.where((method) => method.toLowerCase().contains('keyfile')),
      isEmpty,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
