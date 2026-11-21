import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/platform/attachment_export_access.dart';
import 'package:keeplune/bridge/attachment_export.dart';
import 'package:keeplune/bridge/editing_state.dart';
import 'package:keeplune/src/rust/api.dart' as frb;
import 'package:keeplune/src/rust/frb_generated.dart';

import 'flutter_test_config.dart';

class ExportApi extends SyntheticRustApi {
  int calls = 0;
  Object? error;
  Future<void> Function()? during;
  frb.BridgeAttachmentExportResult? receipt;
  @override
  Future<frb.BridgeAttachmentExportResult> crateApiExportEntryAttachment({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt registration,
    required String entryId,
    required String attachmentName,
    required BigInt expectedRevision,
  }) async {
    calls++;
    expect(hostHandle, BigInt.from(2));
    expect(sessionHandle, BigInt.one);
    expect(epoch, BigInt.from(3));
    expect(registration, BigInt.from(4));
    expect(entryId, 'synthetic-entry');
    expect(attachmentName, 'synthetic.bin');
    expect(expectedRevision, BigInt.from(5));
    await during?.call();
    if (error != null) throw error!;
    return receipt ??
        frb.BridgeAttachmentExportResult(
          host: hostHandle,
          sessionHandle: sessionHandle,
          epoch: epoch,
          registration: registration,
          revision: expectedRevision,
        );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dev.keeplune/core');
  const session = BridgeUnlockState(
    host: 2,
    handle: 1,
    epoch: 3,
    editable: false,
    selection: 'synthetic',
  );
  late ExportApi api;
  late bool current, cancel;
  late bool missingClose;
  late int prepares, closes;
  late Map<String, dynamic> scope;
  Future<void> Function()? duringPrepare;
  setUp(() {
    api = ExportApi();
    RustLib.dispose();
    RustLib.initMock(api: api);
    current = true;
    cancel = false;
    missingClose = false;
    prepares = 0;
    closes = 0;
    duringPrepare = null;
    scope = {'host': 2, 'handle': 1, 'epoch': 3, 'registration': 4};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'prepareAttachmentExportScope':
              prepares++;
              expect(call.arguments, {
                'host': 2,
                'handle': 1,
                'epoch': 3,
                'selection': 'synthetic',
                'suggestedName': 'synthetic.bin',
              });
              await duringPrepare?.call();
              return cancel ? null : scope;
            case 'closeAttachmentExportScope':
              closes++;
              expect(call.arguments, {'host': 2, 'registration': 4});
              if (missingClose) throw MissingPluginException();
              return true;
            default:
              fail(
                'No writer authorization, legacy export, paths or bytes: ${call.method}',
              );
          }
        });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );
  Future<bool> export({bool Function()? isCurrent}) => exportEntryAttachment(
    access: const ChannelAttachmentExportAccess(MethodChannel('dev.keeplune/core')),
    session: session,
    entryId: 'synthetic-entry',
    attachmentName: 'synthetic.bin',
    expectedRevision: BigInt.from(5),
    isCurrent: isCurrent ?? () => current,
  );
  Matcher code(String value) =>
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', value));
  test('readonly session exports through exact typed contract and closes capability', () async {
    expect(await export(), isTrue);
    expect(api.calls, 1);
    expect(prepares, 1);
    expect(closes, 1);
  });
  test('canceling system selection never invokes Rust', () async {
    cancel = true;
    expect(await export(), isFalse);
    expect(api.calls, 0);
    expect(closes, 0);
  });
  test('missing export scope withdrawal is explicit after the Rust write', () async {
    missingClose = true;
    await expectLater(export(), throwsA(isA<UnimplementedError>()));
    expect(api.calls, 1);
    expect(closes, 1);
  });
  test('malformed scope closes the registration without exporting', () async {
    scope['handle'] = 'invalid';
    await expectLater(export(), code('core_4'));
    expect(api.calls, 0);
    expect(closes, 1);
  });
  test('a canceled picker after revocation reports stale', () async {
    cancel = true;
    duringPrepare = () async { current = false; };
    await expectLater(export(), code('core_4'));
    expect(api.calls, 0);
    expect(closes, 0);
  });
  test('revoked caller never opens a system panel', () async {
    current = false;
    await expectLater(export(), code('core_4'));
    expect(prepares, 0);
  });
  test('revocation in transit to the picker callback prevents opening it', () async {
    await expectLater(
      export(isCurrent: () {
        if (current) scheduleMicrotask(() => current = false);
        return current;
      }),
      code('core_4'),
    );
    expect(prepares, 0);
    expect(api.calls, 0);
    expect(closes, 0);
  });
  test(
    'lock during panel refuses dispatch and closes exact registration',
    () async {
      duringPrepare = () async {
        current = false;
      };
      await expectLater(export(), code('core_4'));
      expect(api.calls, 0);
      expect(closes, 1);
    },
  );
  test('foreign session scope refuses before export', () async {
    scope['handle'] = 99;
    await expectLater(export(), code('core_4'));
    expect(api.calls, 0);
    expect(closes, 1);
  });
  test('late successful receipt is uncertain without retry', () async {
    api.during = () async {
      current = false;
    };
    await expectLater(export(), code('core_15'));
    expect(api.calls, 1);
    expect(closes, 1);
  });
  test('wrong revision receipt is uncertain', () async {
    api.receipt = frb.BridgeAttachmentExportResult(
      host: BigInt.from(2),
      sessionHandle: BigInt.one,
      epoch: BigInt.from(3),
      registration: BigInt.from(4),
      revision: BigInt.from(99),
    );
    await expectLater(export(), code('core_15'));
    expect(closes, 1);
  });
  for (final entry in {
    frb.BridgeAttachmentExportError.conflict: 'core_10',
    frb.BridgeAttachmentExportError.invalidArgument: 'core_1',
    frb.BridgeAttachmentExportError.storageUnavailable: 'core_13',
    frb.BridgeAttachmentExportError.commitUncertain: 'core_15',
    frb.BridgeAttachmentExportError.internal: 'core_15',
  }.entries) {
    test('${entry.key.name} is mapped without retry', () async {
      api.error = entry.key;
      await expectLater(export(), code(entry.value));
      expect(api.calls, 1);
      expect(closes, 1);
    });
  }
  test('unknown post-dispatch error is sanitized and uncertain', () async {
    api.error = PlatformException(
      code: 'private',
      message: 'private diagnostic',
    );
    await expectLater(export(), code('core_15'));
    expect(api.calls, 1);
    expect(closes, 1);
  });
}
