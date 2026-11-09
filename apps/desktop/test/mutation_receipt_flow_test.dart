import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/save_conflict_dialog.dart';

import 'editing_test.dart' show SyntheticCore, prepare, switchVault;
import 'flutter_test_config.dart' show syntheticRustApi;

void main() {
  testWidgets(
    'group retry preserves accepted revision instead of querying newer state',
    (tester) async {
      final core = SyntheticCore()..failSave = true;
      await prepare(tester, core);
      final firstSave = syntheticRustApi.safeSaveExpectedRevisions.length;
      await tester.tap(find.byKey(const Key('new-group')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('new-name')),
        'Synthetic receipt group',
      );
      await tester.tap(find.byKey(const Key('apply-create')));
      await tester.pumpAndSettle();
      final accepted = syntheticRustApi.safeSaveExpectedRevisions.last;
      expect(core.mutations, 1);
      core.historyRevision = accepted.toInt() + 20;
      core.failSave = false;
      await tester.tap(find.byKey(const Key('apply-create')));
      await tester.pumpAndSettle();
      expect(core.mutations, 1);
      expect(syntheticRustApi.safeSaveExpectedRevisions.sublist(firstSave), [
        accepted,
        accepted,
      ]);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'switching vaults retries the retained group save receipt',
    (tester) async {
      final core = SyntheticCore()..failSave = true;
      await prepare(tester, core);
      final firstSave = syntheticRustApi.safeSaveExpectedRevisions.length;
      await tester.tap(find.byKey(const Key('new-group')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('new-name')),
        'Synthetic retained receipt',
      );
      await tester.tap(find.byKey(const Key('apply-create')));
      await tester.pumpAndSettle();
      final accepted = syntheticRustApi.safeSaveExpectedRevisions.last;
      await tester.tap(find.text('保留修改并关闭'));
      await tester.pumpAndSettle();
      core.historyRevision = accepted.toInt() + 20;
      core.failSave = false;
      core.conflictSave = true;
      final opens = core.opens;
      await switchVault(tester);
      await tester.pumpAndSettle();
      expect(core.mutations, 1);
      expect(core.opens, opens);
      expect(core.dirty, isTrue);
      expect(find.byType(SaveConflictDialog), findsOneWidget);
      expect(syntheticRustApi.safeSaveExpectedRevisions.sublist(firstSave), [
        accepted,
        accepted,
      ]);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
