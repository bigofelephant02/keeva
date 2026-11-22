import 'package:flutter/services.dart';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/bridge/entry_field.dart';
import 'package:keeplune/bridge/editing_state.dart';
import 'package:keeplune/src/rust/api.dart' as frb;
import 'package:keeplune/src/rust/frb_generated.dart';

import 'flutter_test_config.dart';

class FieldApi extends SyntheticRustApi {
  int reads = 0, epoch = 1, revision = 7;
  String name = 'Password', value = 'synthetic field';
  bool transportFailure = false;
  frb.BridgeReadError? failure;
  void Function()? completing;
  @override
  Future<frb.BridgeEntryFieldValue> crateApiQueryEntryField({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required String entryId,
    required String fieldName,
    required BigInt expectedRevision,
  }) async {
    reads++;
    expectSync(hostHandle, BigInt.two);
    expectSync(sessionHandle, BigInt.one);
    expectSync(epoch, BigInt.one);
    expectSync(entryId, 'entry');
    expectSync(fieldName, name);
    expectSync(expectedRevision, BigInt.from(7));
    if (failure != null) throw failure!;
    if (utf8.encode(value).length > 8192) throw frb.BridgeReadError.resourceLimit;
    if (transportFailure) throw StateError('PRIVATE_FIELD');
    completing?.call();
    return frb.BridgeEntryFieldValue(
      epoch: BigInt.from(this.epoch),
      revision: BigInt.from(revision),
      value: value,
    );
  }
}

const session = BridgeUnlockState(
  host: 2,
  handle: 1,
  epoch: 1,
  editable: false,
  selection: 'synthetic',
);
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FieldApi api;
  late bool current;
  setUp(() {
    RustLib.dispose();
    api = FieldApi();
    RustLib.initMock(api: api);
    current = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('dev.keeplune/core'),
          (call) async => throw StateError(
            'No legacy field business route or writer authorization permitted',
          ),
        );
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('dev.keeplune/core'),
          null,
        ),
  );
  Future<String> read() =>
      readEntryField(session, 'entry', api.name, 7, isCurrent: () => current);
  test('read-only single-field query is scoped to the observed revision with no writer', () async {
    expect(await read(), 'synthetic field');
    expect(api.reads, 1);
  });
  test('stored empty key and empty value are preserved', () async {
    api.name = '';
    api.value = '';
    expect(await read(), isEmpty);
    expect(api.reads, 1);
  });
  test('wrong epoch cannot return a field', () async {
    api.epoch = 2;
    await expectLater(
      read(),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'core_4')),
    );
  });
  test(
    'wrong revision cannot silently replace the seen entry projection',
    () async {
      api.revision = 8;
      await expectLater(
        read(),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'core_10'),
        ),
      );
    },
  );
  test('late lock rejects the field and prevents future queries', () async {
    api.completing = () => current = false;
    await expectLater(read(), throwsA(isA<PlatformException>()));
    final count = api.reads;
    await expectLater(read(), throwsA(isA<PlatformException>()));
    expect(api.reads, count);
  });
  test(
    'oversized UTF8 value gets an actionable error rather than truncation',
    () async {
      api.value = List.filled(3000, '密').join();
      await expectLater(
        read(),
        throwsA(
          isA<PlatformException>()
              .having((e) => e.code, 'code', 'field_too_large')
              .having((e) => e.message, 'message', contains('8 KiB')),
        ),
      );
    },
  );
  test('exact 8 KiB UTF8 value remains readable', () async {
    api.value = List.filled(8192, 'x').join();
    expect((await read()).length, 8192);
  });
  test('backend resource limit maps to the same bounded-field error', () async {
    api.failure = frb.BridgeReadError.resourceLimit;
    await expectLater(
      read(),
      throwsA(
        isA<PlatformException>().having(
          (e) => e.code,
          'code',
          'field_too_large',
        ),
      ),
    );
  });
  for (final name in ['bad\u0000key', List.filled(4097, 'x').join()]) {
    test('Rust invalid key error is displayed: ${name.length}', () async {
      api.name = name;
      api.failure = frb.BridgeReadError.invalidArgument;
      await expectLater(
        read(),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'core_1'),
        ),
      );
      expect(api.reads, 1);
    });
  }
  test('diagnostics never appear in a transport error', () async {
    api.transportFailure = true;
    await expectLater(
      read(),
      throwsA(
        isA<PlatformException>()
            .having((e) => e.code, 'code', 'bridge_unavailable')
            .having(
              (e) => e.message,
              'message',
              isNot(contains('PRIVATE_FIELD')),
            ),
      ),
    );
  });
}
