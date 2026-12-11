import 'package:keelune/src/rust/api/remote.dart';

import 'dart:async';

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/pages/app_settings.dart';
import 'package:keelune/platform/platform_channel.dart';
import 'package:keelune/src/rust/api/access.dart';
import 'package:keelune/src/rust/api/diagnostics.dart';
import 'package:keelune/src/rust/api/session_views.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/theme/theme.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import 'support/access_fixture.dart';
import 'support/library_settings_harness.dart';
import 'support/workspace_harness.dart';

class _Api extends AccessFixture {
  bool enabled = false, persist = true;
  bool? hasLogs = false;
  bool? canExport;
  bool? canClear;
  int clears = 0, exports = 0;
  DiagnosticClearErrorView? clearError;
  DiagnosticExportErrorView? exportError;
  DiagnosticExportOutcomeView? exportOutcome;
  final toggles = <bool>[];

  @override
  DiagnosticStatusView crateApiDiagnosticsDiagnosticStatus() =>
      DiagnosticStatusView(
        enabled: enabled,
        hasLogs: hasLogs,
        clearing: false,
        exportInProgress: false,
        canExport: canExport ?? (hasLogs != false),
        canClear: canClear ?? (hasLogs != false),
        lastExport: exportOutcome,
      );

  @override
  Future<bool> crateApiDiagnosticsSetDiagnosticLoggingEnabled({
    required bool enabled,
  }) async {
    toggles.add(enabled);
    if (persist) this.enabled = enabled;
    return persist;
  }

  @override
  Future<void> crateApiDiagnosticsClearDiagnosticLogs() async {
    clears++;
    if (clearError case final failure?) throw failure;
    hasLogs = false;
  }

  @override
  ReplyView crateApiDiagnosticsExportDiagnosticLogs() {
    exports++;
    if (exportError case final failure?) throw failure;
    return ReplyView(
      changed: false,
      effects: [
        EffectView.pickSaveFile(
          token: BigInt.one,
          suggestedName: 'synthetic.jsonl',
          extensions: const ['jsonl'],
        ),
      ],
      events: const [],
    );
  }

  @override
  Future<ReplyView> crateApiSessionReportEffect({
    required OutcomeInput outcome,
    required BigInt nowMs,
  }) async {
    expect(outcome, isA<OutcomeInput_SaveFilePicked>());
    exportOutcome ??= const DiagnosticExportOutcomeView.cancelled();
    return changed;
  }
}

class _Picker extends PlatformChannel {
  final result = Completer<SaveGrant?>();

  @override
  Future<SaveGrant?> pickSaveFile(
    String suggestedName,
    List<String> allowedExtensions,
  ) => result.future;
}

