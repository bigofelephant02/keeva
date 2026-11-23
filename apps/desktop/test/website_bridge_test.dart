import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/vault_workspace_access.dart';
import 'package:keeplune/bridge/editing_state.dart';
import 'package:keeplune/bridge/website.dart';
import 'package:keeplune/platform/content_actions.dart';
import 'package:keeplune/src/rust/api.dart' as frb;
import 'package:keeplune/src/rust/frb_generated.dart';

import 'flutter_test_config.dart';

class WebsiteApi extends SyntheticRustApi {
  int calls = 0, epoch = 1, revision = 7;
  BigInt token = BigInt.from(99);
  String expectedEntryId = 'synthetic-entry';
  Object? failure;
  void Function()? completing;
  @override
  Future<frb.BridgeWebsiteLaunch> crateApiPrepareEntryWebsite({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required String entryId,
    required BigInt expectedRevision,
  }) async {
    calls++;
    expectSync(hostHandle, BigInt.two);
    expectSync(sessionHandle, BigInt.one);
    expectSync(epoch, BigInt.one);
    expectSync(entryId, expectedEntryId);
    expectSync(expectedRevision, BigInt.from(7));
    completing?.call();
    if (failure != null) throw failure!;
    return frb.BridgeWebsiteLaunch(
      epoch: BigInt.from(this.epoch),
      revision: BigInt.from(revision),
      launchToken: token,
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
  late WebsiteApi api;
  late bool current;
  setUp(() {
    RustLib.dispose();
    api = WebsiteApi();
    RustLib.initMock(api: api);
    current = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('dev.keeplune/core'),
          (_) async => throw StateError('No legacy fallback permitted'),
        );
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('dev.keeplune/core'),
          null,
        ),
  );
  Future<int> prepare() =>
      prepareWebsite(session, 'synthetic-entry', 7, isCurrent: () => current);
  test('read-only session can obtain an opaque authority without a value transport', () async {
    expect(await prepare(), 99);
    expect(api.calls, 1);
  });
  test(
    'revoked before or after preparation refuses disclosure to platform',
    () async {
      current = false;
      await expectLater(prepare(), throwsA(isA<PlatformException>()));
      expect(api.calls, 0);
      current = true;
      api.completing = () => current = false;
      await expectLater(prepare(), throwsA(isA<PlatformException>()));
    },
  );
  test('a late website read error belongs to the revoked selection', () async {
    api.completing = () => current = false;
    api.failure = frb.BridgeReadError.resourceLimit;
    await expectLater(
      prepare(),
      throwsA(isA<PlatformException>().having(
        (error) => error.message,
        'message',
        '密码库已锁定或条目已改变，请重新打开条目',
      )),
    );
  });
  test('workspace does not launch after the selected entry changes', () async {
    const channel = MethodChannel('test.keelune/website');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var launches = 0;
    messenger.setMockMethodCallHandler(channel, (_) async {
      launches++;
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    var selected = true;
    api.completing = () => selected = false;
    final access = RustVaultWorkspaceAccess(
      session,
      () => current,
      content: const VaultWorkspaceContent(
        websiteLauncher: ChannelWebsiteLauncher(channel),
      ),
    );
    await expectLater(
      access.openWebsite('synthetic-entry', 7, isSelected: () => selected),
      throwsA(isA<PlatformException>()),
    );
    expect(api.calls, 1);
    expect(launches, 0);
  });

  test('epoch and revision mismatches are rejected', () async {
    api.epoch = 2;
    await expectLater(prepare(), throwsA(isA<PlatformException>()));
    api.epoch = 1;
    api.revision = 8;
    await expectLater(prepare(), throwsA(isA<PlatformException>()));
  });
  test('zero and out-of-range transport tokens are rejected', () async {
    for (final token in [BigInt.zero, BigInt.one << 63]) {
      api.token = token;
      await expectLater(prepare(), throwsA(isA<PlatformException>()));
    }
  });
  test('entry identifiers are passed to Rust for validation', () async {
    api.failure = frb.BridgeReadError.invalidArgument;
    for (final id in ['', 'bad\u0000entry', 'x' * 257]) {
      api.expectedEntryId = id;
      await expectLater(
        prepareWebsite(session, id, 7, isCurrent: () => true),
        throwsA(isA<PlatformException>()),
      );
    }
    expect(api.calls, 3);
  });
  test('oversize authority preserves actionable size guidance', () async {
    api.failure = frb.BridgeReadError.resourceLimit;
    await expectLater(
      prepare(),
      throwsA(
        isA<PlatformException>().having(
          (e) => e.message,
          'message',
          contains('缩短网址'),
        ),
      ),
    );
  });
  test(
    'typed and unexpected failures are mapped without exception payloads',
    () async {
      for (final failure in [
        frb.BridgeReadError.conflict,
        frb.BridgeReadError.internal,
        StateError('PRIVATE_URL_MUST_NOT_LEAK'),
      ]) {
        api.failure = failure;
        try {
          await prepare();
          fail('Must refuse');
        } on PlatformException catch (e) {
          expect(e.toString(), isNot(contains('PRIVATE_URL_MUST_NOT_LEAK')));
          expect(e.details, isNull);
        }
      }
    },
  );
}
