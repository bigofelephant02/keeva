import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/vault_settings_dialog.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'editing_test.dart' show prepare;
import 'vault_settings_ui_test.dart'
    show SettingsCore, nativeSettings, click, finish;

class PreacceptConflictCore extends SettingsCore {
  @override
  Future<Object?> handle(MethodCall call) async {
    if (call.method == 'mutate') {
      mutations++;
      throw PlatformException(code: 'core_10', message: '文件已改变');
    }
    return super.handle(call);
  }
}

Future<void> conflict(
  WidgetTester tester,
  PreacceptConflictCore core, {
  bool history = false,
}) async {
  await prepare(tester, core);
  await nativeSettings(tester, core);
  await tester.enterText(
    find.byKey(const Key('vault-settings-name')),
    'Kept settings intent',
  );
  if (history) {
    await tester.enterText(find.byKey(const Key('history-size')), '2');
  }
  await click(tester, find.widgetWithText(KPrimaryAction, '保存'));
  if (history) await click(tester, find.text('确认更改并保存'));
  expect(find.textContaining('密码库状态已改变'), findsOneWidget);
  expect(core.saves, 0);
}

void main() {
  testWidgets(
    'preaccept conflict keeps form and never saves old source',
    (tester) async {
      final core = PreacceptConflictCore();
      await conflict(tester, core);
      expect(find.byType(VaultSettingsDialog), findsOneWidget);
      expect(find.text('Kept settings intent'), findsOneWidget);
      expect(core.mutations, 1);
      expect(core.saves, 0);
      await finish(tester);
    },
  );

}
