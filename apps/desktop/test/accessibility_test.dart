import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'editing_test.dart' show chooseNewEntryTemplate, SyntheticCore, openEntryAction, prepare;

class AccessibleCore extends SyntheticCore {
  int fieldReads = 0;
  String? copied;
  @override
  Future<Object?> handle(MethodCall call) async {
    if (call.method == 'syntheticEntryField') fieldReads++;
    if (call.method == 'copyText') {
      copied = (call.arguments as Map)['text'] as String;
      return true;
    }
    return super.handle(call);
  }
}

void main() {
  testWidgets(
    'new vault names and credential fields stay identifiable and masked',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        await prepare(tester, AccessibleCore());
        await tester.tap(find.byKey(const Key('workspace-vault-actions')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('新建密码库…'));
        await tester.pumpAndSettle();
        for (final pair in const {
          'vault-name': '密码库名称',
          'vault-password': '主密码',
          'vault-confirmation': '确认主密码',
        }.entries) {
          final node = tester.getSemantics(find.byKey(Key(pair.key)));
          expect(node.label, pair.value);
          expect(node.getSemanticsData().flagsCollection.isTextField, isTrue);
        }
        await tester.enterText(
          find.byKey(const Key('vault-password')),
          'synthetic-a11y-input',
        );
        await tester.pump();
        final node = tester.getSemantics(
          find.byKey(const Key('vault-password')),
        );
        expect(node.label, '主密码');
        expect(node.getSemanticsData().flagsCollection.isObscured, isTrue);
        expect(node.value.contains('synthetic-a11y-input'), isFalse);
      } finally {
        semantics.dispose();
      }
    },
  );
  testWidgets(
    'new entry inputs identify their purpose without reading fields',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        final core = AccessibleCore();
        await prepare(tester, core);
        await chooseNewEntryTemplate(tester);
        await tester.pumpAndSettle();
        for (final pair in const {
          'Title': '标题',
          'UserName': '用户名',
          'Password': '密码',
          'URL': '网址',
          'Notes': '备注',
        }.entries) {
          await tester.scrollUntilVisible(
            find.byKey(Key('workspace-${pair.key}')),
            120,
            scrollable: find.byType(Scrollable).last,
          );
          final node = tester.getSemantics(
            find.byKey(Key('workspace-${pair.key}')),
          );
          expect(node.label, startsWith(pair.value), reason: pair.key);
          expect(node.getSemanticsData().flagsCollection.isTextField, isTrue);
        }
        expect(core.fieldReads, 0);
      } finally {
        semantics.dispose();
      }
    },
  );
  testWidgets(
    'icon actions have task names and protected field names without fetching values',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        final core = AccessibleCore()..groupItems.add({
          'id': 'work', 'parent': 'root', 'name': '合成分组', 'depth': 1, 'entries': 0,
        });
        await prepare(tester, core);
        for (final label in ['更多操作', '更多条目操作', '分组操作']) {
          final control = find.bySemanticsLabel(label);
          expect(control, findsWidgets, reason: label);
          expect(tester.getSemantics(control.first).getSemanticsData()
              .flagsCollection.isButton, isTrue, reason: label);
        }
        for (final label in ['查看密码', '复制密码']) {
          expect(find.bySemanticsLabel(label), findsOneWidget, reason: label);
        }
        expect(core.fieldReads, 0);
        expect(find.text('1 个条目'), findsOneWidget);
        expect(find.bySemanticsLabel('上一页条目'), findsNothing);
        expect(find.bySemanticsLabel('下一页条目'), findsNothing);
        await tester.tap(find.bySemanticsLabel('复制密码'));
        await tester.pumpAndSettle();
        expect(core.copied, 'synthetic-secret');
        expect(core.fieldReads, 1);
      } finally {
        semantics.dispose();
      }
    },
  );
  testWidgets('entry paging controls appear only when another page exists', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      final core = AccessibleCore()
        ..pagedEntries = [
          {
            'id': 'synthetic-id',
            'title': 'Synthetic title',
            'username': 'Synthetic user',
          },
          for (var i = 1; i < 101; i++)
            {'id': 'entry-$i', 'title': 'Entry $i', 'username': ''},
        ];
      await prepare(tester, core, selectEntry: false);
      expect(find.text('101 个条目'), findsOneWidget);
      expect(find.bySemanticsLabel('下一页条目'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('下一页条目'));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('上一页条目'), findsOneWidget);
      expect(find.text('101 个条目'), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      semantics.dispose();
    }
  });
  testWidgets(
    'field action name follows reveal and hide without retaining a hidden value',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        await prepare(tester, AccessibleCore());
        await tester.tap(find.bySemanticsLabel('查看密码'));
        await tester.pumpAndSettle();
        expect(find.bySemanticsLabel('隐藏密码'), findsOneWidget);
        await tester.pump(const Duration(seconds: 31));
        await tester.pumpAndSettle();
        expect(find.bySemanticsLabel('查看密码'), findsOneWidget);
        expect(find.bySemanticsLabel('隐藏密码'), findsNothing);
        expect(find.text('synthetic-secret'), findsNothing);
      } finally {
        semantics.dispose();
      }
    },
  );
  testWidgets(
    'attachment controls expose export delete and paging actions by name',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        final core = AccessibleCore();
        core.attachmentItems.addAll([
          for (var i = 0; i < 100; i++) {'name': 'synthetic-$i.bin', 'bytes': 3},
        ]);
        await prepare(tester, core);
        await openEntryAction(tester, '附件…');
        for (final label in ['导出附件', '删除附件', '上一页附件', '下一页附件']) {
          final control = find.bySemanticsLabel(label);
          expect(control, findsWidgets, reason: label);
          expect(tester.getSemantics(control.first).getSemanticsData()
              .flagsCollection.isButton, isTrue, reason: label);
        }
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
      }
    },
  );
}
