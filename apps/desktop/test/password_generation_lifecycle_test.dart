import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'editing_test.dart' show SyntheticCore, prepare, openGenerator;

import 'package:keeplune/main.dart' show coreChannel;

void main() {
  testWidgets(
    'a generation finishing after a save phase cycle cannot populate the editing preview',
    (tester) async {
      final core = SyntheticCore()
        ..generationCompletion = Completer<Object?>()
        ..failMutation = true;
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('new-entry')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('workspace-Title')),
        'Synthetic generator phase',
      );
      await openGenerator(tester);
      await tester.ensureVisible(find.byKey(const Key('generate-password')));
      await tester.tap(find.byKey(const Key('generate-password')));
      await tester.pump();
      // Let both presentation phase transitions complete before the next frame;
      // the generator widget therefore never observes enabled=false in between.
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            coreChannel.name,
            const StandardMethodCodec().encodeMethodCall(
              MethodCall('saveRequested', core.reportedInterface),
            ),
            (_) {},
          );
      expect(core.mutations, 1);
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
      await openGenerator(tester);
      await tester.ensureVisible(find.byKey(const Key('generate-password')));
      await tester.tap(find.byKey(const Key('generate-password')));
      await tester.pump();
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
