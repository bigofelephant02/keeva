import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/vault_workspace_access.dart';
import 'package:keeplune/platform/protected_clipboard.dart';
import 'package:keeplune/bridge/history.dart';
import 'package:keeplune/bridge/attachments.dart';
import 'package:keeplune/bridge/editing_state.dart';
import 'package:keeplune/src/rust/api.dart' as frb;
import 'package:keeplune/src/rust/frb_generated.dart';

import 'flutter_test_config.dart';

class HistoryReadApi extends SyntheticRustApi {
  int epoch = 1, revision = 7;
  bool badOffset = false, badIndex = false, badAttachment = false;
  String value = 'synthetic protected history';
  String expectedFieldName = 'Password';
  frb.BridgeReadError? failure;
  void Function()? completing;
  int reads = 0;
  void check(
    BigInt host,
    BigInt session,
    BigInt requestedEpoch,
    String id,
    BigInt requestedRevision,
  ) {
    expectSync(host, BigInt.two);
    expectSync(session, BigInt.one);
    expectSync(requestedEpoch, BigInt.one);
    expectSync(id, 'entry');
    expectSync(requestedRevision, BigInt.from(7));
    reads++;
    if (failure != null) throw failure!;
    completing?.call();
  }

  @override
  Future<frb.BridgeHistoryPage> crateApiQueryEntryHistoryPage({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required String entryId,
    required BigInt expectedRevision,
    required BigInt offset,
    required int limit,
  }) async {
    check(hostHandle, sessionHandle, epoch, entryId, expectedRevision);
    return frb.BridgeHistoryPage(
      epoch: BigInt.from(this.epoch),
      revision: BigInt.from(revision),
      total: BigInt.from(3),
      offset: badOffset ? BigInt.one : offset,
      history: [
        for (
          var i = 2 - offset.toInt();
          i >= 0 && i > 2 - offset.toInt() - limit;
          i--
        )
          frb.BridgeHistorySummary(
            index: BigInt.from(i),
            modified: null,
            fields: BigInt.two,
            attachments: BigInt.one,
          ),
      ],
    );
  }

  @override
  Future<frb.BridgeHistoryDetail> crateApiQueryHistoryDetail({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required String entryId,
    required BigInt expectedRevision,
    required BigInt index,
  }) async {
    check(hostHandle, sessionHandle, epoch, entryId, expectedRevision);
    return frb.BridgeHistoryDetail(
      epoch: BigInt.from(this.epoch),
      revision: BigInt.from(revision),
      index: badIndex ? BigInt.zero : index,
      fields: const [
        frb.BridgeEntryField(name: 'Password', protected: true, empty: false),
      ],
    );
  }

  @override
  Future<frb.BridgeHistoryField> crateApiQueryHistoryField({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required String entryId,
    required BigInt expectedRevision,
    required BigInt index,
    required String fieldName,
  }) async {
    check(hostHandle, sessionHandle, epoch, entryId, expectedRevision);
    expectSync(index, BigInt.two);
    expectSync(fieldName, expectedFieldName);
    if (utf8.encode(value).length > 8192) throw frb.BridgeReadError.resourceLimit;
    return frb.BridgeHistoryField(
      epoch: BigInt.from(this.epoch),
      revision: BigInt.from(revision),
      value: value,
    );
  }

