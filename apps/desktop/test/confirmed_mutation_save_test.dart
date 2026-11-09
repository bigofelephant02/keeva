import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'credential_save_test.dart' show nativeEvent;
import 'editing_test.dart' show SyntheticCore, openEntryAction, prepare;

void main() {
  testWidgets(
    'move save failure freezes destination and retries without another move',
    (tester) async {
      final core = SyntheticCore()..failSave = true;
      core.groupItems.add({
        'id': 'target',
        'parent': 'root',
        'name': 'Target',
        'depth': 1,
        'entries': 0,
      });
      await prepare(tester, core);
      await openEntryAction(tester, '移动到…');
      await tester.tap(find.byKey(const ValueKey('move-target-target')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('apply-move')));
      await tester.pumpAndSettle();
      expect(core.mutations, 1);
      expect(core.saves, 1);
      expect(find.text('重试保存'), findsOneWidget);
      expect(
        tester
            .widget<ListTile>(find.byKey(const ValueKey('move-target-target')))
            .onTap,
        isNull,
      );
      core.failSave = false;
      await tester.tap(find.byKey(const Key('apply-move')));
      await tester.pumpAndSettle();
      expect(core.mutations, 1);
      expect(core.saves, 2);
      expect(core.dirty, false);
    },
  );
  testWidgets(
    'attachment import save retry never reopens picker or adds history twice',
    (tester) async {
      final core = SyntheticCore()..failSave = true;
      await prepare(tester, core);
      await openEntryAction(tester, '附件…');
      await tester.tap(find.byKey(const Key('add-attachment')));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final history = core.historyTotal;
      expect(core.attachmentAdds, 1);
      expect(core.saves, 1);
      core.failSave = false;
      await tester.tap(find.text('重试保存'));
      await tester.pumpAndSettle();
      expect(core.attachmentAdds, 1);
      expect(core.saves, 2);
      expect(core.historyTotal, history);
      expect(core.dirty, false);
    },
  );
  testWidgets('attachment picker cancellation never saves', (tester) async {
    final core = SyntheticCore()..cancelAttachment = true;
    await prepare(tester, core);
    await openEntryAction(tester, '附件…');
    await tester.tap(find.byKey(const Key('add-attachment')));
    await tester.pumpAndSettle();
    expect(core.saves, 0);
    expect(core.dirty, false);
    expect(find.text('尚未保存'), findsNothing);
  });
  testWidgets(
    'removal save retry does not remove again or create duplicate history',
    (tester) async {
      final core = SyntheticCore()..failSave = true;
      await prepare(tester, core);
      await openEntryAction(tester, '附件…');
      await tester.tap(find.byTooltip('删除附件'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认删除'));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final history = core.historyTotal;
      expect(core.mutations, 1);
      expect(core.saves, 1);
      core.failSave = false;
      await tester.tap(find.text('重试保存'));
      await tester.pumpAndSettle();
      expect(core.mutations, 1);
      expect(core.saves, 2);
      expect(core.historyTotal, history);
    },
  );
  testWidgets('lock closes both attachment page and nested save retry', (
    tester,
  ) async {
    final core = SyntheticCore()..failSave = true;
    await prepare(tester, core);
    await openEntryAction(tester, '附件…');
    await tester.tap(find.byKey(const Key('add-attachment')));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await nativeEvent(tester, const MethodCall('locked'));
    expect(find.text('尚未保存'), findsNothing);
    expect(find.byKey(const Key('add-attachment')), findsNothing);
    expect(find.byKey(const Key('password')), findsOneWidget);
    expect(core.attachmentAdds, 1);
    expect(core.saves, 1);
  });
}
