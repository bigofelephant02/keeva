import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'editing_test.dart' show SyntheticCore, prepare;
import 'history_restore_save_test.dart' show nativeEvent;
import 'synthetic_macos_host.dart' show sendSyntheticSystemLock;

class FieldFlowCore extends SyntheticCore {
  final reads = <Map>[], copies = <Map>[];
  bool copySucceeds = true, oversized = false;
  Completer<Object?>? pending;
  String? pendingName;
  @override
  Future<Object?> handle(MethodCall call) async {
    if (call.method == 'field' || call.method == 'copyField')
      throw StateError('No legacy field route');
    if (call.method == 'syntheticEntryField') {
      reads.add(Map.from(call.arguments as Map));
      if (pending != null &&
          (pendingName == null ||
              (call.arguments as Map)['field'] == pendingName))
        return pending!.future;
      if (oversized)
        return jsonEncode({
          'epoch': 1,
          'revision': historyRevision,
          'value': List.filled(3000, '密').join(),
        });
    }
    if (call.method == 'copyText') {
      copies.add(Map.from(call.arguments as Map));
      return copySucceeds;
    }
    return super.handle(call);
  }
}

Future<void> prepareField(WidgetTester tester, FieldFlowCore core) async {
  await prepare(tester, core);
}

void fieldTest(String name, Future<void> Function(WidgetTester) body) {
  testWidgets(name, (tester) async {
    final handle = tester.ensureSemantics();
    try {
      await body(tester);
    } finally {
      handle.dispose();
    }
  });
}

void main() {
  fieldTest(
    'a later copy gesture for another field supersedes an earlier delayed read',
    (tester) async {
      final core = FieldFlowCore()
        ..existingCustomField = true
        ..pending = Completer<Object?>()
        ..pendingName = 'Password';
      await prepareField(tester, core);
      await tester.tap(find.bySemanticsLabel('复制密码'));
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('复制Synthetic custom'));
      await tester.pumpAndSettle();
      expect(core.copies.length, 1);
      core.pending!.complete(
        jsonEncode({
          'epoch': 1,
          'revision': 0,
          'value': 'synthetic older password',
        }),
      );
      await tester.pumpAndSettle();
      expect(core.copies.length, 1);
      expect(core.copies.single['text'], 'synthetic-secret');
    },
  );

  fieldTest(
    'copy reads one selected protected field without revealing it and trusts native success',
    (tester) async {
      final core = FieldFlowCore();
      await prepareField(tester, core);
      expect(core.reads, isEmpty);
      await tester.tap(find.bySemanticsLabel('复制密码'));
      await tester.pumpAndSettle();
      expect(core.reads.length, 1);
      expect(core.reads.single['field'], 'Password');
      expect(core.reads.single['revision'], 0);
      final write = core.copies.single;
      expect(write['context'], 'synthetic-clipboard');
      expect(write['text'], 'synthetic-secret');
      expect(
        (write['notAfterUnixSeconds'] as int) -
            (write['notBeforeUnixSeconds'] as int),
        30,
      );
      expect(find.text('synthetic-secret'), findsNothing);
    },
  );
  fieldTest('a rejected native write never reports copied', (tester) async {
    final core = FieldFlowCore()..copySucceeds = false;
    await prepareField(tester, core);
    await tester.tap(find.bySemanticsLabel('复制密码'));
    await tester.pumpAndSettle();
    expect(core.copies.length, 1);
    expect(find.textContaining('已复制，'), findsNothing);
  });
  fieldTest(
    'lock during a field copy read prevents both clipboard write and feedback',
    (tester) async {
      final core = FieldFlowCore()..pending = Completer<Object?>();
      await prepareField(tester, core);
      await tester.tap(find.bySemanticsLabel('复制密码'));
      await tester.pump();
      await sendSyntheticSystemLock();
      await tester.pumpAndSettle();
      core.pending!.complete(
        jsonEncode({
          'epoch': 1,
          'revision': 0,
          'value': 'synthetic late field',
        }),
      );
      await tester.pumpAndSettle();
      expect(core.copies, isEmpty);
      expect(find.textContaining('已复制，'), findsNothing);
    },
  );
  fieldTest(
    'a rotated clipboard context during the read cannot receive the older field',
    (tester) async {
      final core = FieldFlowCore()..pending = Completer<Object?>();
      await prepareField(tester, core);
      await tester.tap(find.bySemanticsLabel('复制密码'));
      await tester.pump();
      await nativeEvent(tester, const MethodCall('clipboardContextChanged'));
      core.pending!.complete(
        jsonEncode({
          'epoch': 1,
          'revision': 0,
          'value': 'synthetic retired copy',
        }),
      );
      await tester.pumpAndSettle();
      expect(core.copies, isEmpty);
      expect(find.textContaining('已复制，'), findsNothing);
    },
  );
  fieldTest('copy does not cancel the independent reveal auto-hide timer', (
    tester,
  ) async {
    final core = FieldFlowCore();
    await prepareField(tester, core);
    await tester.tap(find.bySemanticsLabel('查看密码'));
    await tester.pumpAndSettle();
    expect(find.text('synthetic-secret'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('复制密码'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    expect(find.text('synthetic-secret'), findsNothing);
  });
  fieldTest('oversized field cannot be partially revealed or copied', (
    tester,
  ) async {
    final core = FieldFlowCore()..oversized = true;
    await prepareField(tester, core);
    await tester.tap(find.bySemanticsLabel('查看密码'));
    await tester.pumpAndSettle();
    expect(core.reads.single['field'], 'Password');
    expect(find.textContaining('8 KiB'), findsOneWidget);
    expect(find.textContaining('密密密密'), findsNothing);
    expect(find.bySemanticsLabel('查看密码'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('复制密码'));
    await tester.pumpAndSettle();
    expect(core.reads, hasLength(2));
    expect(core.copies, isEmpty);
    expect(find.textContaining('密密密密'), findsNothing);
  });
}