  @override
  Future<frb.BridgeAttachmentPage> crateApiQueryEntryAttachments({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required String entryId,
    required BigInt expectedRevision,
    required BigInt offset,
    required int limit,
  }) async {
    check(hostHandle, sessionHandle, epoch, entryId, expectedRevision);
    expectSync(limit, 100);
    return frb.BridgeAttachmentPage(
      epoch: BigInt.from(this.epoch),
      revision: BigInt.from(revision),
      total: BigInt.one,
      offset: offset,
      attachments: [
        frb.BridgeAttachmentSummary(
          name: 'synthetic.bin',
          bytes: badAttachment ? BigInt.from(-1) : BigInt.zero,
        ),
      ],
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
  late HistoryReadApi api;
  late bool current;
  setUp(() {
    RustLib.dispose();
    api = HistoryReadApi();
    RustLib.initMock(api: api);
    current = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('dev.keeplune/core'),
          (call) async => throw StateError(
            'No platform history or write authorization fallback',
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
  Future<frb.BridgeHistoryPage> page(int offset) => readHistoryPage(
    session,
    'entry',
    7,
    offset,
    limit: 2,
    isCurrent: () => current,
  );
  Future<String> field() => readHistoryField(
    session,
    'entry',
    7,
    2,
    'Password',
    isCurrent: () => current,
  );
  test('read-only pages preserve original reverse indices across offset without writer authorization', () async {
    expect((await page(0)).history.map((x) => x.index.toInt()), [2, 1]);
    expect((await page(2)).history.map((x) => x.index.toInt()), [0]);
  });
  test('detail returns metadata only and binds the original index', () async {
    final detail = await readHistoryDetail(
      session,
      'entry',
      7,
      2,
      isCurrent: () => current,
    );
    expect(detail.fields.single.protected, true);
    expect(detail.fields.single.name, 'Password');
  });
  test('copy only hands off a still selected history field', () async {
    const channel = MethodChannel('test/history-clipboard');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final copies = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'clipboardContext') return 'synthetic-context';
      if (call.method == 'clipboardNoticeSeconds') return null;
      copies.add(call);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final access = RustVaultWorkspaceAccess(
      session,
      () => current,
      content: VaultWorkspaceContent(
        clipboard: ClipboardRelay(channel),
        clipboardSeconds: () => 30,
      ),
    );
    var selected = true;
    Future<bool> copy() => access.copyHistoryField(
      'entry', 7, 2, 'Password', isSelected: () => selected,
    );

    api.completing = () => selected = false;
    expect(await copy(), isFalse);
    expect(copies, isEmpty);
    api.completing = null;
    selected = true;
    expect(await copy(), isTrue);
    expect(copies.single.method, 'copyText');
    final arguments = copies.single.arguments as Map;
    expect(arguments['text'], api.value);
    expect(
      (arguments['notAfterUnixSeconds'] as int) -
          (arguments['notBeforeUnixSeconds'] as int),
      30,
    );
  });

  test('a history read cannot copy after the clipboard generation changes', () async {
    const channel = MethodChannel('test/history-clipboard-generation');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final copies = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'clipboardContext') return 'synthetic-context';
      if (call.method == 'clipboardNoticeSeconds') return null;
      copies.add(call);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final relay = ClipboardRelay(channel);
    final access = RustVaultWorkspaceAccess(
      session,
      () => current,
      content: VaultWorkspaceContent(clipboard: relay, clipboardSeconds: () => 30),
    );
    api.completing = () {
      relay.invalidate();
      unawaited(relay.refresh());
    };

    expect(await access.copyHistoryField(
      'entry', 7, 2, 'Password', isSelected: () => true,
    ), isFalse);
    expect(copies, isEmpty);
  });

  test('explicit field access alone returns bounded content', () async {
    expect(await field(), 'synthetic protected history');
  });
  test('read-only attachment metadata includes zero byte files without native bytes', () async {
    final p = await readEntryAttachments(
      session,
      'entry',
      7,
      0,
      isCurrent: () => current,
    );
    expect(p.attachments.single.bytes, BigInt.zero);
  });
  test('stored empty history field names remain readable without enabling creation', () async {
    api.expectedFieldName = '';
    expect(
      await readHistoryField(
        session,
        'entry',
        7,
        2,
        '',
        isCurrent: () => current,
      ),
      'synthetic protected history',
    );
  });
  test('NUL field names are rejected before crossing the bridge', () async {
    await expectLater(
      readHistoryField(
        session,
        'entry',
        7,
        2,
        'bad\u0000name',
        isCurrent: () => current,
      ),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'core_1')),
    );
    expect(api.reads, 0);
  });
  test('stale revision is rejected rather than silently rebound', () async {
    api.revision = 8;
    await expectLater(
      page(0),
      throwsA(
        isA<PlatformException>().having((e) => e.code, 'code', 'core_10'),
      ),
    );
  });
  test('stale epoch is rejected', () async {
    api.epoch = 2;
    await expectLater(
      field(),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'core_4')),
    );
  });
  test('offset mismatch cannot reorder or skip history versions', () async {
    api.badOffset = true;
    await expectLater(page(0), throwsA(isA<PlatformException>()));
  });
  test('Rust rejection of invalid history indices is shown as a conflict', () async {
    api.failure = frb.BridgeReadError.conflict;
    await expectLater(
      page(0),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'core_10')),
    );
  });
  test('different history detail index cannot leak another version', () async {
    api.badIndex = true;
    await expectLater(
      readHistoryDetail(session, 'entry', 7, 2, isCurrent: () => current),
      throwsA(isA<PlatformException>()),
    );
  });
  test(
    'oversized multibyte field remains hidden with an actionable stable error',
    () async {
      api.value = List.filled(3000, '密').join();
      await expectLater(
        field(),
        throwsA(
          isA<PlatformException>()
              .having((e) => e.code, 'code', 'history_field_too_large')
              .having((e) => e.message, 'message', contains('8 KiB')),
        ),
      );
    },
  );
  test(
    'backend field resource limit maps to the same actionable error',
    () async {
      api.failure = frb.BridgeReadError.resourceLimit;
      await expectLater(
        field(),
        throwsA(
          isA<PlatformException>().having(
            (e) => e.code,
            'code',
            'history_field_too_large',
          ),
        ),
      );
    },
  );
  test('negative attachment bytes are rejected without truncation', () async {
    api.badAttachment = true;
    await expectLater(
      readEntryAttachments(session, 'entry', 7, 0, isCurrent: () => current),
      throwsA(isA<PlatformException>()),
    );
  });
  test(
    'late lock rejects values and already retired sessions make no calls',
    () async {
      api.completing = () => current = false;
      await expectLater(field(), throwsA(isA<PlatformException>()));
      final count = api.reads;
      await expectLater(page(0), throwsA(isA<PlatformException>()));
      expect(api.reads, count);
    },
  );
}
