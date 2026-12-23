import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import 'support/remote_fixture.dart';
import 'support/remote_harness.dart';

void main() {
  final api = RemoteFixture();
  RustLib.initMock(api: api);
  setUp(api.resetRemote);

  Future<void> openSettings(WidgetTester tester) async {
    await mountRemoteShell(tester, api, size: const Size(390, 844));
    await tapRemote(tester, 'app-settings');
    await tapRemote(tester, 'settings-category-advanced');
  }

  for (final configuration in [
    (custom: '', builtin: true, summary: '内置'),
    (custom: 'synthetic-custom-app-key', builtin: true, summary: '自定义'),
    (custom: '', builtin: false, summary: '未配置'),
  ]) {
    testWidgets(
      'Dropbox ${configuration.summary} summary preserves editing and reset permissions',
      (tester) async {
        api
          ..customDropboxAppKey = configuration.custom
          ..hasBuiltinDropboxAppKey = configuration.builtin
          ..dropboxEnabled = configuration.builtin;
        await openSettings(tester);
        final row = tester.widget<SettingsActionRow>(
          find.ancestor(
            of: remoteKey('settings-dropbox-app-key-open'),
            matching: find.byType(SettingsActionRow),
          ),
        );
        expect(
          row.subtitle,
          configuration.builtin || configuration.custom.isNotEmpty
              ? configuration.summary
              : '未配置，暂无法授权 Dropbox',
        );

        await tapRemote(tester, 'settings-dropbox-app-key-open');
        expect(
          tester.widget<Text>(remoteKey('dropbox-app-key-status')).data,
          configuration.builtin || configuration.custom.isNotEmpty
              ? '当前：${configuration.summary}'
              : '当前：未配置（Dropbox 暂不可用）',
        );
        expect(remoteKey('dropbox-app-key-locked-notice'), findsNothing);
        expect(tester.widget<KField>(find.byType(KField)).enabled, isTrue);
        expect(
          remoteInput(tester, 'dropbox-app-key-input').controller.text,
          configuration.custom,
        );
        expect(
          remoteInput(tester, 'dropbox-app-key-input').focusNode.hasFocus,
          isTrue,
        );
        expect(
          tester.widget<KButton>(remoteKey('dropbox-app-key-save')).onPressed,
          isNotNull,
        );
        expect(find.text('keeva://auth/dropbox'), findsOneWidget);
        await tapRemote(tester, 'dropbox-copy-redirect');
        expect(remoteKey('dropbox-app-key-feedback'), findsOneWidget);

        if (configuration.custom.isNotEmpty) {
          expect(
            tester
                .widget<KButton>(remoteKey('dropbox-app-key-reset'))
                .onPressed,
            isNotNull,
          );
          await tapRemote(tester, 'dropbox-app-key-reset');
          expect(api.customDropboxAppKey, isEmpty);
          expect(api.dropboxEnabled, isTrue);
          expect(remoteKey('dropbox-app-key-dialog'), findsNothing);
        } else {
          expect(remoteKey('dropbox-app-key-reset'), findsNothing);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'Dropbox locked notice preserves disabled edits and copy action',
    (tester) async {
      api
        ..customDropboxAppKey = 'synthetic-custom-app-key'
        ..canChangeDropboxAppKey = false;
      await openSettings(tester);
      await tapRemote(tester, 'settings-dropbox-app-key-open');
      expect(
        tester.widget<Text>(remoteKey('dropbox-app-key-status')).data,
        '当前：自定义',
      );
      expect(
        tester
            .widget<KRemoteStatus>(remoteKey('dropbox-app-key-locked-notice'))
            .message,
        '请先锁定当前 Dropbox 密码库后再修改',
      );
      expect(tester.widget<KField>(find.byType(KField)).enabled, isFalse);
      expect(
        tester.widget<KButton>(remoteKey('dropbox-app-key-save')).onPressed,
        isNull,
      );
      expect(
        tester.widget<KButton>(remoteKey('dropbox-app-key-reset')).onPressed,
        isNull,
      );
      await tapRemote(tester, 'dropbox-copy-redirect');
      expect(remoteKey('dropbox-app-key-feedback'), findsOneWidget);
      expect(api.customDropboxAppKey, 'synthetic-custom-app-key');
      expect(tester.takeException(), isNull);
    },
  );
}
