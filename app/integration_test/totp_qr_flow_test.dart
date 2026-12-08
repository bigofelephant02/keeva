// I-01..03, I-08: TOTP QR flow with the real Rust/FRB library. Synthetic data only.
//
// I-09 boundary. This file does not cover these parts:
// - The real JS/WASM to Rust Noise_XX flow is tested in
//   extensions/chrome/test/interop/core.rs (make test-extension) and
//   crates/keelune_core/tests/flow/web_totp_bind.rs (29 flow tests).
// - The Flutter bind confirmation is tested in
//   test/workspace_web_totp_bind_test.dart.
// - Real macOS IPC, Chrome and the main window belong to manual acceptance M-07.
//
// Run with make test-ui. The QR PNG files were made outside the product code.
// QR 1: otpauth://totp/Synthetic:demo%40synthetic.example?secret=JBSWY3DPEHPK3PXP&issuer=Synthetic&digits=6&period=30
// QR 2: two QR codes side by side. The test expects the multiple-QR error.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/main.dart';
import 'package:keelune/src/rust/api/access.dart' as access;
import 'package:keelune/src/rust/api/autofill.dart';
import 'package:keelune/src/rust/api/session.dart'
    as session_api
    show ReplyView, lock;
import 'package:keelune/src/rust/api/workspace.dart';
import 'package:keelune/src/rust/api/workspace_save.dart';
import 'package:material_ui/material_ui.dart';

import 'support/actions.dart';
import 'support/qr_fixtures.dart';
import 'support/synthetic_platform.dart';

const vaultB64 = String.fromEnvironment('SYNTHETIC_VAULT_B64');

const _secret = 'JBSWY3DPEHPK3PXP';

// --- Expected code: RFC 6238 with HMAC-SHA1, independent of the product. ---

Uint8List _base32(String text) {
  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  var bits = 0, value = 0;
  final out = <int>[];
  for (final c in text.split('')) {
    value = (value << 5) | alphabet.indexOf(c);
    bits += 5;
    if (bits >= 8) {
      out.add((value >> (bits - 8)) & 0xff);
      bits -= 8;
    }
  }
  return Uint8List.fromList(out);
}

int _rotl(int x, int n) => ((x << n) | (x >> (32 - n))) & 0xffffffff;

List<int> _sha1(List<int> data) {
  final bitLen = data.length * 8;
  final padded = [...data, 0x80];
  while (padded.length % 64 != 56) {
    padded.add(0);
  }
  for (var i = 7; i >= 0; i--) {
    padded.add((bitLen >> (i * 8)) & 0xff);
  }
  var h0 = 0x67452301, h1 = 0xEFCDAB89, h2 = 0x98BADCFE;
  var h3 = 0x10325476, h4 = 0xC3D2E1F0;
  for (var off = 0; off < padded.length; off += 64) {
    final w = List<int>.filled(80, 0);
    for (var i = 0; i < 16; i++) {
      w[i] =
          (padded[off + i * 4] << 24) |
          (padded[off + i * 4 + 1] << 16) |
          (padded[off + i * 4 + 2] << 8) |
          padded[off + i * 4 + 3];
    }
    for (var i = 16; i < 80; i++) {
      w[i] = _rotl(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1);
    }
    var a = h0, b = h1, c = h2, d = h3, e = h4;
    for (var i = 0; i < 80; i++) {
      int f, k;
      if (i < 20) {
        f = (b & c) | ((~b & 0xffffffff) & d);
        k = 0x5A827999;
      } else if (i < 40) {
        f = b ^ c ^ d;
        k = 0x6ED9EBA1;
      } else if (i < 60) {
        f = (b & c) | (b & d) | (c & d);
        k = 0x8F1BBCDC;
      } else {
        f = b ^ c ^ d;
        k = 0xCA62C1D6;
      }
      final temp = (_rotl(a, 5) + f + e + k + w[i]) & 0xffffffff;
      e = d;
      d = c;
      c = _rotl(b, 30);
      b = a;
      a = temp;
    }
    h0 = (h0 + a) & 0xffffffff;
    h1 = (h1 + b) & 0xffffffff;
    h2 = (h2 + c) & 0xffffffff;
    h3 = (h3 + d) & 0xffffffff;
    h4 = (h4 + e) & 0xffffffff;
  }
  return [
    for (final h in [h0, h1, h2, h3, h4])
      for (var i = 3; i >= 0; i--) (h >> (i * 8)) & 0xff,
  ];
}

