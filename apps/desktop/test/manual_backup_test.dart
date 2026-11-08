import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/platform/manual_backup_access.dart';
import 'package:keeplune/bridge/editing_state.dart';
import 'package:keeplune/bridge/manual_backup.dart' as backup;
import 'package:keeplune/src/rust/api.dart' as frb;
import 'package:keeplune/src/rust/frb_generated.dart';

import 'flutter_test_config.dart';

class BackupApi extends SyntheticRustApi {
  final events = <String>[];
  Object? prepareError, confirmError, runError;
  frb.BridgeManualBackupReceipt? receipt;
  bool ready = false, badResult = false;
  Future<void> Function()? duringPrepare, duringRun;
  @override
  Future<frb.BridgeManualBackupReceipt> crateApiPrepareManualBackup({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt registration,
    required BigInt expectedRevision,
  }) async {
    events.add('prepare');
    expect([
      hostHandle,
      sessionHandle,
      epoch,
      registration,
      expectedRevision,
    ], [2, 1, 1, 4, 7].map(BigInt.from).toList());
    await duringPrepare?.call();
    if (prepareError != null) throw prepareError!;
    return receipt ??
        frb.BridgeManualBackupReceipt(
          host: hostHandle,
          sessionHandle: sessionHandle,
          epoch: epoch,
          registration: registration,
          request: BigInt.from(71),
          revision: expectedRevision,
        );
  }

  @override
  Future<void> crateApiConfirmManualBackup({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt registration,
    required BigInt request,
    required BigInt expectedRevision,
  }) async {
    events.add('confirm');
    expect([
      hostHandle,
      sessionHandle,
      epoch,
      registration,
      request,
      expectedRevision,
    ], [2, 1, 1, 4, 71, 7].map(BigInt.from).toList());
    if (confirmError != null) throw confirmError!;
  }

  @override
  Future<frb.BridgeManualBackupResult> crateApiRunManualBackup({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt request,
    required BigInt registration,
    required BigInt expectedRevision,
    required bool reconcile,
  }) async {
    events.add(reconcile ? 'check' : 'create');
    expect([
      hostHandle,
      sessionHandle,
      epoch,
      request,
      expectedRevision,
    ], [2, 1, 1, 71, 7].map(BigInt.from).toList());
    expect(registration, anyOf(BigInt.from(4), BigInt.from(5)));
    await duringRun?.call();
    if (runError != null) throw runError!;
    return frb.BridgeManualBackupResult(
      host: hostHandle,
      sessionHandle: sessionHandle,
      epoch: epoch,
      request: badResult ? BigInt.from(99) : request,
      registration: registration,
      revision: expectedRevision,
      outcome: ready && reconcile
          ? frb.BridgeManualBackupOutcome.readyToCreate
          : frb.BridgeManualBackupOutcome.created,
    );
  }

