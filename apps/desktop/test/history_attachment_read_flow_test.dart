import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'editing_test.dart' show prepare;
import 'history_restore_save_test.dart'
    show HistoryCore, openHistory, confirmRestore, nativeEvent;
import 'history_delete_save_test.dart' show confirmDelete;
import 'flutter_test_config.dart' show syntheticRustApi;

class ReadFlowCore extends HistoryCore {
  final requests = <Map>[];
  bool failMore = false, longHistoryField = false;
  Completer<Object?>? morePending;
  @override
  Future<Object?> handle(MethodCall call) async {
    if ([
      'syntheticHistoryPage',
      'syntheticHistoryDetail',
      'syntheticHistoryField',
      'syntheticEntryAttachments',
    ].contains(call.method)) {
      requests.add({
        'method': call.method,
        ...Map<String, dynamic>.from(call.arguments as Map),
      });
      if (morePending != null &&
          call.method == 'syntheticEntryAttachments' &&
          (call.arguments as Map)['offset'] == 100)
        return morePending!.future;
      if (longHistoryField && call.method == 'syntheticHistoryField') {
        final raw = await super.handle(call) as String;
        return jsonEncode({
          ...jsonDecode(raw) as Map,
          'value': List.filled(3000, '密').join(),
        });
      }
      if (failMore &&
          call.method == 'syntheticEntryAttachments' &&
          (call.arguments as Map)['offset'] == 100)
        throw PlatformException(code: 'core_13');
    }
    if ([
      'history',
      'historyDetail',
      'historyField',
      'attachments',
    ].contains(call.method))
      throw StateError('Legacy read fallback forbidden');
    return super.handle(call);
  }
}

class LostHistoryAckCore extends HistoryCore {
  bool first = true;
  @override
  Future<Object?> handle(MethodCall call) async {
    final result = await super.handle(call);
    if (call.method == 'save' && first) {
      first = false;
      throw PlatformException(code: 'core_15');
    }
    return result;
  }
}

class InterveningCandidateCore extends HistoryCore {
  bool first = true;
  @override
  Future<Object?> handle(MethodCall call) async {
    if (call.method == 'save') {
      if (first) {
        first = false;
        saves++;
        historyRevision++;
        dirty = true;
        throw PlatformException(code: 'storage');
      }
      // Mirrors Rust's expected-revision admission: an independently accepted
      // candidate cannot be included in a retry for the original history action.
      if (syntheticRustApi.safeSaveExpectedRevisions.last !=
          BigInt.from(historyRevision)) {
        saves++;
        throw PlatformException(code: 'core_10');
      }
    }
    return super.handle(call);
  }
}

