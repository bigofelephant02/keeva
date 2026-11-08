import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/platform/session_copy_access.dart';
import 'package:keeplune/bridge/editing_state.dart';
import 'package:keeplune/bridge/session_copy.dart' as copy;
import 'package:keeplune/src/rust/api.dart' as frb;
import 'package:keeplune/src/rust/frb_generated.dart';

import 'flutter_test_config.dart';

class CopyApi extends SyntheticRustApi {
  final events = <String>[];
  Object? prepareError, confirmError, runError, finishError;
  bool badCompletion = false;
  Future<void> Function()? duringFinish;
  frb.BridgeSessionCopyReceipt? receipt;
  bool ready = false, badResult = false;
  Future<void> Function()? duringPrepare, duringRun;
  @override
  Future<frb.BridgeSessionCopyReceipt> crateApiPrepareSessionCopy({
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
        frb.BridgeSessionCopyReceipt(
          host: hostHandle,
          sessionHandle: sessionHandle,
          epoch: epoch,
          registration: registration,
          request: BigInt.from(71),
          revision: expectedRevision,
        );
  }

  @override
  Future<void> crateApiConfirmSessionCopy({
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
  Future<frb.BridgeSessionCopyResult> crateApiRunSessionCopy({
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
    return frb.BridgeSessionCopyResult(
      host: hostHandle,
      sessionHandle: sessionHandle,
      epoch: epoch,
      request: badResult ? BigInt.from(99) : request,
      registration: registration,
      revision: expectedRevision,
      outcome: ready && reconcile
          ? frb.BridgeSessionCopyOutcome.readyToCreate
          : frb.BridgeSessionCopyOutcome.created,
    );
  }

  @override
  Future<frb.BridgeSessionCopyCompletion> crateApiFinishSessionCopy({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt request,
    required BigInt registration,
    required BigInt expectedRevision,
  }) async {
    events.add('finish');
    expect([
      hostHandle,
      sessionHandle,
      epoch,
      request,
      registration,
      expectedRevision,
    ], [2, 1, 1, 71, 6, 7].map(BigInt.from).toList());
    await duringFinish?.call();
    if (finishError != null) throw finishError!;
    return frb.BridgeSessionCopyCompletion(
      host: hostHandle,
      sessionHandle: sessionHandle,
      epoch: epoch,
      request: badCompletion ? BigInt.from(99) : request,
      registration: registration,
      revision: expectedRevision,
    );
  }

  @override
  Future<void> crateApiCancelSessionCopy({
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
  late CopyApi api;
  late bool current, cancelPanel, adopt, cancelCheck;
  late List<String> native;
  Object? adoptError, checkError, completionError, hideError, openError;
  bool? hideAcknowledgment;
  Map<String, dynamic>? opened;
  Future<void> Function()? duringCompletion, duringOpen;
  late Map<String, dynamic> completion;
  Future<void> Function()? duringPanel;
  late Map<String, dynamic> checked;
  setUp(() {
    api = CopyApi();
    RustLib.dispose();
    RustLib.initMock(api: api);
    current = true;
    cancelPanel = false;
    adopt = true;
    cancelCheck = false;
    adoptError = null;
    checkError = null;
    completionError = null;
    hideError = null;
    openError = null;
    hideAcknowledgment = true;
    opened = {
      'selection': 'saved-copy-selection',
      'name': 'Synthetic saved copy',
    };
    duringCompletion = null;
    duringOpen = null;
    completion = {
      'host': 2,
      'handle': 1,
      'epoch': 1,
      'selection': 'synthetic',
      'registration': 6,
      'ticket': 'copy-ticket',
    };
    duringPanel = null;
    native = [];
    checked = {
      'host': 2,
      'handle': 1,
      'epoch': 1,
      'selection': 'synthetic',
      'registration': 5,
      'ticket': 'copy-ticket',
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          native.add(call.method);
          switch (call.method) {
            case 'prepareSessionCopyScope':
              expect(call.arguments, {
                'host': 2,
                'handle': 1,
                'epoch': 1,
                'selection': 'synthetic',
              });
              await duringPanel?.call();
              return cancelPanel ? null : {...checked, 'registration': 4};
            case 'adoptSessionCopyRequest':
              expect(call.arguments, {
                'host': 2,
                'handle': 1,
                'epoch': 1,
                'registration': 4,
                'request': 71,
                'ticket': 'copy-ticket',
              });
              if (adoptError != null) throw adoptError!;
              return adopt;
            case 'prepareSessionCopyCheckScope':
              expect(call.arguments, {'ticket': 'copy-ticket', 'request': 71});
              if (checkError != null) throw checkError!;
              return cancelCheck ? null : checked;
            case 'prepareSessionCopyCompletion':
              expect(call.arguments, {'ticket': 'copy-ticket', 'request': 71});
              await duringCompletion?.call();
              if (completionError != null) throw completionError!;
              return completion;
            case 'hideSessionCopyPresentation':
              expect(call.arguments, {'ticket': 'copy-ticket', 'request': 71});
              if (hideError != null) throw hideError!;
              return hideAcknowledgment;
            case 'openSessionCopy':
              expect(call.arguments, {'ticket': 'copy-ticket', 'request': 71});
              await duringOpen?.call();
              if (openError != null) throw openError!;
              return opened;
            case 'endSessionCopySelection':
              expect(call.arguments, {'ticket': 'copy-ticket'});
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
  Future<copy.SessionCopyRequest?> prepare() => copy.prepareSessionCopy(
    access: const ChannelSessionCopyAccess(MethodChannel('dev.keeplune/core')),
    session: session,
    expectedRevision: BigInt.from(7),
    isCurrent: () => current,
  );
  test('prepare adopts exact receipt then confirms; success keeps owner until explicit close', () async {
    final request = (await prepare())!;
    expect(api.events, ['prepare', 'confirm']);
    expect(
      await request.run(reconcile: false),
      frb.BridgeSessionCopyOutcome.created,
    );
    expect(api.events, ['prepare', 'confirm', 'create']);
    await request.close();
    await request.close();
    expect(api.events.last, 'cancel');
    expect(api.events.where((e) => e == 'cancel').length, 1);
    expect(native.last, 'endSessionCopySelection');
  });
  test('canceled destination never prepares or writes', () async {
    cancelPanel = true;
    expect(await prepare(), isNull);
    expect(api.events, isEmpty);
  });
  test('missing source selection never opens a destination panel', () async {
    await expectLater(
      copy.prepareSessionCopy(
        access: const ChannelSessionCopyAccess(MethodChannel('dev.keeplune/core')),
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
      expect(native.last, 'endSessionCopySelection');
    },
  );
  test(
    'lost prepare DTO closes scope-owned pending plan without guessing request',
    () async {
      api.prepareError = StateError('private detail');
      await expectLater(prepare(), throwsA(isA<PlatformException>()));
      expect(api.events, ['prepare']);
      expect(native.last, 'endSessionCopySelection');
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
        expect(native.last, 'endSessionCopySelection');
      },
    );
  }
  test('lost confirm ACK cancels and never creates', () async {
    api.confirmError = StateError('private detail');
    await expectLater(prepare(), throwsA(isA<PlatformException>()));
    expect(api.events, ['prepare', 'confirm', 'cancel']);
  });
  test('wrong receipt does not cancel another request', () async {
    api.receipt = frb.BridgeSessionCopyReceipt(
      host: BigInt.from(9),
      sessionHandle: BigInt.one,
      epoch: BigInt.one,
      registration: BigInt.from(4),
      request: BigInt.from(99),
      revision: BigInt.from(7),
    );
    await expectLater(prepare(), throwsA(isA<PlatformException>()));
    expect(api.events, ['prepare']);
    expect(native.last, 'endSessionCopySelection');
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
          'save_as_pending',
        ),
      ),
    );
    expect(api.events, ['prepare', 'confirm', 'create']);
    api.runError = null;
    expect(await request.selectCheckScope(), isTrue);
    expect(
      await request.run(reconcile: true),
      frb.BridgeSessionCopyOutcome.created,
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
      frb.BridgeSessionCopyOutcome.readyToCreate,
    );
    expect(api.events.where((e) => e == 'create'), isEmpty);
    expect(
      await request.run(reconcile: false),
      frb.BridgeSessionCopyOutcome.created,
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
            'save_as_pending',
          ),
        ),
      );
      expect(api.events, ['prepare', 'confirm']);
      checkError = null;
      expect(await request.selectCheckScope(), isTrue);
      expect(
        await request.run(reconcile: true),
        frb.BridgeSessionCopyOutcome.created,
      );
      await request.close();
      expect(native.last, 'endSessionCopySelection');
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
          'save_as_pending',
        ),
      ),
    );
    await request.close();
    expect(api.events.last, 'cancel');
  });
  test('Created only confirms file creation; completion and explicit opening are separate', () async {
    final request = (await prepare())!;
    expect(
      await request.run(reconcile: false),
      frb.BridgeSessionCopyOutcome.created,
    );
    expect(request.copyAvailable, isFalse);
    expect(api.events, ['prepare', 'confirm', 'create']);
    await expectLater(
      request.openSavedCopy(),
      throwsA(isA<PlatformException>()),
    );
    expect(native, isNot(contains('openSessionCopy')));
    var closing = 0;
    await request.finish(
      onClosing: () {
        closing++;
        expect(native.last, 'hideSessionCopyPresentation');
        expect(api.events.last, 'create');
      },
    );
    expect(closing, 1);
    expect(api.events.last, 'finish');
    expect(request.copyAvailable, isTrue);
    expect(native, isNot(contains('openSessionCopy')));
    final value = await request.openSavedCopy();
    expect(value.selection, 'saved-copy-selection');
    await request.close();
    await request.close();
    expect(api.events.where((e) => e == 'cancel').length, 1);
    expect(native.last, 'endSessionCopySelection');
  });
  for (final lostAck in [false, true]) {
    test(
      'hide presentation ${lostAck ? 'lost ACK' : 'refusal'} prevents typed completion and automatic open',
      () async {
        final request = (await prepare())!;
        await request.run(reconcile: false);
        hideAcknowledgment = false;
        if (lostAck)
          hideError = PlatformException(code: 'synthetic-hidden-ack');
        var closing = 0;
        await expectLater(
          request.finish(onClosing: () => closing++),
          throwsA(isA<PlatformException>()),
        );
        expect(closing, 0);
        expect(api.events, isNot(contains('finish')));
        expect(native, isNot(contains('openSessionCopy')));
        await request.close();
      },
    );
  }
  test('foreign completion scope ticket cannot hide finish or open', () async {
    final request = (await prepare())!;
    await request.run(reconcile: false);
    completion['ticket'] = 'foreign-copy-ticket';
    await expectLater(
      request.finish(onClosing: () {}),
      throwsA(isA<PlatformException>()),
    );
    expect(request.copyAvailable, isFalse);
    expect(native, isNot(contains('hideSessionCopyPresentation')));
    await expectLater(
      request.openSavedCopy(),
      throwsA(isA<PlatformException>()),
    );
    expect(native, isNot(contains('openSessionCopy')));
    await request.close();
  });
  test(
    'lost completion preparation ACK never claims finish or opens',
    () async {
      final request = (await prepare())!;
      await request.run(reconcile: false);
      completionError = PlatformException(code: 'synthetic-completion-ack');
      await expectLater(
        request.finish(onClosing: () {}),
        throwsA(isA<PlatformException>()),
      );
      expect(request.copyAvailable, isFalse);
      expect(api.events, isNot(contains('finish')));
      expect(native, isNot(contains('openSessionCopy')));
      await request.close();
    },
  );
  for (final error in [
    frb.BridgeSessionCopyError.locked,
    frb.BridgeSessionCopyError.invalidHandle,
    frb.BridgeSessionCopyError.staleEpoch,
  ]) {
    test(
      'finish lifecycle failure maps to nonretryable core4: $error',
      () async {
        final request = (await prepare())!;
        await request.run(reconcile: false);
        api.finishError = error;
        await expectLater(
          request.finish(onClosing: () {}),
          throwsA(
            isA<PlatformException>().having((e) => e.code, 'code', 'core_4'),
          ),
        );
        expect(api.events.where((e) => e == 'finish').length, 1);
        await request.close();
      },
    );
  }
  for (final badTuple in [false, true]) {
    test(
      'finish ${badTuple ? 'foreign tuple' : 'lost ACK'} stays unconfirmed until explicit open choice',
      () async {
        final request = (await prepare())!;
        await request.run(reconcile: false);
        api.badCompletion = badTuple;
        if (!badTuple)
          api.finishError = StateError('synthetic lost finish reply');
        var closing = 0;
        await expectLater(
          request.finish(onClosing: () => closing++),
          throwsA(
            isA<PlatformException>().having(
              (e) => e.code,
              'code',
              'save_as_pending',
            ),
          ),
        );
        expect(closing, 1);
        expect(request.copyAvailable, isTrue);
        expect(native, isNot(contains('openSessionCopy')));
        expect(api.events.where((e) => e == 'finish').length, 1);
        final value = await request.openSavedCopy();
        expect(value.selection, 'saved-copy-selection');
        expect(native.where((e) => e == 'openSessionCopy').length, 1);
        await request.close();
        expect(api.events.last, 'cancel');
      },
    );
  }
  test(
    'lock during completion does not hide or finish the original presentation',
    () async {
      final request = (await prepare())!;
      await request.run(reconcile: false);
      duringCompletion = () async {
        current = false;
      };
      await expectLater(
        request.finish(onClosing: () {}),
        throwsA(isA<PlatformException>()),
      );
      expect(api.events, isNot(contains('finish')));
      expect(native, isNot(contains('hideSessionCopyPresentation')));
      await expectLater(
        request.openSavedCopy(),
        throwsA(isA<PlatformException>()),
      );
      await request.close();
      expect(api.events.last, 'cancel');
    },
  );
  test(
    'lock after typed finish reply cannot publish successful completion',
    () async {
      final request = (await prepare())!;
      await request.run(reconcile: false);
      api.duringFinish = () async {
        current = false;
      };
      await expectLater(
        request.finish(onClosing: () {}),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'core_4'),
        ),
      );
      expect(native, isNot(contains('openSessionCopy')));
      await request.close();
    },
  );
  test(
    'explicit open failure does not repeat file creation or completion',
    () async {
      final request = (await prepare())!;
      await request.run(reconcile: false);
      await request.finish(onClosing: () {});
      openError = PlatformException(code: 'synthetic-open-failure');
      await expectLater(
        request.openSavedCopy(),
        throwsA(isA<PlatformException>()),
      );
      expect(api.events, ['prepare', 'confirm', 'create', 'finish']);
      expect(request.copyAvailable, isTrue);
      await request.close();
    },
  );
  test('copy acknowledgement rejects invalid recovery metadata before adoption', () async {
    final request = (await prepare())!;
    addTearDown(request.close);
    await request.run(reconcile: false);
    await request.finish(onClosing: () {});
    opened = {
      'selection': 'saved-copy-selection',
      'name': 'Synthetic saved copy',
      'recovery': 'invalid',
    };
    await expectLater(
      request.openSavedCopy(),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'saved_not_opened')),
    );
  });

  test('open acknowledgement cannot reuse original selection and source handoff is allowed', () async {
    final request = (await prepare())!;
    await request.run(reconcile: false);
    await request.finish(onClosing: () {});
    opened = {'selection': 'synthetic', 'name': 'Synthetic saved copy'};
    await expectLater(
      request.openSavedCopy(),
      throwsA(
        isA<PlatformException>().having(
          (e) => e.code,
          'code',
          'saved_not_opened',
        ),
      ),
    );
    opened = {
      'selection': 'saved-copy-selection',
      'name': 'Synthetic saved copy',
    };
    duringOpen = () async {
      current = false;
    };
    // Native deliberately retires the old source while opening the new one.
    // Main owns the separate operation stamp that rejects actual late locks.
    expect(
      (await request.openSavedCopy()).selection,
      'saved-copy-selection',
    );
    await request.close();
  });
}
