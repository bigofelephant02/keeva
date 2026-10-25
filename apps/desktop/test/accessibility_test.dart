import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'editing_test.dart' show SyntheticCore, prepare;

class AccessibleCore extends SyntheticCore {
  int fieldReads = 0;
  String? copied;
  @override
  Future<Object?> handle(MethodCall call) async {
    if (call.method == 'field') fieldReads++;
    if (call.method == 'copyField') {
      copied = (call.arguments as Map)['field'] as String;
      return null;
    }
    return super.handle(call);
  }
}

void main() {
  testWidgets(
    'icon actions have task names and protected field names without fetching values',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        final core = AccessibleCore();
        await prepare(tester, core);
        for (final label in [
          '设置',
          '新建密码库',
          '最近打开',
          '密码库操作',
          '分组操作',
          '附件',
          '历史记录',
          '移动条目',
          '移入回收站',
          '编辑标题',
          '查看标题',
          '复制标题',
          '编辑密码',
          '查看密码',
          '复制密码',
          '上一页条目',
          '下一页条目',
        ]) {
          expect(find.bySemanticsLabel(label), findsOneWidget, reason: label);
        }
        expect(core.fieldReads, 0);
        await tester.tap(find.bySemanticsLabel('复制密码'));
        await tester.pumpAndSettle();
        expect(core.copied, 'Password');
        expect(core.fieldReads, 0);
      } finally {
        semantics.dispose();
      }
    },
  );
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
        await prepare(tester, AccessibleCore());
        await tester.tap(find.bySemanticsLabel('附件'));
        await tester.pumpAndSettle();
        for (final label in ['导出附件', '删除附件', '上一页附件', '下一页附件']) {
          expect(find.bySemanticsLabel(label), findsOneWidget, reason: label);
        }
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
      }
    },
  );
}
