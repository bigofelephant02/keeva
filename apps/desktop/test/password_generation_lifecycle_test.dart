import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'editing_test.dart' show chooseNewEntryTemplate, SyntheticCore, prepare, openGenerator;

void main() {
  testWidgets(
    'save is blocked while the generator waits and closing rejects its late result',
    (tester) async {
      final core = SyntheticCore()..generationCompletion = Completer<Object?>();
      await prepare(tester, core);
      await chooseNewEntryTemplate(tester);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('workspace-Title')),
        'Synthetic generator phase',
      );
      await openGenerator(tester, settle: false);
      expect(core.generations, 1);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      expect(core.mutations, 0);
      await tester.tap(find.byKey(const Key('cancel-generated-password')));
      await tester.pumpAndSettle();
      core.generationCompletion!.complete(
        jsonEncode({
          'epoch': 1,
          'revision': 0,
          'entropyBits': 120,
          'value': List.filled(24, 'G').join(),
        }),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('generated-preview')).evaluate().isEmpty, isTrue);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('workspace-Password')))
            .controller!
            .text,
        isEmpty,
      );
      expect(core.saves, 0);
    },
  );
  testWidgets(
    'a newer Rust revision cannot be previewed in the original workspace',
    (tester) async {
      final core = SyntheticCore()..generationCompletion = Completer<Object?>();
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('edit-entry-workspace')));
      await tester.pumpAndSettle();
      await openGenerator(tester, settle: false);
      expect(core.generations, 1);
      core.generationCompletion!.complete(
        jsonEncode({
          'epoch': 1,
          'revision': 1,
          'entropyBits': 120,
          'value': List.filled(24, 'G').join(),
        }),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('generated-preview')).evaluate().isEmpty, isTrue);
      expect(find.text('暂时无法生成密码，请重试'), findsOneWidget);
      expect(core.fieldEdits, 0);
      expect(core.saves, 0);
    },
  );
}
