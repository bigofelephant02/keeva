import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/platform/platform_channel.dart';
import 'package:keelune/src/rust/api/session.dart';
import 'package:keelune/src/rust/api/workspace_save.dart';
import 'package:keelune/src/rust/frb_generated.dart';

import 'support/access_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final api = _SaveFixture();
  RustLib.initMock(api: api);
  const channel = MethodChannel('keelune/platform');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late _PublicationPlatform platform;
  late EffectHost host;
  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    api.receipts.clear();
    api.claimed = true;
    api.bytes = null;
    api.completedRecovery = false;
    platform = _PublicationPlatform();
    host = EffectHost(platform, observeSystemEvents: false);
  });
  tearDown(() {
    host.dispose();
    messenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  DraftSaveEffectView publication() => DraftSaveEffectView(
    kind: DraftSaveEffectKindView.publishIfUnchanged,
    token: BigInt.from(41),
    reference: 'original-grant',
    expected: FileVersionView(
      identityScope: 'synthetic-volume',
      identityValue: 'original-file',
      digest: Uint8List(32),
    ),
    prepared: const PreparedFileView(
      locationReference: 'target-location',
      reference: 'candidate-grant',
      identityScope: 'synthetic-volume',
      identityValue: 'candidate-file',
    ),
    preparedDigest: Uint8List(32)..first = 1,
  );

  Future<void> execute() async {
    await host.runDraftSave(
      Future.value(
        DraftSaveReplyView(effects: [publication()], events: const []),
      ),
    );
  }

  test('保留实际返回的发布目标引用与 Rust 请求号', () async {
    await execute();
    final receipt = api.receipts.single;
    expect(receipt.kind, DraftSaveOutcomeKindView.published);
    expect(receipt.reference, 'published-target-grant');
    expect(receipt.token, BigInt.from(41));
    expect(platform.targets.single, ('original-grant', 'candidate-grant'));
  });

  test('发布通道丢失时交回未知结果，交回空目标引用', () async {
    platform.dropReply = true;
    await execute();
    final receipt = api.receipts.single;
    expect(receipt.kind, DraftSaveOutcomeKindView.unknown);
    expect(receipt.reference, isNull);
  });

  test('Rust 撤销授权后，宿主交回跳过回执', () async {
    api.claimed = false;
    await execute();
    expect(platform.targets, isEmpty);
    expect(api.receipts.single.kind, DraftSaveOutcomeKindView.skipped);
  });

  test('解锁回复驱动同一次文件发布，已核对的解锁只转发一次', () async {
    api.completedRecovery = true;
    final received = <EventKind>[];
    final subscription = host.events.listen(
      (event) => received.add(event.kind),
    );
    addTearDown(subscription.cancel);
    await host.run(
      ReplyView(
        changed: true,
        events: const [],
        effects: [
          EffectView(
            kind: EffectKind.continueSave,
            reference: '',
            owner: '',
            bytes: Uint8List(0),
            account: '',
            policy: '',
            token: BigInt.zero,
            atMs: BigInt.zero,
            saveEffect: publication(),
          ),
        ],
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(received, [EventKind.unlocked]);
    expect(platform.targets, [('original-grant', 'candidate-grant')]);
    expect(api.receipts.single.token, BigInt.from(41));
  });

  Future<DraftSaveOutcomeView> stageEffect(
    DraftSaveEffectView effect,
    Future<Object?> Function(MethodCall call) onNative,
  ) async {
    messenger.setMockMethodCallHandler(channel, onNative);
    final nativeHost = EffectHost(
      const PlatformChannel(),
      observeSystemEvents: false,
    );
    addTearDown(nativeHost.dispose);
    await nativeHost.runDraftSave(
      Future.value(DraftSaveReplyView(effects: [effect], events: const [])),
    );
    return api.receipts.single;
  }

  const slot = DraftSaveSlotView(
    reference: 'opaque-slot',
    locationReference: 'opaque-target-location',
  );
  const slotArguments = {
    'reference': 'opaque-slot',
    'locationReference': 'opaque-target-location',
  };
  const preparedArguments = {
    'reference': 'opaque-reported-file',
    'locationReference': 'opaque-reported-location',
    'identityScope': 'synthetic-volume',
    'identityValue': 'staged-file',
  };
  const prepared = PreparedFileView(
    reference: 'opaque-reported-file',
    locationReference: 'opaque-reported-location',
    identityScope: 'synthetic-volume',
    identityValue: 'staged-file',
  );

  test('规划暂存回传原始目标位置、暂存槽和请求号', () async {
    final token = BigInt.parse('18446744073709551614');
    final receipt = await stageEffect(
      DraftSaveEffectView(
        token: token,
        kind: DraftSaveEffectKindView.planSiblingStage,
        reference: 'opaque-target',
        operationId: '734fe16b-30cb-4047-baf6-4f54141d35bc',
      ),
      (call) async {
        expect(call.method, 'planSiblingStage');
        expect(call.arguments, {
          'reference': 'opaque-target',
          'operationId': '734fe16b-30cb-4047-baf6-4f54141d35bc',
        });
        return slotArguments;
      },
    );
    expect(receipt.kind, DraftSaveOutcomeKindView.stagePlanned);
    expect(receipt.token, token);
    expect(receipt.slot, slot);
    expect(receipt.error, isNull);
  });

  test('写入预选槽并转发平台核对结果，宿主清理临时字节', () async {
    final token = BigInt.from(53);
    final bytes = Uint8List.fromList([17, 32, 51]);
    api.bytes = bytes;
    final receipt = await stageEffect(
      DraftSaveEffectView(
        token: token,
        kind: DraftSaveEffectKindView.stageSiblingFile,
        reference: 'opaque-slot',
      ),
      (call) async {
        expect(call.method, 'stageSiblingFile');
        expect(call.arguments, {
          'reference': 'opaque-slot',
          'bytes': Uint8List.fromList([17, 32, 51]),
        });
        return preparedArguments;
      },
    );
    expect(receipt.kind, DraftSaveOutcomeKindView.fileStaged);
    expect(receipt.token, token);
    expect(receipt.prepared, prepared);
    expect(bytes, Uint8List(3));
  });

  for (final (state, response, observed, error) in [
    ('原样回传文件身份', preparedArguments, prepared, null),
    ('原样回传确认不存在', null, null, null),
    ('不完整回执返回错误', slotArguments, null, FileErrorView.io),
    ('丢失平台回复返回错误', 'connectionLost', null, FileErrorView.io),
  ]) {
    test('检查暂存槽时$state', () async {
      final token = BigInt.from(54);
      final receipt = await stageEffect(
        DraftSaveEffectView(
          token: token,
          kind: DraftSaveEffectKindView.inspectSiblingStage,
          reference: '',
          slot: slot,
        ),
        (call) async {
          expect(call.method, 'inspectSiblingStage');
          expect(call.arguments, slotArguments);
          if (response is String) throw PlatformException(code: response);
          return response;
        },
      );
      expect(receipt.kind, DraftSaveOutcomeKindView.stageInspected);
      expect(receipt.token, token);
      expect(receipt.prepared, observed);
      expect(receipt.error, error);
    });
  }

  for (final (state, claimed, code, kind, error) in [
    ('确认清理', true, null, DraftSaveOutcomeKindView.stageDiscarded, null),
    (
      '平台不支持',
      true,
      'unsupported',
      DraftSaveOutcomeKindView.stageDiscarded,
      FileErrorView.unsupported,
    ),
    ('请求已撤销', false, null, DraftSaveOutcomeKindView.skipped, null),
  ]) {
    test('$state时原样送回清理回执', () async {
      api.claimed = claimed;
      final token = BigInt.from(55);
      final receipt = await stageEffect(
        DraftSaveEffectView(
          token: token,
          kind: DraftSaveEffectKindView.discardSiblingStage,
          reference: '',
          slot: slot,
        ),
        (call) async {
          if (!claimed) fail('Rust 撤销后不能调用平台清理');
          expect(call.method, 'discardSiblingStage');
          expect(call.arguments, slotArguments);
          if (code case final code?) throw PlatformException(code: code);
          return null;
        },
      );
      expect(receipt.kind, kind);
      expect(receipt.token, token);
      expect(receipt.error, error);
    });
  }
}

class _SaveFixture extends AccessFixture {
  bool claimed = true;
  bool completedRecovery = false;
  Uint8List? bytes;
  final receipts = <DraftSaveOutcomeView>[];

  @override
  DraftSaveClaimView? crateApiWorkspaceSaveClaimDraftSaveEffect({
    required BigInt token,
  }) => claimed ? DraftSaveClaimView(bytes: bytes) : null;

  @override
  Future<DraftSaveReplyView> crateApiWorkspaceSaveReportDraftSaveEffect({
    required DraftSaveOutcomeView outcome,
  }) async {
    receipts.add(outcome);
    if (completedRecovery) {
      return const DraftSaveReplyView(
        effects: [],
        events: [
          DraftSaveEventView(
            kind: DraftSaveEventKindView.recoveryCompleted,
            access: ReplyView(
              changed: true,
              effects: [],
              events: [EventView(kind: EventKind.unlocked)],
            ),
          ),
        ],
      );
    }
    return const DraftSaveReplyView(effects: [], events: []);
  }
}

class _PublicationPlatform extends PlatformChannel {
  bool dropReply = false;
  final targets = <(String, String)>[];

  @override
  Future<({FilePublicationStatus status, String? error, String? reference})>
  publishFileIfUnchanged(
    String reference, {
    required String prepared,
    required String identityScope,
    required String identityValue,
    required Uint8List digest,
    required Uint8List preparedDigest,
  }) async {
    targets.add((reference, prepared));
    if (dropReply) throw PlatformException(code: 'connectionLost');
    return (
      status: FilePublicationStatus.published,
      reference: 'published-target-grant',
      error: null,
    );
  }
}
