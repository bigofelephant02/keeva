import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/pages/access_feedback.dart';
import 'package:keelune/pages/password_generator.dart';
import 'package:keelune/platform/platform_channel.dart';
import 'package:keelune/src/rust/api/access.dart';
import 'package:keelune/src/rust/api/session_views.dart';
import 'package:keelune/src/rust/api/vault.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/theme/theme.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import 'support/generator_fixture.dart';

class _GeneratorCopyApi extends GeneratorFixture {
  ReplyView Function()? nextCopyReply;

  @override
  void resetGenerator() {
    super.resetGenerator();
    nextCopyReply = null;
  }

  @override
  bool crateApiSessionClaimEffect({required BigInt token}) => true;

  @override
  Future<ReplyView> crateApiSessionReportEffect({
    required OutcomeInput outcome,
    required BigInt nowMs,
  }) async => const ReplyView(changed: false, effects: [], events: []);

  @override
  ReplyView crateApiGeneratorGeneratorCopy({
    String? session,
    required BigInt id,
  }) {
    final base = super.crateApiGeneratorGeneratorCopy(session: session, id: id);
    return nextCopyReply?.call() ?? base;
  }
}

class _StubPlatform extends PlatformChannel {
  Future<String> Function()? onClipboardWrite;

  @override
  Stream<void> stateChanges() => const Stream.empty();

  @override
  Future<void> notifyStateChanged() async {}

  @override
  Future<String> clipboardWrite(String text, {required bool concealed}) =>
      onClipboardWrite?.call() ?? Future.value('owner-1');
}

void main() {
  final api = _GeneratorCopyApi();
  RustLib.initMock(api: api);

  setUp(api.resetGenerator);

  group('biometricName and access feedback mappings', () {
    test('maps Face ID to 人脸识别 on Android and Face ID on other platforms', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      expect(biometricName(BiometricMethod.faceId), '人脸识别');
      expect(quickUnlockActionLabel(BiometricMethod.faceId), '使用人脸识别解锁');
      expect(quickUnlockSwitchTitle(BiometricMethod.faceId), '使用人脸识别');
      expect(
        quickUnlockUnavailableNotice(BiometricMethod.faceId),
        '此设备不能使用人脸识别。',
      );

      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      expect(biometricName(BiometricMethod.faceId), 'Face ID');
      expect(quickUnlockActionLabel(BiometricMethod.faceId), '使用 Face ID 解锁');
      expect(quickUnlockSwitchTitle(BiometricMethod.faceId), '使用 Face ID');
      expect(
        quickUnlockUnavailableNotice(BiometricMethod.faceId),
        '此设备不能使用 Face ID。',
      );
    });

    test(
      'maps quickUnlockEnableNotice error semantics including cancelled null',
      () {
        expect(
          quickUnlockEnableNotice(
            QuickUnlockErrorView.cancelled,
            BiometricMethod.touchId,
          ),
          isNull,
        );
        expect(
          quickUnlockEnableNotice(
            QuickUnlockErrorView.busy,
            BiometricMethod.touchId,
          ),
          '正在更新快速解锁，请稍候。',
        );
        expect(
          quickUnlockEnableNotice(
            QuickUnlockErrorView.invalidated,
            BiometricMethod.touchId,
          ),
          '快速解锁已失效，请重新开启。',
        );
        expect(
          quickUnlockEnableNotice(
            QuickUnlockErrorView.notAvailable,
            BiometricMethod.touchId,
          ),
          '请先用主密码解锁。',
        );
        expect(
          quickUnlockEnableNotice(
            QuickUnlockErrorView.failed,
            BiometricMethod.touchId,
          ),
          '未能开启快速解锁。',
        );
        expect(
          quickUnlockEnableNotice(
            QuickUnlockErrorView.unavailable,
            BiometricMethod.touchId,
          ),
          '此设备不能使用 Touch ID。',
        );
      },
    );

    test('maps unreadable unavailableCopy hint', () {
      expect(
        unavailableCopy(UnavailableReasonView.unreadable).description,
        '请检查文件位置或连接状态。',
      );
      expect(unavailableCopy(null).description, '请检查文件位置或连接状态。');
    });
  });

  group('PasswordGeneratorPanel clipboard copy failure fallbacks', () {
    Widget wrapPanel(EffectHost host) => MaterialApp(
      theme: keeluneTheme(brightness: Brightness.light),
      home: Scaffold(
        body: PasswordGeneratorPanel.standalone(
          host: host,
          compact: false,
          onClose: () {},
        ),
      ),
    );

    testWidgets(
      'shows 复制失败 when ClipboardCopied is missing or copy throws unexpectedly',
      (t) async {
        final host = EffectHost(_StubPlatform(), observeSystemEvents: false);
        addTearDown(host.dispose);
        await t.pumpWidget(wrapPanel(host));
        await t.pumpAndSettle();

        api.nextCopyReply = () =>
            const ReplyView(changed: false, effects: [], events: []);
        await t.tap(find.byKey(const Key('generator-copy')));
        await t.pumpAndSettle();
        expect(find.text('复制失败'), findsOneWidget);
        expect(find.text('已复制'), findsNothing);
        expect(
          t
              .widget<KIconAction>(find.byKey(const Key('generator-copy')))
              .onPressed,
          isNotNull,
        );

        api.nextCopyReply = () =>
            throw StateError('unexpected clipboard failure');
        await t.tap(find.byKey(const Key('generator-copy')));
        await t.pumpAndSettle();
        expect(find.text('复制失败'), findsOneWidget);
        expect(find.text('已复制'), findsNothing);
        expect(
          t
              .widget<KIconAction>(find.byKey(const Key('generator-copy')))
              .onPressed,
          isNotNull,
        );
      },
    );

    testWidgets(
      'preserves stale candidate guard when copy completes or fails after regenerate',
      (t) async {
        final platform = _StubPlatform();
        final completer = Completer<String>();
        platform.onClipboardWrite = () => completer.future;
        final host = EffectHost(platform, observeSystemEvents: false);
        addTearDown(host.dispose);
        await t.pumpWidget(wrapPanel(host));
        await t.pumpAndSettle();

        api.nextCopyReply = () => ReplyView(
          changed: false,
          effects: [
            EffectView.clipboardWrite(
              token: BigInt.one,
              text: 'synthetic',
              concealed: true,
            ),
          ],
          events: const [],
        );
        await t.tap(find.byKey(const Key('generator-copy')));
        await t.pump();
        await t.tap(find.byKey(const Key('generator-regenerate')));
        await t.pump();
        completer.completeError(StateError('late failure'));
        await t.pumpAndSettle();
        expect(find.text('复制失败'), findsNothing);
        expect(find.text('已复制'), findsNothing);
      },
    );
  });
}
