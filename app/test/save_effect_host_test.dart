import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/platform/platform_channel.dart';
import 'package:keelune/src/rust/api/workspace_save.dart';
import 'package:keelune/src/rust/frb_generated.dart';

import 'support/access_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final api = _SaveFixture();
  RustLib.initMock(api: api);
  late _PublicationPlatform platform;
  late EffectHost host;
  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    api.receipts.clear();
    api.claimed = true;
    platform = _PublicationPlatform();
    host = EffectHost(platform, observeSystemEvents: false);
  });
  tearDown(() {
    host.dispose();
    debugDefaultTargetPlatformOverride = null;
  });

  Future<void> execute() async {
    await host.runDraftSave(
      Future.value(
        DraftSaveReplyView(
          effects: [
            DraftSaveEffectView(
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
            ),
          ],
          events: const [],
        ),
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
}

class _SaveFixture extends AccessFixture {
  bool claimed = true;
  final receipts = <DraftSaveOutcomeView>[];

  @override
  DraftSaveClaimView? crateApiWorkspaceSaveClaimDraftSaveEffect({
    required BigInt token,
  }) => claimed ? const DraftSaveClaimView() : null;

  @override
  Future<DraftSaveReplyView> crateApiWorkspaceSaveReportDraftSaveEffect({
    required DraftSaveOutcomeView outcome,
  }) async {
    receipts.add(outcome);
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
