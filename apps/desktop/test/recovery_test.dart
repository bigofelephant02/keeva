import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keeplune/main.dart';
import 'package:keeplune/platform/composition.dart';
import 'package:keeplune/recovery_picker.dart';
import 'package:keeplune/bridge/recovery_catalog.dart' show RecoveryCatalogEntry;

import 'editing_test.dart' show SyntheticCore;

class RecoveryCore extends SyntheticCore {
  int selected = 0;
  final closedSelections = <Object?>[];
  Completer<Object?>? listing, selection;
  @override
  Future<Object?> handle(MethodCall call) async {
    if (call.method == 'prepareRecoveryCatalogScope') {
      final args = call.arguments as Map;
      return {
        'host': 2,
        'registration': 91,
        'offset': args['offset'],
        'selection': args['selection'],
        'ticket': args['attempt'],
      };
    }
    if (call.method == 'endRecoveryCatalogScope') return true;
    if (call.method == 'syntheticRecoveryCatalog') {
      if (listing != null) return listing!.future;
      return {
        'items': [
          {
            'id': base64Encode(List.filled(32, 7)),
            'name': 'retained.kdbx',
            'unavailable': false,
          },
        ],
      };
    }
    if (call.method == 'closeSelection') {
      closedSelections.add((call.arguments as Map)['selection']);
      return true;
    }
    if (call.method == 'selectRecoveryLocation') {
      selected++;
      expectSync((call.arguments as Map)['id'], base64Encode(List.filled(32, 7)));
      if (selection != null) return selection!.future;
      expectedSource = 'detached-source';
      return {'name': 'retained.kdbx', 'selection': expectedSource};
    }
    return super.handle(call);
  }
}

Future<void> setup(
  WidgetTester tester,
  RecoveryCore core, {
  bool waitForCatalog = true,
}) async {
  tester.view.physicalSize = const Size(900, 640);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(coreChannel, core.handle);
  addTearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(coreChannel, null),
  );
  await tester.pumpWidget(ProviderScope(
    overrides: [
      platformServicesProvider.overrideWithValue(
        createPlatformServices(TargetPlatform.macOS, nativeWindowChrome: false),
      ),
    ],
    child: const KeepluneApp(),
  ));
  await tester.pumpAndSettle();
  unawaited(
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          coreChannel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('recoveryRequested'),
          ),
          (_) {},
        ),
  );
  await tester.pump();
  if (waitForCatalog) await tester.pumpAndSettle();
}

Future<void> lock(WidgetTester tester) async {
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(
        coreChannel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('locked'),
        ),
        (_) {},
      );
  await tester.pumpAndSettle();
}

Future<void> authenticateRecovery(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('recovery-item-0')));
  await tester.pumpAndSettle();
  expect(find.text('恢复保留的修改'), findsOneWidget);
  await tester.enterText(find.byKey(const Key('password')), 'synthetic-only');
  await tester.tap(find.byKey(const Key('unlock')));
  await tester.pumpAndSettle();
  expect(find.text('放弃修改'), findsNothing);
  expect(find.text('恢复修改'), findsNothing);
  expect(find.text('发现未保存的修改'), findsNothing);
  expect(find.text('密码库文件已改变'), findsNothing);
}

void main() {
  testWidgets(
    'detached recovery authenticates and creates a locked copy without original authorization or unlock',
    (tester) async {
      final core = RecoveryCore();
      await setup(tester, core);
      await authenticateRecovery(tester);
      expect(core.selected, 1);
      expect(core.recoveryPreparations, 1);
      expect(core.recoveryCopies, 1);
      expect(core.authorizations, 0);
      expect(core.unlocks, 0);
      expect(find.text('copy.kdbx'), findsWidgets);
      expect(find.text('副本已保存，请解锁后继续使用。'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('password')))
            .controller!
            .text,
        isEmpty,
      );
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'wrong recovery credentials leave the record selected and never choose a target',
    (tester) async {
      final core = RecoveryCore()..failRecoveryAuthentication = true;
      await setup(tester, core);
      await authenticateRecovery(tester);
      expect(core.recoveryCopies, 0);
      expect(core.authorizations, 0);
      expect(core.unlocks, 0);
      expect(find.text('无法用该主密码验证保留的修改，请使用最后一次设置的主密码'), findsOneWidget);
      expect(find.text('验证并恢复'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('password')))
            .controller!
            .text,
        isEmpty,
      );
    },
  );
  testWidgets(
    'lock dismisses a loading recovery list and ignores its late reply',
    (tester) async {
      final core = RecoveryCore()..listing = Completer<Object?>();
      // Avoid waiting for an intentional loading spinner to settle.
      await setup(tester, core, waitForCatalog: false);
      await lock(tester);
      core.listing!.complete({
        'items': [
          {'id': base64Encode(List.filled(32, 7)), 'name': 'late.kdbx'},
        ],
      });
      await tester.pumpAndSettle();
      expect(find.text('late.kdbx'), findsNothing);
      expect(find.byType(RecoveryPicker), findsNothing);
      expect(core.selected, 0);
    },
  );
  testWidgets(
    'locking during recovery selection rejects the late library view',
    (tester) async {
      final core = RecoveryCore()..selection = Completer<Object?>();
      await setup(tester, core);
      await tester.tap(find.byKey(const Key('recovery-item-0')));
      await tester.pump();
      await lock(tester);
      core.selection!.complete({
        'name': 'late.kdbx',
        'selection': 'late',
        'recovery': 4,
      });
      await tester.pumpAndSettle();
      expect(find.text('late.kdbx'), findsNothing);
      expect(find.byKey(const Key('password')), findsNothing);
      expect(core.closedSelections, ['late']);
      expect(core.recoveryPreparations, 0);
    },
  );
  testWidgets(
    'unavailable catalog item still permits explicit fresh open retry',
    (tester) async {
      String? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  selected = await showDialog<String>(
                    context: context,
                    builder: (_) => RecoveryPicker(
                      load: (_) async => (
                        items: [
                          (
                            id: 'opaque-retry',
                            name: 'retained.kdbx',
                            unavailable: true,
                          ),
                        ],
                        next: null,
                      ),
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('暂时无法检查，选择后可重试'), findsOneWidget);
      await tester.tap(find.byKey(const Key('recovery-item-0')));
      await tester.pumpAndSettle();
      expect(selected, 'opaque-retry');
    },
  );
  testWidgets(
    'recovery pagination retries the failed page and preserves back navigation',
    (tester) async {
      final offsets = <int>[];
      var fail = true;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showDialog<String>(
                  context: context,
                  builder: (_) => RecoveryPicker(
                    load: (offset) async {
                      offsets.add(offset);
                      if (offset == 20 && fail)
                        throw PlatformException(
                          code: 'unavailable',
                          message: '暂时无法读取',
                        );
                      return (items: const <RecoveryCatalogEntry>[], next: offset == 0 ? 20 : null);
                    },
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('继续查找'));
      await tester.pumpAndSettle();
      expect(find.text('暂时无法读取'), findsOneWidget);
      fail = false;
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(offsets, [0, 20, 20]);
      await tester.tap(find.text('上一页'));
      await tester.pumpAndSettle();
      expect(offsets, [0, 20, 20, 0]);
      expect(tester.takeException(), isNull);
    },
  );
}