  @override
  Future<void> crateApiCancelManualBackup({
    required BigInt hostHandle,
    required BigInt request,
  }) async {
    events.add('cancel');
    expect(hostHandle, BigInt.from(2));
    expect(request, BigInt.from(71));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dev.keeplune/core');
  const session = BridgeUnlockState(
    host: 2,
    handle: 1,
    epoch: 1,
    editable: true,
    selection: 'synthetic',
  );
  late BackupApi api;
  late bool current, cancelPanel, adopt, cancelCheck;
  late List<String> native;
  Object? adoptError, checkError;
  Future<void> Function()? duringPanel;
  late Map<String, dynamic> checked;
  setUp(() {
    api = BackupApi();
    RustLib.dispose();
    RustLib.initMock(api: api);
    current = true;
    cancelPanel = false;
    adopt = true;
    cancelCheck = false;
    adoptError = null;
    checkError = null;
    duringPanel = null;
    native = [];
    checked = {
      'host': 2,
      'handle': 1,
      'epoch': 1,
      'selection': 'synthetic',
      'registration': 5,
      'ticket': 'backup-ticket',
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          native.add(call.method);
          switch (call.method) {
            case 'prepareManualBackupScope':
              expect(call.arguments, {
                'host': 2,
                'handle': 1,
                'epoch': 1,
                'selection': 'synthetic',
              });
              await duringPanel?.call();
              return cancelPanel ? null : {...checked, 'registration': 4};
            case 'adoptManualBackupRequest':
              expect(call.arguments, {
                'host': 2,
                'handle': 1,
                'epoch': 1,
                'registration': 4,
                'request': 71,
                'ticket': 'backup-ticket',
              });
              if (adoptError != null) throw adoptError!;
              return adopt;
            case 'prepareManualBackupCheckScope':
              expect(call.arguments, {
                'ticket': 'backup-ticket',
                'request': 71,
              });
              if (checkError != null) throw checkError!;
              return cancelCheck ? null : checked;
            case 'endManualBackupSelection':
              expect(call.arguments, {'ticket': 'backup-ticket'});
              return true;
            default:
              fail('Legacy platform business request: ${call.method}');
          }
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    RustLib.dispose();
    RustLib.initMock(api: SyntheticRustApi());
  });
  Future<backup.ManualBackupRequest?> prepare() => backup.prepareManualBackup(
        access: const ChannelManualBackupAccess(MethodChannel('dev.keeplune/core')),
    session: session,
    expectedRevision: BigInt.from(7),
    isCurrent: () => current,
  );
  test('prepare adopts exact receipt then confirms; success keeps owner until explicit close', () async {
    final request = (await prepare())!;
    expect(api.events, ['prepare', 'confirm']);
    expect(
      await request.run(reconcile: false),
      frb.BridgeManualBackupOutcome.created,
    );
    expect(api.events, ['prepare', 'confirm', 'create']);
    await request.close();
    await request.close();
    expect(api.events.last, 'cancel');
    expect(api.events.where((e) => e == 'cancel').length, 1);
    expect(native.last, 'endManualBackupSelection');
  });
  test('canceled destination never prepares or writes', () async {
    cancelPanel = true;
    expect(await prepare(), isNull);
    expect(api.events, isEmpty);
  });
  test('missing source selection never opens a destination panel', () async {
    await expectLater(
      backup.prepareManualBackup(
        access: const ChannelManualBackupAccess(MethodChannel('dev.keeplune/core')),
        session: const BridgeUnlockState(
          host: 2,
          handle: 1,
          epoch: 1,
          editable: true,
          selection: '',
        ),
        expectedRevision: BigInt.from(7),
        isCurrent: () => true,
      ),
      throwsA(isA<PlatformException>()),
    );
    expect(native, isEmpty);
    expect(api.events, isEmpty);
  });
  test(
    'lock during destination panel never prepares and closes known selection',
    () async {
      duringPanel = () async {
        current = false;
      };
      await expectLater(prepare(), throwsA(isA<PlatformException>()));
      expect(api.events, isEmpty);
      expect(native.last, 'endManualBackupSelection');
    },
  );
  test(
    'lost prepare DTO closes scope-owned pending plan without guessing request',
    () async {
      api.prepareError = StateError('private detail');
      await expectLater(prepare(), throwsA(isA<PlatformException>()));
      expect(api.events, ['prepare']);
      expect(native.last, 'endManualBackupSelection');
    },
  );
  test('late prepare receipt cancels only its known request', () async {
    api.duringPrepare = () async {
      current = false;
    };
    await expectLater(prepare(), throwsA(isA<PlatformException>()));
    expect(api.events, ['prepare', 'cancel']);
  });
  for (final lostAck in [false, true]) {
    test(
      'observer ${lostAck ? 'lost ACK' : 'refusal'} cancels exact plan',
      () async {
        adopt = false;
        if (lostAck) adoptError = PlatformException(code: 'transport');
        await expectLater(prepare(), throwsA(isA<PlatformException>()));
        expect(api.events, ['prepare', 'cancel']);
        expect(native.last, 'endManualBackupSelection');
      },
    );
  }
  test('lost confirm ACK cancels and never creates', () async {
    api.confirmError = StateError('private detail');
    await expectLater(prepare(), throwsA(isA<PlatformException>()));
    expect(api.events, ['prepare', 'confirm', 'cancel']);
  });
  test('wrong receipt does not cancel another request', () async {
    api.receipt = frb.BridgeManualBackupReceipt(
      host: BigInt.from(9),
      sessionHandle: BigInt.one,
      epoch: BigInt.one,
      registration: BigInt.from(4),
      request: BigInt.from(99),
      revision: BigInt.from(7),
    );
    await expectLater(prepare(), throwsA(isA<PlatformException>()));
    expect(api.events, ['prepare']);
    expect(native.last, 'endManualBackupSelection');
  });
  test('unknown create result does not auto retry; regrant checks retained same plan', () async {
    final request = (await prepare())!;
    api.runError = StateError('lost create reply');
    await expectLater(
      request.run(reconcile: false),
      throwsA(
        isA<PlatformException>().having(
          (e) => e.code,
          'code',
          'manual_backup_pending',
        ),
      ),
    );
    expect(api.events, ['prepare', 'confirm', 'create']);
    api.runError = null;
    expect(await request.selectCheckScope(), isTrue);
    expect(
      await request.run(reconcile: true),
      frb.BridgeManualBackupOutcome.created,
    );
    expect(api.events, ['prepare', 'confirm', 'create', 'check']);
    await request.close();
  });
  test('confirmed absence requires another explicit create action', () async {
    final request = (await prepare())!;
    api.ready = true;
    expect(await request.selectCheckScope(), isTrue);
    expect(
      await request.run(reconcile: true),
      frb.BridgeManualBackupOutcome.readyToCreate,
    );
    expect(api.events.where((e) => e == 'create'), isEmpty);
    expect(
      await request.run(reconcile: false),
      frb.BridgeManualBackupOutcome.created,
    );
    await request.close();
  });
  test(
    'canceling directory regrant does not execute or release plan',
    () async {
      final request = (await prepare())!;
      cancelCheck = true;
      expect(await request.selectCheckScope(), isFalse);
      expect(api.events, ['prepare', 'confirm']);
      await request.close();
    },
  );
  test(
    'lost directory regrant ACK preserves request and exact end ticket',
    () async {
      final request = (await prepare())!;
      checkError = PlatformException(code: 'lost-regrant-ack');
      await expectLater(
        request.selectCheckScope(),
        throwsA(
          isA<PlatformException>().having(
            (e) => e.code,
            'code',
            'manual_backup_pending',
          ),
        ),
      );
      expect(api.events, ['prepare', 'confirm']);
      checkError = null;
      expect(await request.selectCheckScope(), isTrue);
      expect(
        await request.run(reconcile: true),
        frb.BridgeManualBackupOutcome.created,
      );
      await request.close();
      expect(native.last, 'endManualBackupSelection');
    },
  );
  test('foreign replacement selection is rejected', () async {
    final request = (await prepare())!;
    checked['ticket'] = 'other-ticket';
    await expectLater(
      request.selectCheckScope(),
      throwsA(isA<PlatformException>()),
    );
    expect(api.events, ['prepare', 'confirm']);
    await request.close();
  });
  test('late success after lock is not accepted by presentation', () async {
    final request = (await prepare())!;
    api.duringRun = () async {
      current = false;
    };
    await expectLater(
      request.run(reconcile: false),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'core_4')),
    );
    await request.close();
  });
  test('foreign success receipt remains unconfirmed and closes actual request only', () async {
    final request = (await prepare())!;
    api.badResult = true;
    await expectLater(
      request.run(reconcile: false),
      throwsA(
        isA<PlatformException>().having(
          (e) => e.code,
          'code',
          'manual_backup_pending',
        ),
      ),
    );
    await request.close();
    expect(api.events.last, 'cancel');
  });
}
