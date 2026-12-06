// I-01..03, I-08..09: TOTP QR flow with the real Rust/FRB library. Synthetic data only.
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

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;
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
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:material_ui/material_ui.dart';

import 'support/actions.dart';
import 'support/synthetic_platform.dart';

const vaultB64 = String.fromEnvironment('SYNTHETIC_VAULT_B64');

final singleQr = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAT4AAAE+CAAAAAAxUyPsAAAFPklEQVR42u3d2crr'
  'SAxGUVXT7//K6tuGQ4wG2wmH9V3+g5NsJBRVaTgZNNc/EMAHH3zwEXzwwQcfwQcf'
  'fPARfPDBBx/BBx988MFH8L2tfz/94pQfkR/+Pj88Mz+8Sl7+5Pq/YvQeup+R9XFe'
  '+OAj+J6LvNcRpxI3T+E5//+v04y/f0bS63j66Qn1z8j6OC988BF8T0feei4Z5Sj8'
  'KSLnOtvNcrTdf0bWx3nhgw8+ei7ydqPzdbw7hfPnLMffcxnBYxGLWR/nhQ8+gu+X'
  'I+/16XE3rzzNU+XD+jgvfAQffH9R5O1miPUaqm5l1Cm/w25um6yP88IHH8H3A5F3'
  'lkuewr3tKd8O159zyvXMeVO+zPo4L3zwwUfdIJkP3PPOcskz6gbKwm+fuOFlffDB'
  'Bx98dG/kPaN+2CxkmpXz54jJzfJdmWw9XrM+zgsffPBRPNZVlOWz3xzFx/opcb2H'
  'qDu14/rzsj7OCx98BN9zkbcS42JRq9ytuap8K6hXRM9mZ7E+zgsffATfO9MjK7eo'
  'lbPZ2USsc1Md8nXWnKP+X9bHeeGDDz66t8KqUoGczdy2WxO1n2OZ5WqubhUW6+O8'
  '8MEHH91bYRWLrPCss9RuFXT9TDtH3ytYH+eFDz6CLx6+543CPWyu9xFk+Uy42zt8'
  '18QM1sd54YOP4PtWP293Q99p1l/l4m73NKdUnUU/EevjvPDBBx+901U0y3y723ij'
  'MAW6njvHKOayPs4LH3wE3/u1zTk6i57dxp7R7r/rvQmV0+zN3TTr47zwwQcfxQO1'
  'zXfNwehmx7M+4tOsvJrdL7M+zgsffPDRc/e8Z9Hx2t1WkItt9ae8nSHWnbysj/PC'
  'Bx98FI/tKqrEr9Ps3s3FdqQzOsE+o00NrI/zwgcfwfd+hdVmnuRsD29lP2/lJrq7'
  'z9c9L+eFDz6C77uRt7uhYHbC3H3+9f3sp+hZ3+drhhXnhQ8+gu83T5uzmWle3+TO'
  'eni78b3y/lkf54UPPoIvvjo9ctbrWp+zUd/SW6+UPqNvBfbzcl744CP4fuG0uRvL'
  'cl3zXM+4z6jKK27a1MD6OC988MFHT+/nzfJevyzH8Xo37r4L6dPGXtbHeeGDj+CL'
  'n5zbHDedEtfPnHORBcciq9XPy3nhg4/ge/+eN5vbb2ezL6K5S/cszsa7E7FYH+eF'
  'Dz6C71s57129Rd1JU/sn1zcZdb85sD7OCx988FE8tqtoUxmVzdg3q0O+fvVsVlUd'
  '1sd54YOP4PtqP+++Mqpysp2j+9breRqzDNcMK84LH3wEX3z1njcXE4/PaP5kd4dv'
  'LvY4xKg3ivVxXvjgg4+eyHnrXTlnsck3P0xRztEmhe52hmR9nBc++Ai+H+jnnW1A'
  'qHcP5eLVszy3uZLVdrNm1sd54YMPPooHapu79cax6PPNQh56FnObN5sdnDZzXvjg'
  'I/jevOeN0e3qpsdnsyUhF/XV5jZzXvjgI/h+c4ZVNzuuz+WIUYVzd9ZHjmrAWB/n'
  'hQ8+gi8eu+ed7SSK8vbAyk/OovapWy02e0XWx3nhgw8+em5XUTfTvD7jrXTgdqdk'
  'xGKSc6iw4rzwwUfw/eQMq/ppcL1uudKdFM2t95vn6+flvPDBR/B9N/LGoiqp0vUz'
  'u/ONUYevXUWcFz6CD76/I/JWZjDmKGPt3sBWJljm4vmsj/PCBx989HTkzUUVU+XM'
  'ORdzHWc1zLNbYNbHeeGDj+B7f3pkjCZAznqFNtsDYzS1svs3rI/zwgcffBRf6udl'
  'fQQffPDBR/DBBx98BB988MFH8MEHH3zwEXzwwQcfwfeK/gNyKditeXi2VgAAAABJ'
  'RU5ErkJggg==',
);

final doubleQr = base64Decode(
  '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'
  'AABJRU5ErkJggg==',
);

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
    await RustLib.init(
      externalLibrary: ExternalLibrary.process(iKnowHowToUseIt: true),
    );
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