void main() {
  testWidgets(
    'read-only history paging keeps raw indices and only explicit refresh rebinds revision',
    (tester) async {
      final core = ReadFlowCore()
        ..readOnly = true
        ..historyTotal = 102;
      await prepare(tester, core);
      await tester.tap(find.byTooltip('更多条目操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('历史记录…'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('下一页历史'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('history-0')), findsOneWidget);
      expect(find.byKey(const Key('history-1')), findsOneWidget);
      await tester.tap(find.byKey(const Key('history-0')));
      await tester.pumpAndSettle();
      expect(core.requests.last['index'], 0);
      expect(core.requests.last['revision'], 0);
      core.historyRevision = 1;
      await tester.tap(find.byTooltip('上一页历史'));
      await tester.pumpAndSettle();
      expect(find.textContaining('刷新历史记录'), findsWidgets);
      expect(core.requests.last['revision'], 0);
      await tester.tap(find.text('重试加载'));
      await tester.pumpAndSettle();
      expect(core.requests.last['revision'], 1);
      expect(core.requests.last['offset'], 0);
      expect(core.authorizations, 0);
    },
  );
  for (final fail in [false, true]) {
    testWidgets(
      'workspace explicit attachment pagination ${fail ? 'failure preserves' : 'appends without replacing'} the existing draft',
      (tester) async {
        final core = ReadFlowCore()..failMore = fail;
        core.attachmentItems.clear();
        core.attachmentItems.addAll([
          for (var i = 0; i < 101; i++)
            {'name': 'synthetic-$i.bin', 'bytes': i},
        ]);
        await prepare(tester, core);
        await tester.tap(find.byKey(const Key('edit-entry-workspace')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('workspace-Title')),
          'Synthetic retained draft',
        );
        final titleController = tester
            .widget<TextField>(find.byKey(const Key('workspace-Title')))
            .controller!;
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.byKey(const Key('workspace-load-more-attachments')),
          500,
          scrollable: find
              .descendant(
                of: find.byKey(const Key('workspace-scroll')),
                matching: find.byType(Scrollable),
              )
              .first,
          maxScrolls: 50,
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const Key('workspace-load-more-attachments')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('workspace-load-more-attachments')),
        );
        await tester.pumpAndSettle();
        expect(core.requests.last['offset'], 100);
        expect(core.requests.last['revision'], 0);
        expect(titleController.text, 'Synthetic retained draft');
        expect(
          find.byKey(const Key('workspace-attachment-synthetic-0.bin')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('workspace-attachment-synthetic-100.bin')),
          fail ? findsNothing : findsOneWidget,
        );
        expect(
          find.byKey(const Key('workspace-load-more-attachments')),
          fail ? findsOneWidget : findsNothing,
        );
        expect(core.fieldEdits, 0);
        expect(core.saves, 0);
      },
    );
  }
  testWidgets(
    'late workspace attachment page after lock cannot repopulate a retired draft',
    (tester) async {
      final core = ReadFlowCore()..morePending = Completer<Object?>();
      core.attachmentItems.clear();
      core.attachmentItems.addAll([
        for (var i = 0; i < 101; i++) {'name': 'synthetic-$i.bin', 'bytes': i},
      ]);
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('edit-entry-workspace')));
      await tester.pumpAndSettle();
      final controller = tester
          .widget<TextField>(find.byKey(const Key('workspace-Title')))
          .controller!;
      await tester.scrollUntilVisible(
        find.byKey(const Key('workspace-load-more-attachments')),
        500,
        scrollable: find
            .descendant(
              of: find.byKey(const Key('workspace-scroll')),
              matching: find.byType(Scrollable),
            )
            .first,
        maxScrolls: 50,
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const Key('workspace-load-more-attachments')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('workspace-load-more-attachments')),
      );
      await tester.pump();
      await nativeEvent(tester, const MethodCall('locked'));
      expect(controller.text, isEmpty);
      core.morePending!.complete(
        jsonEncode({
          'epoch': 1,
          'revision': 0,
          'total': 101,
          'offset': 100,
          'attachments': [
            {'name': 'synthetic-100.bin', 'bytes': 100},
          ],
        }),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('workspace-attachment-synthetic-100.bin')),
        findsNothing,
      );
      expect(core.fieldEdits, 0);
      expect(core.saves, 0);
    },
  );
  testWidgets(
    'an oversized protected history field stays masked with an actionable error',
    (tester) async {
      final core = ReadFlowCore()..longHistoryField = true;
      await prepare(tester, core);
      await openHistory(tester);
      await tester.tap(find.byKey(const Key('history-field-1')));
      await tester.pumpAndSettle();
      expect(find.textContaining('8 KiB'), findsOneWidget);
      expect(find.textContaining('兼容的密码库应用'), findsOneWidget);
      expect(find.text(List.filled(3000, '密').join()), findsNothing);
    },
  );
  for (final deleting in [false, true]) {
    testWidgets(
      'history ${deleting ? 'delete' : 'restore'} save retry cannot absorb a newer candidate',
      (tester) async {
        final core = InterveningCandidateCore();
        final before = syntheticRustApi.safeSaveExpectedRevisions.length;
        await prepare(tester, core);
        await openHistory(tester);
        if (deleting) {
          await confirmDelete(tester);
        } else {
          await confirmRestore(tester);
        }
        expect(core.historyRevision, 2);
        expect(core.dirty, true);
        await tester.tap(find.text('重试保存'));
        await tester.pumpAndSettle();
        expect(syntheticRustApi.safeSaveExpectedRevisions.sublist(before), [
          BigInt.one,
          BigInt.one,
        ]);
        expect(core.mutations, 1);
        expect(core.saves, 2);
        expect(core.dirty, true);
        expect(find.text('修改尚未保存'), findsOneWidget);
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
      },
    );
  }
  for (final deleting in [false, true]) {
    testWidgets(
      'history ${deleting ? 'delete' : 'restore'} retries a lost committed save acknowledgement with the exact receipt',
      (tester) async {
        final core = LostHistoryAckCore();
        final before = syntheticRustApi.safeSaveExpectedRevisions.length;
        await prepare(tester, core);
        await openHistory(tester);
        if (deleting) {
          await confirmDelete(tester);
        } else {
          await confirmRestore(tester);
        }
        expect(core.mutations, 1);
        expect(core.saves, 1);
        expect(core.dirty, false);
        expect(find.textContaining('无法确认是否完成保存'), findsOneWidget);
        expect(find.textContaining('尚未写入原文件'), findsNothing);
        await tester.tap(find.text('重试保存'));
        await tester.pumpAndSettle();
        expect(core.mutations, 1);
        expect(core.saves, 2);
        expect(syntheticRustApi.safeSaveExpectedRevisions.sublist(before), [
          BigInt.one,
          BigInt.one,
        ]);
      },
    );
  }
  testWidgets(
    'history copy is explicit and does not unmask protected content',
    (tester) async {
      final core = ReadFlowCore();
      await prepare(tester, core);
      await openHistory(tester);
      final reads = core.historyReads;
      await tester.tap(find.byKey(const Key('copy-history-field-1')));
      await tester.pumpAndSettle();
      expect(core.historyReads, reads + 1);
      expect(find.text('synthetic old protected value'), findsNothing);
      expect(find.text('已复制历史字段，将自动清除'), findsOneWidget);
    },
  );
}
