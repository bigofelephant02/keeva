import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/bridge/password_generation.dart';
import 'package:keeplune/bridge/editing_state.dart';
import 'package:keeplune/src/rust/api.dart' as frb;
import 'package:keeplune/src/rust/frb_generated.dart';

import 'flutter_test_config.dart';

class GeneratorApi extends SyntheticRustApi {
  int calls = 0, epoch = 1, revision = 7, bits = 120;
  bool transportFailure = false;
  String? value;
  frb.BridgeReadError? failure;
  void Function()? completing;
  frb.BridgeGeneratedPassword result(bool phrase) {
    calls++;
    if (failure != null) throw failure!;
    if (transportFailure) throw StateError('PRIVATE_GENERATOR_OPTIONS');
    completing?.call();
    return frb.BridgeGeneratedPassword(
      epoch: BigInt.from(epoch),
      revision: BigInt.from(revision),
      value:
          value ??
          (phrase
              ? List.filled(6, 'synthetic').join(' ')
              : List.filled(24, 'G').join()),
      entropyBits: bits,
    );
  }

  void check(BigInt host, BigInt handle, BigInt requestedEpoch) {
    expectSync(host, BigInt.two);
    expectSync(handle, BigInt.one);
    expectSync(requestedEpoch, BigInt.one);
  }

  @override
  Future<frb.BridgeGeneratedPassword> crateApiGeneratePassword({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required frb.BridgePasswordOptions options,
  }) async {
    check(hostHandle, sessionHandle, epoch);
    expectSync(options.length, 24);
    expectSync(options.classes, 15);
    expectSync(options.excludeSimilar, true);
    expectSync(options.excluded, '09');
    return result(false);
  }

  @override
  Future<frb.BridgeGeneratedPassword> crateApiGeneratePassphrase({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required int words,
  }) async {
    check(hostHandle, sessionHandle, epoch);
    expectSync(words, 6);
    return result(true);
  }
}

const session = BridgeUnlockState(
  host: 2,
  handle: 1,
  epoch: 1,
  editable: false,
  selection: 'synthetic',
);
const random = {
  'mode': 'random',
  'length': 24,
  'classes': 15,
  'excludeSimilar': true,
  'excluded': '09',
};
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late GeneratorApi api;
  late bool current;
  setUp(() {
    RustLib.dispose();
    api = GeneratorApi();
    RustLib.initMock(api: api);
    current = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('dev.keeplune/core'),
          (call) async => throw StateError(
            'No generator fallback or writer request permitted',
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
  Future<dynamic> generate([Map<String, dynamic> options = random]) =>
      generateDraftPassword(session, 7, options, isCurrent: () => current);
  test(
    'random delegates typed options and retains Rust entropy with no writer',
    () async {
      final value = await generate();
      expect(value.value.length, 24);
      expect(value.entropyBits, 120);
      expect(api.calls, 1);
    },
  );
  test('phrase has a separate typed endpoint and retains word count', () async {
    final value = await generate({'mode': 'phrase', 'words': 6});
    expect(value.value.split(' ').length, 6);
    expect(api.calls, 1);
  });
  test('late lifecycle revocation discards the result', () async {
    api.completing = () => current = false;
    await expectLater(
      generate(),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'core_4')),
    );
  });
  test('already revoked request does not generate', () async {
    current = false;
    await expectLater(generate(), throwsA(isA<PlatformException>()));
    expect(api.calls, 0);
  });
  test('wrong epoch cannot populate the preview', () async {
    api.epoch = 2;
    await expectLater(
      generate(),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'core_4')),
    );
  });
  test('wrong model revision cannot populate an older workspace', () async {
    api.revision = 8;
    await expectLater(
      generate(),
      throwsA(
        isA<PlatformException>().having((e) => e.code, 'code', 'core_10'),
      ),
    );
  });
  test('invalid length result does not become a usable preview', () async {
    api.value = 'short';
    await expectLater(
      generate(),
      throwsA(
        isA<PlatformException>().having((e) => e.code, 'code', 'unavailable'),
      ),
    );
  });
  test(
    'invalid entropy is rejected instead of replacing strength metadata',
    () async {
      api.bits = 1001;
      await expectLater(generate(), throwsA(isA<PlatformException>()));
    },
  );
  test(
    'phrase result must contain exactly the requested nonempty words',
    () async {
      api.value = 'synthetic  synthetic synthetic synthetic synthetic';
      await expectLater(
        generate({'mode': 'phrase', 'words': 6}),
        throwsA(isA<PlatformException>()),
      );
    },
  );
  for (final option in <Map<String, dynamic>>[
    {...random, 'classes': 0},
    {...random, 'length': 7},
    {...random, 'excluded': 'not-ascii密'},
    {...random, 'excluded': List.filled(97, 'x').join()},
    {...random, 'unknown': true},
    {'mode': 'phrase', 'words': 5},
  ]) {
    test(
      'invalid transport options make no wire call: ${option.keys.join(',')}/${option['classes']}/${option['length']}/${option['words']}/${(option['excluded'] as String?)?.length}',
      () async {
        await expectLater(
          generate(option),
          throwsA(
            isA<PlatformException>().having((e) => e.code, 'code', 'core_1'),
          ),
        );
        expect(api.calls, 0);
      },
    );
  }
  test(
    'Core invalid options retain the established option-error code',
    () async {
      api.failure = frb.BridgeReadError.invalidArgument;
      await expectLater(
        generate(),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'core_1'),
        ),
      );
    },
  );
  test('private transport diagnostics never reach preview errors', () async {
    api.transportFailure = true;
    await expectLater(
      generate(),
      throwsA(
        isA<PlatformException>().having(
          (e) => e.message,
          'message',
          isNot(contains('PRIVATE')),
        ),
      ),
    );
  });
}
