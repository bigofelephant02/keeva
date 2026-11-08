import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/main.dart' show coreChannel;

import 'editing_test.dart' show SyntheticCore, prepare;

class TotpCore extends SyntheticCore {
  TotpCore() {
    totpField = true;
  }
  final copies = <Map>[];
  Completer<bool>? queuedClipboard;
  int pasteboardWrites = 0;
  int queries = 0;
  bool expired = false, stale = false;
  Completer<String?>? copyQuery;
  String projection({bool fresh = false}) {
    final sampled =
        clock.now().millisecondsSinceEpoch ~/ 1000 - (expired ? 30 : 0);
    return jsonEncode({
      'epoch': 1,
      'revision': stale ? historyRevision + 1 : historyRevision,
      'code': fresh ? '12345678' : '94287082',
      'digits': 8,
      'period': 30,
      'expires_in': 30 - sampled % 30,
      'sampled_at': sampled,
      'valid_until': sampled + 30 - sampled % 30,
    });
  }

  @override
  Future<Object?> handle(MethodCall call) async {
    if (call.method == 'syntheticQueryEntryTotp') {
      queries++;
      totpReads++;
      if (queries > 1 && copyQuery != null) return copyQuery!.future;
      return projection(fresh: queries > 1);
    }
    if (call.method == 'copyText') {
      copies.add(Map.from(call.arguments as Map));
      final allowed = queuedClipboard == null
          ? true
          : await queuedClipboard!.future;
      if (allowed) pasteboardWrites++;
      return allowed;
    }
    if (call.method == 'totp' || call.method == 'totpValidate')
      throw StateError('Legacy TOTP business route forbidden');
    return super.handle(call);
  }
}

// Test the real aligned deadline rules without depending on wall-clock phase.
void totpTest(String name, Future<void> Function(WidgetTester) body) {
  testWidgets(
    name,
    (tester) => withClock(
      Clock.fixed(DateTime.fromMillisecondsSinceEpoch(1700000000000)),
      () => body(tester),
    ),
  );
}

void main() {
  totpTest(
    'copy rereads the current typed code rather than copying the displayed older period',
    (tester) async {
      final core = TotpCore();
      await prepare(tester, core);
      expect(find.text('94287082'), findsOneWidget);
      await tester.tap(find.byKey(const Key('copy-totp')));
      await tester.pumpAndSettle();
      expect(core.queries, 2);
      expect(core.copies.length, 1);
      expect(core.copies.single['text'], '12345678');
      expect(core.copies.single['context'], 'synthetic-clipboard');
      expect(find.text('已复制验证码，将自动清除'), findsOneWidget);
    },
  );
  totpTest('a queued platform copy rejected at expiry cannot report success', (
    tester,
  ) async {
    final core = TotpCore()..queuedClipboard = Completer<bool>();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('copy-totp')));
    await tester.pump();
    expect(core.copies.length, 1);
    final args = core.copies.single;
    expect(args['notAfterUnixSeconds'], isA<int>());
    expect(
      args['notBeforeUnixSeconds'],
      (args['notAfterUnixSeconds'] as int) - 30,
    );
    core.queuedClipboard!.complete(false);
    await tester.pumpAndSettle();
    expect(core.pasteboardWrites, 0);
    expect(find.text('已复制验证码，将自动清除'), findsNothing);
  });
  totpTest(
    'clipboard context changes revoke a pending fresh-code read',
    (tester) async {
      final core = TotpCore()..copyQuery = Completer<String?>();
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('copy-totp')));
      await tester.pump();
      expect(core.queries, 2);
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
        coreChannel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('clipboardContextChanged'),
        ),
        (_) {},
      );
      await tester.pump();
      core.copyQuery!.complete(core.projection(fresh: true));
      await tester.pumpAndSettle();

      expect(core.copies, isEmpty);
      expect(find.text('已复制验证码，将自动清除'), findsNothing);
      expect(find.byKey(const Key('totp-panel')), findsOneWidget);
    },
  );

  totpTest(
    'lock while a native clipboard write is queued prevents late success feedback',
    (tester) async {
      final core = TotpCore()..queuedClipboard = Completer<bool>();
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('copy-totp')));
      await tester.pump();
      expect(core.copies.length, 1);
      await tester.tap(find.byKey(const Key('lock')));
      await tester.pumpAndSettle();
      core.queuedClipboard!.complete(false);
      await tester.pumpAndSettle();
      expect(core.pasteboardWrites, 0);
      expect(find.text('已复制验证码，将自动清除'), findsNothing);
    },
  );
  totpTest('expired typed reply is never displayed or offered for copying', (
    tester,
  ) async {
    final core = TotpCore()..expired = true;
    await prepare(tester, core);
    expect(find.byKey(const Key('totp-panel')), findsNothing);
    expect(find.text('94287082'), findsNothing);
    expect(core.copies, isEmpty);
  });
  totpTest(
    'a changed entry revision cannot display a code from another projection',
    (tester) async {
      final core = TotpCore()..stale = true;
      await prepare(tester, core);
      expect(find.byKey(const Key('totp-panel')), findsNothing);
      expect(find.text('Synthetic title'), findsWidgets);
    },
  );
  totpTest(
    'locking during a fresh-code read prevents clipboard writes and late feedback',
    (tester) async {
      final core = TotpCore()..copyQuery = Completer<String?>();
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('copy-totp')));
      await tester.pump();
      expect(core.queries, 2);
      expect(core.copies, isEmpty);
      await tester.tap(find.byKey(const Key('lock')));
      await tester.pumpAndSettle();
      core.copyQuery!.complete(core.projection(fresh: true));
      await tester.pumpAndSettle();
      expect(core.copies, isEmpty);
      expect(find.text('已复制验证码，将自动清除'), findsNothing);
      expect(find.byKey(const Key('totp-panel')), findsNothing);
    },
  );
  totpTest('a code that expires during a fresh-code read is not copied', (
    tester,
  ) async {
    final core = TotpCore()..copyQuery = Completer<String?>();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('copy-totp')));
    await tester.pump();
    core.expired = true;
    core.copyQuery!.complete(core.projection(fresh: true));
    core.copyQuery = null;
    await tester.pumpAndSettle();
    expect(core.copies, isEmpty);
    expect(find.text('已复制验证码，将自动清除'), findsNothing);
    expect(find.byKey(const Key('totp-panel')), findsNothing);
  });
  totpTest(
    'a valid fresh reply reaching its exact deadline before UI copy is refused',
    (tester) async {
      var now = DateTime.fromMillisecondsSinceEpoch(1700000000000);
      await withClock(Clock(() => now), () async {
        final core = TotpCore()..copyQuery = Completer<String?>();
        await prepare(tester, core);
        await tester.tap(find.byKey(const Key('copy-totp')));
        await tester.pump();
        expect(core.queries, 2);
        final pendingReply = core.projection(fresh: true);
        final deadline =
            (jsonDecode(pendingReply) as Map)['valid_until'] as int;
        now = DateTime.fromMillisecondsSinceEpoch(deadline * 1000);
        core.copyQuery!.complete(pendingReply);
        core.copyQuery = null;
        await tester.pumpAndSettle();
        // Expiry refreshes the display for the next period without copying it.
        expect(core.queries, 3);
        expect(core.copies, isEmpty);
        expect(find.text('已复制验证码，将自动清除'), findsNothing);
      });
    },
  );
}
