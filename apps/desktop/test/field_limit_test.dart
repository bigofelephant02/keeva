import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'editing_test.dart' show SyntheticCore, prepare, startEdit;

const limitMessage = '字段内容太长，请精简后再应用。输入内容已保留，没有被截断。';

class LimitCore extends SyntheticCore {
  int attemptedCreations = 0;
  @override
  Future<Object?> handle(MethodCall call) async {
    if (call.method == 'edit') {
      throw PlatformException(code: 'field_limit', message: limitMessage);
    }
    if (call.method == 'mutate') {
      final object =
          jsonDecode((call.arguments as Map)['mutation'] as String) as Map;
      if (object['kind'] == 'create_entry') {
        attemptedCreations++;
        throw PlatformException(code: 'field_limit', message: limitMessage);
      }
    }
    return super.handle(call);
  }
}

void main() {
  testWidgets(
    'oversize edit retains all input and leaves the library unchanged',
    (tester) async {
      final core = LimitCore();
      await prepare(tester, core);
      await startEdit(tester);
      final input = List.filled(2731, '界').join();
      await tester.enterText(find.byKey(const Key('field-editor')), input);
      await tester.tap(find.byKey(const Key('apply-edit')));
      await tester.pumpAndSettle();
      expect(find.text(limitMessage), findsOneWidget);
      final controller = tester
          .widget<TextField>(find.byKey(const Key('field-editor')))
          .controller!;
      expect(controller.text == input, isTrue);
      expect(core.dirty, isFalse);
      expect(find.byKey(const Key('apply-edit')), findsOneWidget);
    },
  );
  testWidgets('oversize new entry remains editable after rejection', (
    tester,
  ) async {
    final core = LimitCore();
    await prepare(tester, core);
    await tester.tap(find.text('新建条目'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Synthetic entry',
    );
    final input = List.filled(8193, 'x').join();
    await tester.drag(
      find.byType(ListView).last,
      const Offset(0, -320),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('workspace-Notes')), input);
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    expect(find.text('内容过长，请缩短后重试'), findsOneWidget);
    expect(core.attemptedCreations, 0);
    final controller = tester
        .widget<TextField>(find.byKey(const Key('workspace-Notes')))
        .controller!;
    expect(controller.text == input, isTrue);
    expect(core.dirty, isFalse);
    expect(core.created, isEmpty);
  });
}
