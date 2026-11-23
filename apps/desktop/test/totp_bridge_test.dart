import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/bridge/editing_state.dart';
import 'package:keeplune/bridge/totp.dart';
import 'package:keeplune/src/rust/api.dart' as frb;
import 'package:keeplune/src/rust/frb_generated.dart';

import 'flutter_test_config.dart';

frb.BridgeEntryTotp code() => frb.BridgeEntryTotp(
  epoch: BigInt.one,
  revision: BigInt.from(7),
  code: '012345',
  digits: 6,
  period: 30,
  expiresIn: 20,
  sampledAt: BigInt.from(100),
  validUntil: BigInt.from(120),
);

class TotpApi extends SyntheticRustApi {
  frb.BridgeReadError? failure;
  bool transportFailure = false, absent = false, valid = true;
  int queries = 0, validations = 0;
  void Function()? completing;
  void Function()? beforeCopyDelivery;

  @override
  Future<frb.BridgeTotpCopyResult> crateApiCopyEntryTotp({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required String entryId,
    required BigInt expectedRevision,
    required FutureOr<BigInt> Function() now,
    required FutureOr<bool> Function(frb.BridgeEntryTotp) copy,
    required FutureOr<bool> Function() isCurrent,
  }) async {
    expect(await isCurrent(), isTrue);
    beforeCopyDelivery?.call();
    final copied = await copy(code());
    if (!await isCurrent()) return frb.BridgeTotpCopyResult.revoked;
    return copied
        ? frb.BridgeTotpCopyResult.copied
        : frb.BridgeTotpCopyResult.unavailable;
  }

  @override
  Future<frb.BridgeTotpMetadata?> crateApiValidateTotpUri({
    required String uri,
  }) async {
    validations++;
    if (failure != null) throw failure!;
    if (transportFailure) throw StateError('PRIVATE_URI');
    return valid
        ? const frb.BridgeTotpMetadata(
            algorithm: frb.BridgeTotpAlgorithm.sha256,
            digits: 8,
            period: 60,
          )
        : null;
  }

  @override
  Future<frb.BridgeEntryTotp?> crateApiQueryEntryTotp({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required String entryId,
    required BigInt expectedRevision,
    BigInt? unixSeconds,
  }) async {
    queries++;
    expectSync(hostHandle, BigInt.two);
    expectSync(sessionHandle, BigInt.one);
    expectSync(epoch, BigInt.one);
    expectSync(entryId, 'entry');
    expectSync(expectedRevision, BigInt.from(7));
    expectSync(unixSeconds, isNull);
    completing?.call();
    if (failure != null) throw failure!;
    if (transportFailure) throw StateError('PRIVATE_TOTP');
    return absent ? null : code();
  }
}

const session = BridgeUnlockState(
  host: 2,
  handle: 1,
  epoch: 1,
  editable: true,
  selection: 'synthetic',
);
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late TotpApi api;
  late bool current;
  setUp(() {
    RustLib.dispose();
    api = TotpApi();
    RustLib.initMock(api: api);
    current = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('dev.keeplune/core'),
          (call) async =>
              throw StateError('No platform TOTP fallback permitted'),
        );
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('dev.keeplune/core'),
          null,
        ),
  );
  Future<EntryTotp?> query() =>
      readEntryTotp(session, 'entry', 7, isCurrent: () => current);
  test('validation delegates to typed authority and malformed URI is optional None', () async {
    expect(await validateTotpUri('synthetic URI'), true);
    api.valid = false;
    expect(await validateTotpUri('synthetic invalid'), false);
    expect(api.validations, 2);
  });
  test('query binds host session epoch observed revision and uses Rust current time', () async {
    final v = (await query())!;
    expect(v.code, '012345');
    expect(v.remainingAt(101), 19);
    expect(api.queries, 1);
  });
  test('absolute deadline survives delayed ticks and denies exact expiry and backwards clock', () async {
    final v = (await query())!;
    expect(v.remainingAt(119), 1);
    expect(v.remainingAt(120), 0);
    expect(v.remainingAt(125), 0);
    expect(v.validAt(119), true);
    expect(v.validAt(120), false);
    expect(v.validAt(89), false);
  });
  test('missing or malformed stored OTP does not fabricate a code', () async {
    api.absent = true;
    expect(await query(), isNull);
  });
  test('late query after lock rejects its result', () async {
    api.completing = () => current = false;
    await expectLater(
      query(),
      throwsA(
        isA<PlatformException>().having((e) => e.code, 'code', 'staleEpoch'),
      ),
    );
  });
  test('a late typed failure is suppressed after revocation', () async {
    api.completing = () => current = false;
    api.failure = frb.BridgeReadError.conflict;
    await expectLater(
      query(),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'staleEpoch')),
    );
  });
  test('already retired session never queries', () async {
    current = false;
    await expectLater(query(), throwsA(isA<PlatformException>()));
    expect(api.queries, 0);
  });
  test(
    'copy revoked during callback delivery never reaches the platform',
    () async {
      api.beforeCopyDelivery = () => current = false;
      var writes = 0;
      final result = await copyEntryTotp(
        session,
        'entry',
        7,
        isCurrent: () => current,
        copy: (_) async {
          writes++;
          return true;
        },
      );
      expect(result, TotpCopyResult.revoked);
      expect(writes, 0);
    },
  );
  test(
    'errors are stable and do not expose transport diagnostics or URI',
    () async {
      api.transportFailure = true;
      await expectLater(
        query(),
        throwsA(
          isA<PlatformException>()
              .having((e) => e.code, 'code', 'bridge_unavailable')
              .having((e) => e.message, 'message', isNot(contains('PRIVATE'))),
        ),
      );
      await expectLater(
        validateTotpUri('synthetic URI'),
        throwsA(
          isA<PlatformException>().having(
            (e) => e.message,
            'message',
            isNot(contains('PRIVATE')),
          ),
        ),
      );
    },
  );
  test(
    'typed stale query errors remain distinguishable from absent OTP',
    () async {
      api.failure = frb.BridgeReadError.conflict;
      await expectLater(
        query(),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'conflict'),
        ),
      );
    },
  );
}