void main() {
  final api = _Api();
  RustLib.initMock(api: api);
  late _Picker platform;

  setUp(() {
    api
      ..enabled = false
      ..hasLogs = false
      ..canExport = null
      ..canClear = null
      ..persist = true
      ..clearError = null
      ..exportError = null
      ..exportOutcome = null
      ..exports = 0
      ..clears = 0
      ..toggles.clear();
  });

  Future<void> open(WidgetTester tester, AccessPhase phase) async {
    api.target = phase == AccessPhase.welcome
        ? null
        : const VaultSummary(
            sourceKind: VaultSourceKindView.local,
            id: 'synthetic',
            displayName: '合成密码库',
            fileName: 'synthetic.kdbx',
            directory: '',
            readOnly: false,
            canRevealInFileManager: false,
          );
    api.phase = phase;
    platform = _Picker();
    final host = EffectHost(platform, observeSystemEvents: false);
    addTearDown(host.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: keeluneTheme(brightness: Brightness.light),
        home: AppSettingsPage(host: host),
      ),
    );
    await tapSettings(tester, 'settings-category-advanced');
  }

  KSwitchRow toggle(WidgetTester tester) =>
      tester.widget(settingsKey('diagnostics-enabled'));

  void expectLogActions(WidgetTester tester, {required bool enabled}) {
    for (final action in ['diagnostics-export', 'diagnostics-clear']) {
      expect(
        tester.widget<KButton>(settingsKey(action)).onPressed != null,
        enabled,
        reason: action,
      );
    }
  }

  for (final phase in [
    AccessPhase.welcome,
    AccessPhase.locked,
    AccessPhase.unlocked,
  ]) {
    testWidgets('$phase allows changing recording when logs are empty', (
      tester,
    ) async {
      await open(tester, phase);
      expect(toggle(tester).value, isFalse);
      expectLogActions(tester, enabled: false);
      await tapSettings(tester, 'diagnostics-enabled');
      expect(api.toggles, [true]);
      expect(toggle(tester).value, isTrue);
      expectLogActions(tester, enabled: false);
    });
  }

  testWidgets('unreadable retained logs allow retry and confirmed clear', (
    tester,
  ) async {
    api.hasLogs = null;
    await open(tester, AccessPhase.locked);
    expect(find.textContaining('无法读取'), findsOneWidget);
    expectLogActions(tester, enabled: true);
    api.exportError = const DiagnosticExportErrorView.file(
      FileErrorView.permissionDenied,
    );
    await tapSettings(tester, 'diagnostics-export');
    expect(api.exports, 1);
    expect(find.textContaining('权限'), findsOneWidget);
    expectLogActions(tester, enabled: true);
    await tapSettings(tester, 'diagnostics-clear');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(api.clears, 0);
  });

  testWidgets('failed toggle retains the persisted setting and allows retry', (
    tester,
  ) async {
    api.persist = false;
    await open(tester, AccessPhase.locked);
    await tapSettings(tester, 'diagnostics-enabled');
    expect(api.toggles, [true]);
    expect(toggle(tester).value, isFalse);
    expect(toggle(tester).onChanged, isNotNull);
    expect(find.textContaining('未能保存'), findsOneWidget);
  });

  testWidgets('turn off recording, export, and cancel without losing logs', (
    tester,
  ) async {
    api
      ..enabled = true
      ..hasLogs = true;
    await open(tester, AccessPhase.locked);
    await tapSettings(tester, 'diagnostics-enabled');
    expect(api.toggles, [false]);
    expectLogActions(tester, enabled: true);
    await tester.ensureVisible(settingsKey('diagnostics-export'));
    await tester.pumpAndSettle();
    await tester.tap(settingsKey('diagnostics-export'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(KSpinner), findsOneWidget);
    expect(api.exports, 1);
    expectLogActions(tester, enabled: false);
    final settings = tester.state<AppSettingsPageState>(
      find.byType(AppSettingsPage),
    );
    expect(settings.canRequestClose, isFalse);
    platform.result.complete(null);
    await tester.pumpAndSettle();
    expect(settings.canRequestClose, isTrue);
    expectLogActions(tester, enabled: true);
    expect(toggle(tester).value, isFalse);
    expect(find.textContaining('已取消'), findsNothing);
  });

  testWidgets('导出与清除按钮直接服从 Core canExport/canClear 投影', (tester) async {
    api
      ..enabled = true
      ..hasLogs = true
      ..canExport = false
      ..canClear = true;
    await open(tester, AccessPhase.locked);
    expect(
      tester.widget<KButton>(settingsKey('diagnostics-export')).onPressed,
      isNull,
    );
    expect(
      tester.widget<KButton>(settingsKey('diagnostics-clear')).onPressed,
      isNotNull,
    );
  });

  for (final (outcome, feedback) in [
    (
      const DiagnosticExportOutcomeView.failed(
        DiagnosticExportErrorView.file(FileErrorView.alreadyExists),
      ),
      '已存在',
    ),
    (
      const DiagnosticExportOutcomeView.failed(
        DiagnosticExportErrorView.file(FileErrorView.permissionDenied),
      ),
      '权限',
    ),
    (const DiagnosticExportOutcomeView.outcomeUncertain(), '请检查'),
    (const DiagnosticExportOutcomeView.succeeded(), '已导出'),
  ]) {
    testWidgets('export receipt $outcome leaves retained logs available', (
      tester,
    ) async {
      api.hasLogs = true;
      await open(tester, AccessPhase.welcome);
      await tester.ensureVisible(settingsKey('diagnostics-export'));
      await tester.pumpAndSettle();
      await tester.tap(settingsKey('diagnostics-export'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(KSpinner), findsOneWidget);
      api.exportOutcome = outcome;
      platform.result.complete(
        const SaveGrant('synthetic-grant', 'synthetic.jsonl'),
      );
      await tester.pumpAndSettle();
      expect(api.exports, 1);
      expectLogActions(tester, enabled: true);
      final feedbackWidget = tester.widget<Text>(find.textContaining(feedback));
      final colors = KUi.of(tester.element(find.textContaining(feedback)))
          .colors;
      final expectError = outcome is! DiagnosticExportOutcomeView_Succeeded;
      expect(
        feedbackWidget.style?.color,
        expectError ? colors.error : colors.onSurfaceVariant,
      );
    });
  }

  testWidgets('clear starts on cancel; Enter and Escape preserve the logs', (
    tester,
  ) async {
    api.hasLogs = true;
    await open(tester, AccessPhase.locked);
    for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.escape]) {
      await tapSettings(tester, 'diagnostics-clear');
      expect(find.byType(KConfirmation), findsOneWidget);
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
      expect(find.byType(KConfirmation), findsNothing);
      expect(api.clears, 0);
      expectLogActions(tester, enabled: true);
    }
  });

  testWidgets(
    'phone lock closes the confirmation and allows reopening diagnostics',
    (tester) async {
      api.hasLogs = true;
      await mountWorkspace(tester, api, size: const Size(390, 844));
      await tapWorkspace(tester, 'workspace-drawer');
      await tapWorkspace(tester, 'workspace-settings');
      await tapSettings(tester, 'settings-category-advanced');
      await tapSettings(tester, 'diagnostics-clear');
      final host = tester
          .widget<AppSettingsPage>(
            find.byType(AppSettingsPage, skipOffstage: false),
          )
          .host;
      api.phase = AccessPhase.locked;
      await host.run(changed);
      await tester.pumpAndSettle();
      expect(find.byType(KConfirmation), findsNothing);
      expect(api.clears, 0);
      await tapSettings(tester, 'app-settings');
      await tapSettings(tester, 'settings-category-advanced');
      expectLogActions(tester, enabled: true);
    },
  );

  for (final failure in [false, true]) {
    testWidgets(
      'confirmed clear refreshes retained rows after failure=$failure',
      (tester) async {
        api
          ..enabled = true
          ..hasLogs = true;
        if (failure) api.clearError = DiagnosticClearErrorView.io;
        await open(tester, AccessPhase.locked);
        await tapSettings(tester, 'diagnostics-clear');
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(api.clears, 1);
        expectLogActions(tester, enabled: failure);
        expect(toggle(tester).value, isTrue);
        expect(
          find.textContaining(failure ? '未能清除' : '暂无诊断日志'),
          findsOneWidget,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        if (failure) {
          expect(find.byType(KConfirmation), findsOneWidget);
        } else {
          expect(api.toggles, [false]);
        }
      },
    );
  }

  testWidgets('诊断日志合并为单一诊断日志分组并使用 SettingsActionRow 与错误反馈色', (tester) async {
    api.hasLogs = true;
    await open(tester, AccessPhase.locked);
    expect(find.text('诊断日志'), findsOneWidget);
    expect(find.text('本地记录'), findsNothing);
    expect(find.text('已保留的日志'), findsNothing);
    expect(find.text('仅存于本机，不含密码与路径。'), findsOneWidget);
    expect(find.byType(SettingsActionRow), findsAtLeastNWidgets(2));

    final exportBtn = tester.widget<KButton>(settingsKey('diagnostics-export'));
    final clearBtn = tester.widget<KButton>(settingsKey('diagnostics-clear'));
    expect(exportBtn.label, '导出…');
    expect(exportBtn.kind, KButtonKind.neutral);
    expect(exportBtn.capsule, isTrue);
    expect(clearBtn.label, '清除');
    expect(clearBtn.kind, KButtonKind.neutral);
    expect(clearBtn.capsule, isTrue);

    api.persist = false;
    await tapSettings(tester, 'diagnostics-enabled');
    final toggleError = find.textContaining('未能保存');
    expect(toggleError, findsOneWidget);
    expect(
      tester.widget<Text>(toggleError).style?.color,
      KUi.of(tester.element(toggleError)).colors.error,
    );

    api.clearError = DiagnosticClearErrorView.io;
    await tapSettings(tester, 'diagnostics-clear');
    await tester.tap(
      find.descendant(
        of: find.byType(KConfirmation),
        matching: find.text('清除日志'),
      ),
    );
    await tester.pumpAndSettle();
    final clearError = find.textContaining('未能清除');
    expect(clearError, findsOneWidget);
    expect(
      tester.widget<Text>(clearError).style?.color,
      KUi.of(tester.element(clearError)).colors.error,
    );
  });
}
