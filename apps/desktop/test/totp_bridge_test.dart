import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/bridge/editing_state.dart';
import 'package:keeplune/bridge/totp.dart';
import 'package:keeplune/src/rust/api.dart' as frb;
import 'package:keeplune/src/rust/frb_generated.dart';

import 'flutter_test_config.dart';

frb.BridgeEntryTotp code({
  int epoch = 1,
  int revision = 7,
  String code = '012345',
  int digits = 6,
  int period = 30,
  int sampled = 100,
  int expires = 20,
  int until = 120,
}) => frb.BridgeEntryTotp(
  epoch: BigInt.from(epoch),
  revision: BigInt.from(revision),
  code: code,
  digits: digits,
  period: period,
  expiresIn: expires,
  sampledAt: BigInt.from(sampled),
  validUntil: BigInt.from(until),
);

class TotpApi extends SyntheticRustApi {
  frb.BridgeEntryTotp? response;
  frb.BridgeReadError? failure;
  bool transportFailure = false, absent = false, valid = true;
  int queries = 0, validations = 0;
  void Function()? completing;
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
    if (failure != null) throw failure!;
    if (transportFailure) throw StateError('PRIVATE_TOTP');
    completing?.call();
    return absent ? null : response ?? code();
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
  for (final c in <String, frb.BridgeEntryTotp>{
    'epoch': code(epoch: 2),
    'revision': code(revision: 8),
    'digits': code(digits: 8),
    'code': code(code: '12x456'),
    'period': code(period: 301),
    'remaining': code(expires: 0, until: 100),
    'deadline': code(until: 121),
    'self-consistent off-period window': code(expires: 10, until: 110),
    'future window extension': code(expires: 30, until: 130),
  }.entries) {
    test('rejects invalid ${c.key} projection', () async {
      api.response = c.value;
      await expectLater(query(), throwsA(isA<PlatformException>()));
      expect(api.queries, 1);
    });
  }
  test('late query after lock rejects its result', () async {
    api.completing = () => current = false;
    await expectLater(
      query(),
      throwsA(
        isA<PlatformException>().having((e) => e.code, 'code', 'staleEpoch'),
      ),
    );
  });
  test('already retired session never queries', () async {
    current = false;
    await expectLater(query(), throwsA(isA<PlatformException>()));
    expect(api.queries, 0);
  });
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
