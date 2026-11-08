import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/bridge/editing_state.dart';
import 'package:keeplune/bridge/backup_browser.dart';
import 'package:keeplune/backup_browser_dialog.dart';
import 'package:keeplune/platform/linux_documents.dart';
import 'package:keeplune/src/rust/api.dart' as frb;
import 'package:keeplune/src/rust/frb_generated.dart';

import 'flutter_test_config.dart';

frb.BridgeBackupItem item(int number) => frb.BridgeBackupItem(
  name: 'synthetic-$number.kdbx',
  bytes: BigInt.from(2048),
  unixSeconds: BigInt.from(1700000000 + number),
  kind: frb.BridgeBackupKind.automatic,
  entryToken: BigInt.from(number + 1),
);
frb.BridgeBackupList page(
  int offset,
  int count,
  int total, {
  int registration = 9,
}) => frb.BridgeBackupList(
  registration: BigInt.from(registration),
  sourceEpoch: BigInt.one,
  total: BigInt.from(total),
  offset: BigInt.from(offset),
  items: List.generate(count, (i) => item(offset + i)),
);

class BackupApi extends SyntheticRustApi {
  frb.BridgeBackupList response = page(0, 1, 1);
  Object? failure;
  int calls = 0;
  @override
  Future<frb.BridgeBackupList> crateApiQueryBackupList({
    required frb.BridgeBackupReadRequest request,
    required BigInt offset,
    required int limit,
  }) async {
    calls++;
    expectSync(request.hostHandle, BigInt.one);
    expectSync(request.sourceHandle, BigInt.two);
    expectSync(request.sessionHandle, null);
    expectSync(request.epoch, null);
    expectSync(request.registration, BigInt.from(9));
    expectSync(limit, 10);
    if (failure != null) throw failure!;
    return response;
  }

  @override
  Future<frb.BridgeBackupVerification> crateApiVerifyBackup({
    required frb.BridgeBackupReadRequest request,
    required BigInt entryToken,
    required String password,
  }) async {
    expectSync(entryToken, BigInt.one);
    expectSync(password, 'synthetic-only');
    if (failure != null) throw failure!;
    return frb.BridgeBackupVerification(
      registration: request.registration,
      sourceEpoch: request.sourceEpoch,
      name: 'Synthetic',
      total: BigInt.two,
      verifiedToken: BigInt.from(11),
    );
  }
}

void main() {
  test('Linux backup read binds the exact file source and closes its grant', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('test/linux-backup-read');
    const session = BridgeUnlockState(
      host: 2, handle: 3, epoch: 4, editable: false, selection: '/synthetic/vault.kdbx',
    );
    final calls = <MethodCall>[];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'prepareDocumentBackupReadScope'
          ? {'host': 2, 'source': 5, 'sourceEpoch': 6, 'registration': 7}
          : true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    const access = LinuxDocumentBackupReadAccess(5, channel: channel);
    expect(await access.open(selection: '/other.kdbx', session: session), isNull);
    final scope = await access.open(selection: session.selection, session: session);
    expect(scope?.request.sourceHandle, BigInt.from(5));
    expect(scope?.request.sessionHandle, BigInt.from(3));
    await access.close(scope!);
    expect(calls.map((call) => call.method), [
      'prepareDocumentBackupReadScope',
      'closeDocumentBackupReadScope',
    ]);
    expect(calls.first.arguments, {
      'selection': session.selection, 'host': 2, 'source': 5, 'handle': 3, 'epoch': 4,
    });
    expect(calls.last.arguments, {'host': 2, 'registration': 7});
  });

  TestWidgetsFlutterBinding.ensureInitialized();
  late BackupApi api;
  late BackupReadScope scope;
  setUp(() {
    RustLib.dispose();
    api = BackupApi();
    RustLib.initMock(api: api);
    scope = BackupReadScope.parse({
      'host': 1,
      'source': 2,
      'sourceEpoch': 1,
      'registration': 9,
    }, null)!;
  });
  test('locked selected source uses explicit read capability without writer or session', () async {
    expect((await scope.page(0)).items.single.name, 'synthetic-0.kdbx');
    expect((await scope.verify(item(0), 'synthetic-only')).total, BigInt.two);
    expect(api.calls, 1);
  });
  test(
    'no selected source is empty; malformed or cross-host identity refuses',
    () {
      expect(BackupReadScope.parse(null, null), null);
      expect(
        () => BackupReadScope.parse({
          'host': 1,
          'source': 2,
          'sourceEpoch': 1,
          'registration': true,
        }, null),
        throwsA(isA<PlatformException>()),
      );
      expect(
        () => BackupReadScope.parse(
          {'host': 1, 'source': 2, 'sourceEpoch': 1, 'registration': 9},
          const BridgeUnlockState(
            host: 2,
            handle: 3,
            epoch: 1,
            editable: false,
            selection: 'synthetic-selection',
          ),
        ),
        throwsA(isA<PlatformException>()),
      );
    },
  );
  test(
    'different registration and impossible empty page never publish',
    () async {
      api.response = page(0, 1, 1, registration: 10);
      await expectLater(scope.page(0), throwsA(isA<PlatformException>()));
      api.response = page(0, 0, 1);
      await expectLater(scope.page(0), throwsA(isA<PlatformException>()));
    },
  );
  test(
    'old backup password errors are actionable and never fall back',
    () async {
      api.failure = frb.BridgeBackupReadError.authenticationFailed;
      await expectLater(
        scope.verify(item(0), 'synthetic-only'),
        throwsA(
          isA<PlatformException>().having(
            (e) => e.message,
            'message',
            contains('该备份保存时'),
          ),
        ),
      );
      expect(api.calls, 0);
    },
  );
  testWidgets(
    'small pages retain prior rows, block duplicate loads and retry failures',
    (tester) async {
      var calls = 0;
      final pending = Completer<frb.BridgeBackupList>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BackupBrowserDialog(
              initial: page(0, 10, 11),
              onOpen: (_) {},
              loadPage: (offset) async {
                expect(offset, 10);
                calls++;
                if (calls == 1) return pending.future;
                return page(10, 1, 11);
              },
            ),
          ),
        ),
      );
      final more = find.byKey(const Key('backup-load-more'));
      await tester.scrollUntilVisible(more, 250);
      await tester.tap(more);
      await tester.pump();
      expect(calls, 1);
      expect(tester.widget<TextButton>(more).onPressed, null);
      pending.completeError(
        PlatformException(code: 'storage', message: '磁盘暂时不可用'),
      );
      await tester.pumpAndSettle();
      expect(find.text('暂时无法加载备份，请重试。'), findsOneWidget);
      expect(find.text('磁盘暂时不可用'), findsNothing);
      await tester.ensureVisible(more);
      await tester.pumpAndSettle();
      await tester.tap(more);
      await tester.pumpAndSettle();
      expect(calls, 2);
      expect(more, findsNothing);
      expect(
        find.byKey(const ValueKey('backup-synthetic-10.kdbx')),
        findsOneWidget,
      );
    },
  );
}