List<int> _hmacSha1(List<int> key, List<int> msg) {
  var k = key.length > 64 ? _sha1(key) : key;
  k = [...k, ...List<int>.filled(64 - k.length, 0)];
  final inner = _sha1([for (final b in k) b ^ 0x36, ...msg]);
  return _sha1([for (final b in k) b ^ 0x5c, ...inner]);
}

String _code(int counter) {
  final msg = [for (var i = 7; i >= 0; i--) (counter >> (i * 8)) & 0xff];
  final h = _hmacSha1(_base32(_secret), msg);
  final o = h[19] & 0xf;
  final bin =
      ((h[o] & 0x7f) << 24) | (h[o + 1] << 16) | (h[o + 2] << 8) | h[o + 3];
  return (bin % 1000000).toString().padLeft(6, '0');
}

/// Codes valid between two instants. This covers a period boundary
/// that falls between the read and the check.
Set<String> _expected(DateTime from, DateTime to) => {
  for (
    var c = from.millisecondsSinceEpoch ~/ 30000;
    c <= to.millisecondsSinceEpoch ~/ 30000;
    c++
  )
    _code(c),
};

String _digits(String text) => text.replaceAll(RegExp(r'\s'), '');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    expect(vaultB64, isNotEmpty, reason: '用 make test-ui 运行');
    await initTestRustLib();
  });

  late Directory dir;
  late File file;
  late SyntheticPlatform platform;
  late EffectHost host;

  Future<void> unlock(WidgetTester t) async {
    await typePassword(t, syntheticPassword);
    await t.tap(find.byKey(const Key('unlock')));
    await settle(t);
    expect(access.accessView().phase, access.AccessPhase.unlocked);
  }

  Future<void> start(WidgetTester t) async {
    WidgetController.hitTestWarningShouldBeFatal = true;
    dir = await Directory.systemTemp.createTemp('keelune-totp-qr-');
    addTearDown(() => dir.delete(recursive: true));
    file = File('${dir.path}/fixture.kdbx');
    await file.writeAsBytes(base64Decode(vaultB64));
    platform = SyntheticPlatform([file]);
    host = EffectHost(platform);
    await host.run(access.startAccess(appDataDir: dir.path));
    addTearDown(host.dispose);
    await t.pumpWidget(KeeluneApp(host: host, platform: platform));
    await settle(t);
    await t.tap(find.byKey(const Key('open')));
    await settle(t);
    await t.tap(find.byKey(const Key('open-local-file')));
    await settle(t);
    await unlock(t);
  }

  Future<void> selectEntry(WidgetTester t, String title) async {
    final all = find.byKey(const Key('group-all'));
    await t.ensureVisible(all);
    await t.tap(all);
    await settle(t);
    final entry = find.text(title);
    await t.ensureVisible(entry);
    await t.tap(entry);
    await settle(t);
  }

  Future<void> tapKey(WidgetTester t, String key) async {
    final f = find.byKey(Key(key));
    await t.ensureVisible(f);
    await t.tap(f);
    await settle(t);
  }

  Future<void> openTotpSetup(WidgetTester t) async {
    await tapKey(t, 'workspace-edit-entry');
    await tapKey(t, 'workspace-draft-totp');
    expect(find.byKey(const Key('workspace-totp-paste')), findsOneWidget);
  }

  void expectPreview(WidgetTester t) {
    final preview = find.byKey(const Key('workspace-totp-preview'));
    expect(preview, findsOneWidget);
    expect(
      find.descendant(of: preview, matching: find.text('Synthetic')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: preview,
        matching: find.text('demo@synthetic.example'),
      ),
      findsOneWidget,
    );
  }

  Future<void> expectPreviewCode(WidgetTester t) async {
    final before = DateTime.now();
    final shown = _digits(
      t.widget<Text>(find.byKey(const Key('workspace-totp-code'))).data ?? '',
    );
    final after = DateTime.now();
    final matched = _expected(before, after).contains(shown);
    expect(matched, isTrue, reason: '预览验证码不在期望窗口内');
  }

  Future<void> reopen(WidgetTester t) async {
    await t.runAsync(() => host.run(session_api.lock()));
    await settle(t);
    expect(find.byKey(const Key('unlock')), findsOneWidget);
    await unlock(t);
  }

  testWidgets('I-01..03, I-08 真实桥接：二维码采集保存、锁定撤销与新增 FRB 接口', (t) async {
    // One Core lifecycle serves this complete flow. startAccess is one-shot.
    await start(t);

    // I-08: exercise new synchronous codecs and the typed expired-bind result.
    final session = workspaceStart().session;
    expect(autofillWebTotpBindView(), isNull);
    expect(
      autofillCancelWebTotpBind(bindId: 'absent'),
      isA<session_api.ReplyView>(),
    );
    expect(
      autofillDismissWebTotpBind(bindId: 'absent'),
      isA<session_api.ReplyView>(),
    );
    expect(
      () => workspaceRetryWebTotpReadback(session: session, bindId: 'absent'),
      throwsA(DraftSaveIssueView.expired),
    );

    // I-01: the nested entry has no otp field and has a protected password.
    // Synthetic mail deliberately has an unrecognized otp; leave it untouched.
    await selectEntry(t, '同步服务');
    platform.clipboardImage = singleQr;
    await openTotpSetup(t);
    await tapKey(t, 'workspace-totp-paste');
    expect(platform.clipboardImageReads, 1);
    expectPreview(t);
    await expectPreviewCode(t);
    await tapKey(t, 'workspace-totp-confirm');
    expect(find.text('已设置'), findsOneWidget);
    await tapKey(t, 'workspace-draft-save');

    await reopen(t);
    await selectEntry(t, '同步服务');
    final before = DateTime.now();
    final shown = find.byWidgetPredicate(
      (w) =>
          w is Text &&
          RegExp(r'^\d{3}\s?\d{3}$').hasMatch(w.data ?? '') &&
          _expected(before, DateTime.now()).contains(_digits(w.data!)),
    );
    final shownOnce = shown.evaluate().length == 1;
    expect(shownOnce, isTrue, reason: '详情页应恰好显示一个有效验证码');
    await tapKey(t, 'workspace-copy-totp');
    final copied = platform.clipboard;
    final copiedMatched =
        copied != null && _expected(before, DateTime.now()).contains(copied);
    expect(copiedMatched, isTrue, reason: '剪贴板内容不是期望的验证码');
    await tapKey(t, 'reveal-Password');
    final sentinelShown =
        find.text('synthetic-nested-only').evaluate().length == 1;
    expect(sentinelShown, isTrue, reason: '密码字段应保持不变');

    // I-02: screen input uses the same decoder and preserves the draft on multi-QR failure.
    await selectEntry(t, 'Synthetic VPN');
    platform.screenImage = singleQr;
    await openTotpSetup(t);
    await tapKey(t, 'workspace-totp-screen');
    expect(platform.screenImageReads, 1);
    expectPreview(t);
    await expectPreviewCode(t);
    await tapKey(t, 'workspace-totp-confirm');
    expect(find.text('已设置'), findsOneWidget);
    platform.screenImage = doubleQr;
    await tapKey(t, 'workspace-draft-totp');
    await tapKey(t, 'workspace-totp-screen');
    expect(platform.screenImageReads, 2);
    expect(find.text('不支持多个二维码。'), findsOneWidget);
    expect(find.byKey(const Key('workspace-totp-preview')), findsNothing);
    await tapKey(t, 'workspace-totp-close');
    expect(find.text('已设置'), findsOneWidget);
    // Lock discards the unsaved draft. The saved VPN entry still has no TOTP.
    await reopen(t);
    await selectEntry(t, 'Synthetic VPN');
    expect(find.byKey(const Key('workspace-copy-totp')), findsNothing);

    // I-03: observe entry into the actual platform read before locking Core.
    platform.clipboardImage = singleQr;
    final entered = Completer<void>();
    final finished = Completer<void>();
    final gate = Completer<void>();
    platform.onImageReadEntered = entered;
    platform.onImageReadFinished = finished;
    platform.beforeNextImageRead = gate;
    await openTotpSetup(t);
    await t.tap(find.byKey(const Key('workspace-totp-paste')));
    await t.pump();
    await t.runAsync(() => entered.future);
    await t.runAsync(() => host.run(session_api.lock()));
    await settle(t);
    gate.complete();
    await t.runAsync(() => finished.future);
    await t.runAsync(host.drain);
    await settle(t);
    expect(access.accessView().phase, isNot(access.AccessPhase.unlocked));
    expect(find.byKey(const Key('workspace-totp-preview')), findsNothing);
    await unlock(t);
    await selectEntry(t, 'Synthetic VPN');
    expect(find.byKey(const Key('workspace-copy-totp')), findsNothing);
  });
}
