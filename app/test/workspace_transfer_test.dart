import 'dart:async';

import 'package:flutter/services.dart'
    show EventChannel, LogicalKeyboardKey, MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/pages/app_settings.dart';
import 'package:keelune/pages/app_settings_navigation.dart';
import 'package:keelune/pages/workspace_library_settings.dart';
import 'package:keelune/pages/workspace_library_transfer.dart';
import 'package:keelune/platform/platform_channel.dart';
import 'package:keelune/src/rust/api/access.dart';
import 'package:keelune/src/rust/api/menu.dart';
import 'package:keelune/src/rust/api/remote.dart';
import 'package:keelune/src/rust/api/session_views.dart';
import 'package:keelune/src/rust/api/workspace.dart';
import 'package:keelune/src/rust/api/workspace_save.dart';
import 'package:keelune/src/rust/api/workspace_transfer.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/theme/theme.dart';
import 'package:keelune/ui/glyphs.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import 'support/access_fixture.dart' show unchanged;
import 'support/transfer_fixture.dart';

void main() {
  final api = TransferFixture();
  RustLib.initMock(api: api);

  late TransferPlatformChannel platform;

  setUp(() {
    api.resetTransfer();
    platform = TransferPlatformChannel();
  });

  Finder keyed(String name) => find.byKey(Key(name));

  Future<EffectHost> mountTransfer(
    WidgetTester tester, {
    bool compact = false,
    bool writable = true,
    SaveBlockKindView? saveBlock,
    VoidCallback? onRefresh,
    ValueChanged<bool>? onBusyChanged,
    Size size = const Size(900, 700),
    double textScale = 1.0,
    bool settle = true,
  }) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = size;
    addTearDown(tester.view.reset);
    final host = EffectHost(platform, observeSystemEvents: false);
    addTearDown(host.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: keeluneTheme(brightness: Brightness.light, highContrast: false),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: KFocusVisibility(child: child!),
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(KSpace.lg),
            child: WorkspaceLibraryTransfer(
              session: 'fixture-session',
              compact: compact,
              writable: writable,
              saveBlock: saveBlock,
              host: host,
              onRefresh: onRefresh ?? () {},
              onBusyChanged: onBusyChanged,
            ),
          ),
        ),
      ),
    );
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
    }
    return host;
  }

  group('transfer error mapping functions', () {
    test(
      'transferErrorText maps every TransferErrorView variant to short Chinese',
      () {
        final mapped = {
          for (final error in TransferErrorView.values)
            error: transferErrorText(error),
        };
        for (final entry in mapped.entries) {
          expect(entry.value, isNotEmpty, reason: entry.key.name);
          expect(
            entry.value.length,
            lessThanOrEqualTo(25),
            reason: entry.key.name,
          );
        }
        expect(
          mapped[TransferErrorView.encryptedJsonUnsupported],
          contains('Bitwarden JSON'),
        );
        expect(mapped[TransferErrorView.wrongPassword], contains('主密码'));
        expect(mapped[TransferErrorView.invalidKeyFile], contains('密钥文件'));
        expect(mapped[TransferErrorView.unsupportedVersion], contains('KDBX'));
        expect(mapped[TransferErrorView.notUtf8], contains('UTF-8'));
      },
    );

    test('transferFailureText maps every TransferErrorView and FileErrorView variant', () {
      for (final error in TransferErrorView.values) {
        final text = transferFailureText(TransferFailureView.transfer(error));
        expect(text, transferErrorText(error));
      }
      final fileTexts = {
        for (final error in FileErrorView.values)
          error: transferFailureText(TransferFailureView.file(error)),
      };
      for (final entry in fileTexts.entries) {
        expect(entry.value, isNotEmpty, reason: entry.key.name);
        expect(
          entry.value.length,
          lessThanOrEqualTo(25),
          reason: entry.key.name,
        );
      }
      expect(fileTexts[FileErrorView.outcomeUncertain], contains('请检查所选位置'));
      expect(fileTexts[FileErrorView.alreadyExists], contains('文件已存在'));
      expect(fileTexts[FileErrorView.permissionDenied], contains('权限'));
    });

    test('transferApiErrorText maps every TransferApiErrorView variant', () {
      final mapped = {
        for (final error in TransferApiErrorView.values)
          error: transferApiErrorText(error),
      };
      for (final entry in mapped.entries) {
        expect(entry.value, isNotEmpty, reason: entry.key.name);
        expect(
          entry.value.length,
          lessThanOrEqualTo(25),
          reason: entry.key.name,
        );
      }
      expect(mapped[TransferApiErrorView.wrongPassword], contains('主密码'));
      expect(mapped[TransferApiErrorView.readOnly], contains('只读'));
      expect(mapped[TransferApiErrorView.stale], contains('锁定'));
    });

    test('importFormatSourceLabel formats every ImportFormatView and ImportSourceHintView', () {
      for (final format in ImportFormatView.values) {
        for (final hint in ImportSourceHintView.values) {
          final label = importFormatSourceLabel(
            ImportPreviewView(
              format: format,
              hint: hint,
              entryCount: BigInt.one,
              groupCount: BigInt.one,
              attachmentCount: BigInt.zero,
              skippedRows: BigInt.zero,
            ),
          );
          expect(label, isNotEmpty, reason: '${format.name}/${hint.name}');
        }
      }
      expect(
        importFormatSourceLabel(
          ImportPreviewView(
            format: ImportFormatView.csv,
            hint: ImportSourceHintView.keePassXc,
            entryCount: BigInt.one,
            groupCount: BigInt.one,
            attachmentCount: BigInt.zero,
            skippedRows: BigInt.zero,
          ),
        ),
        'CSV · KeePassXC',
      );
      expect(
        importFormatSourceLabel(
          ImportPreviewView(
            format: ImportFormatView.bitwardenJson,
            hint: ImportSourceHintView.bitwarden,
            entryCount: BigInt.one,
            groupCount: BigInt.one,
            attachmentCount: BigInt.zero,
            skippedRows: BigInt.zero,
          ),
        ),
        'Bitwarden JSON',
      );
      expect(
        importFormatSourceLabel(
          ImportPreviewView(
            format: ImportFormatView.kdbx,
            hint: ImportSourceHintView.kdbx,
            entryCount: BigInt.one,
            groupCount: BigInt.one,
            attachmentCount: BigInt.zero,
            skippedRows: BigInt.zero,
          ),
        ),
        'KDBX',
      );
    });
  });

  group('WorkspaceLibraryTransfer interactions', () {
    testWidgets(
      'read-only disables import with notice while keeping export enabled',
      (tester) async {
        api.workspaceWriteRestriction = WriteRestrictionView.filePermission;
        await mountTransfer(tester, writable: false);

        expect(keyed('transfer-import-disabled-notice'), findsOneWidget);
        expect(
          tester.widget<KButton>(keyed('transfer-import-pick')).onPressed,
          isNull,
        );
        expect(
          tester.widget<KButton>(keyed('transfer-export-kdbx')).onPressed,
          isNotNull,
        );
        expect(
          tester.widget<KButton>(keyed('transfer-export-csv')).onPressed,
          isNotNull,
        );
      },
    );

    testWidgets(
      'pick file shows busy spinner during Choosing/Reading and cancel restores Idle without error toast',
      (tester) async {
        final pickerCompleter = Completer<PickedFile?>();
        platform.nextOpenFile = pickerCompleter;
        api.onPickFile = (_) {
          api.importPhase = const ImportPhaseView.choosing();
          return ReplyView(
            changed: false,
            effects: [
              EffectView.pickOpenFile(
                token: BigInt.one,
                extensions: const ['csv', 'json', 'kdbx'],
              ),
            ],
            events: const [EventView.importChanged()],
          );
        };
        api.onReportEffect = (outcome) {
          expect(outcome, isA<OutcomeInput_OpenFilePicked>());
          api.importPhase = const ImportPhaseView.idle();
          return const ReplyView(
            changed: false,
            effects: [],
            events: [EventView.importChanged()],
          );
        };

        final busyChanges = <bool>[];
        await mountTransfer(tester, onBusyChanged: busyChanges.add);
        await tester.tap(keyed('transfer-import-pick'));
        await tester.pump();

        expect(busyChanges, contains(true));
        expect(
          find.descendant(
            of: keyed('transfer-import-pick'),
            matching: find.byType(KSpinner),
          ),
          findsOneWidget,
        );

        pickerCompleter.complete(null);
        await tester.pumpAndSettle();

        expect(busyChanges.last, isFalse);
        expect(find.byType(KStatusToast), findsNothing);
        expect(
          tester.widget<KButton>(keyed('transfer-import-pick')).onPressed,
          isNotNull,
        );
      },
    );

    testWidgets(
      'pick -> Ready -> confirm calls workspaceCommitImport, notifies host, refreshes, and shows success toast',
      (tester) async {
        api.onPickFile = (_) {
          api.importPhase = ImportPhaseView.ready(
            fileName: 'synthetic.csv',
            preview: ImportPreviewView(
              format: ImportFormatView.csv,
              hint: ImportSourceHintView.keePassXc,
              entryCount: BigInt.from(12),
              groupCount: BigInt.from(3),
              attachmentCount: BigInt.from(2),
              skippedRows: BigInt.from(1),
            ),
            targetGroupName: '导入 · 2026-12-10',
          );
          return const ReplyView(
            changed: false,
            effects: [],
            events: [EventView.importChanged()],
          );
        };

        final commitCompleter = Completer<ReplyView>();
        api.onCommitImport = (_) {
          api.importPhase = const ImportPhaseView.saving();
          return commitCompleter.future;
        };

        var refreshed = 0;
        var changedNotifications = 0;
        final host = await mountTransfer(tester, onRefresh: () => refreshed++);
        host.changes.listen((_) => changedNotifications++);

        await tester.tap(keyed('transfer-import-pick'));
        await tester.pumpAndSettle();

        expect(keyed('transfer-import-ready'), findsOneWidget);
        expect(find.text('synthetic.csv'), findsOneWidget);
        expect(find.text('CSV · KeePassXC'), findsOneWidget);
        expect(find.text('导入 · 2026-12-10'), findsOneWidget);
        expect(find.text('12'), findsOneWidget);
        expect(find.text('3'), findsOneWidget);
        expect(find.text('2'), findsOneWidget);
        expect(find.text('1'), findsOneWidget);

        await tester.tap(keyed('transfer-import-confirm'));
        await tester.pump();

        expect(api.commitCalls, ['fixture-session']);
        expect(
          find.descendant(
            of: keyed('transfer-import-confirm'),
            matching: find.byType(KSpinner),
          ),
          findsOneWidget,
        );
        expect(
          tester.widget<KButton>(keyed('transfer-import-cancel')).onPressed,
          isNull,
        );

        api.importPhase = const ImportPhaseView.idle();
        commitCompleter.complete(
          ReplyView(
            changed: true,
            effects: const [],
            events: [
              EventView.save(
                event: SaveEventView.importSaved(
                  reference: BigInt.from(42),
                  importedEntries: BigInt.from(12),
                  importedGroups: BigInt.from(3),
                  targetGroupId: 'grp-imported',
                  targetGroupName: '导入 · 2026-12-10',
                ),
              ),
              const EventView.importChanged(),
            ],
          ),
        );
        await tester.pumpAndSettle();

        expect(changedNotifications, greaterThanOrEqualTo(1));
        expect(refreshed, greaterThanOrEqualTo(1));
        expect(find.text('已导入 12 个条目到「导入 · 2026-12-10」'), findsOneWidget);
        expect(keyed('transfer-import-pick'), findsOneWidget);
      },
    );

    testWidgets(
      'cancel from Ready calls workspaceImportCancel and returns to Idle',
      (tester) async {
        api.importPhase = ImportPhaseView.ready(
          fileName: 'synthetic.json',
          preview: ImportPreviewView(
            format: ImportFormatView.bitwardenJson,
            hint: ImportSourceHintView.bitwarden,
            entryCount: BigInt.from(5),
            groupCount: BigInt.from(1),
            attachmentCount: BigInt.zero,
            skippedRows: BigInt.zero,
          ),
          targetGroupName: '导入组',
        );
        await mountTransfer(tester);

        expect(keyed('transfer-import-ready'), findsOneWidget);
        await tester.tap(keyed('transfer-import-cancel'));
        await tester.pumpAndSettle();

        expect(api.cancelCalls, ['fixture-session']);
        expect(keyed('transfer-import-ready'), findsNothing);
        expect(keyed('transfer-import-pick'), findsOneWidget);
        expect(find.byType(KStatusToast), findsNothing);
      },
    );

    testWidgets(
      'KDBX NeedsCredentials flow supports key-file pick/clear, inline wrong-password error, and unlock to Ready',
      (tester) async {
        api.importPhase = const ImportPhaseView.needsCredentials(
          fileName: 'external.kdbx',
          hasKeyFile: false,
        );
        api.onPickKeyFile = (_) {
          api.importPhase = const ImportPhaseView.needsCredentials(
            fileName: 'external.kdbx',
            hasKeyFile: true,
            keyFileName: 'external.keyx',
          );
          return const ReplyView(
            changed: false,
            effects: [],
            events: [EventView.importChanged()],
          );
        };
        api.onUnlockKdbx = (_, password) {
          if (password != 'synthetic-secret') {
            api.importPhase = const ImportPhaseView.needsCredentials(
              fileName: 'external.kdbx',
              hasKeyFile: false,
              error: TransferFailureView.transfer(
                TransferErrorView.wrongPassword,
              ),
            );
            return const ReplyView(
              changed: false,
              effects: [],
              events: [EventView.importChanged()],
            );
          }
          api.importPhase = ImportPhaseView.ready(
            fileName: 'external.kdbx',
            preview: ImportPreviewView(
              format: ImportFormatView.kdbx,
              hint: ImportSourceHintView.kdbx,
              entryCount: BigInt.from(7),
              groupCount: BigInt.from(2),
              attachmentCount: BigInt.from(1),
              skippedRows: BigInt.zero,
            ),
            targetGroupName: '导入 KDBX',
          );
          return const ReplyView(
            changed: false,
            effects: [],
            events: [EventView.importChanged()],
          );
        };

        await mountTransfer(tester);
        expect(keyed('transfer-import-credentials'), findsOneWidget);
        expect(find.text('external.kdbx'), findsOneWidget);

        final passwordField = tester.widget<KInputSurface>(
          keyed('transfer-import-password'),
        );
        expect(passwordField.obscure, isTrue);
        expect(passwordField.sensitive, isTrue);

        await tester.tap(keyed('transfer-import-key-file'));
        await tester.pumpAndSettle();
        expect(api.pickKeyFileCalls, ['fixture-session']);
        expect(find.text('external.keyx'), findsOneWidget);
        expect(keyed('transfer-import-clear-key-file'), findsOneWidget);

        await tester.tap(keyed('transfer-import-clear-key-file'));
        await tester.pumpAndSettle();
        expect(api.clearKeyFileCalls, ['fixture-session']);
        expect(keyed('transfer-import-clear-key-file'), findsNothing);

        await tester.enterText(
          find.descendant(
            of: keyed('transfer-import-password'),
            matching: find.byType(EditableText),
          ),
          'wrong-pass',
        );
        await tester.tap(keyed('transfer-import-unlock'));
        await tester.pumpAndSettle();

        expect(
          find.text(transferErrorText(TransferErrorView.wrongPassword)),
          findsOneWidget,
        );
        expect(keyed('transfer-import-credentials'), findsOneWidget);

        await tester.enterText(
          find.descendant(
            of: keyed('transfer-import-password'),
            matching: find.byType(EditableText),
          ),
          'synthetic-secret',
        );
        await tester.tap(keyed('transfer-import-unlock'));
        await tester.pumpAndSettle();

        expect(keyed('transfer-import-ready'), findsOneWidget);
        expect(find.text('导入 KDBX'), findsOneWidget);
      },
    );

    testWidgets(
      'KDBX export triggers workspaceExportVault and shows success/failure toasts',
      (tester) async {
        await mountTransfer(tester);

        await tester.tap(keyed('transfer-export-kdbx'));
        await tester.pumpAndSettle();
        expect(api.exportCalls.single.format, ExportFormatView.kdbx);
        expect(api.exportCalls.single.hasPassword, isFalse);
        expect(find.text('已导出 KDBX 副本'), findsOneWidget);

        api.onExportVault = (_, _, _) => const ReplyView(
          changed: false,
          effects: [],
          events: [
            EventView.vaultExportFailed(
              error: TransferFailureView.file(FileErrorView.outcomeUncertain),
            ),
          ],
        );
        await tester.tap(keyed('transfer-export-kdbx'));
        await tester.pumpAndSettle();
        expect(
          find.text(
            transferFailureText(
              const TransferFailureView.file(FileErrorView.outcomeUncertain),
            ),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets('exportBusy disables export buttons and shows busy indicator', (
      tester,
    ) async {
      api.exportPhase = ExportPhaseView.writing;
      api.exportBusyOverride = true;
      final busyChanges = <bool>[];
      await mountTransfer(
        tester,
        onBusyChanged: busyChanges.add,
        settle: false,
      );

      expect(
        tester.widget<KButton>(keyed('transfer-export-kdbx')).onPressed,
        isNull,
      );
      expect(
        tester.widget<KButton>(keyed('transfer-export-csv')).onPressed,
        isNull,
      );
      expect(find.byType(KSpinner), findsOneWidget);
      expect(busyChanges, contains(true));
    });

    for (final compact in [false, true]) {
      testWidgets(
        'CSV safety confirmation ignores outside taps (${compact ? 'compact' : 'desktop'})',
        (tester) async {
          await mountTransfer(
            tester,
            compact: compact,
            size: compact ? const Size(390, 760) : const Size(900, 700),
          );
          await tester.tap(keyed('transfer-export-csv'));
          await tester.pumpAndSettle();
          final passwordInput = find.descendant(
            of: keyed('transfer-export-csv-password'),
            matching: find.byType(EditableText),
          );
          await tester.enterText(passwordInput, 'synthetic-master');

          await tester.tapAt(const Offset(1, 1));
          await tester.pumpAndSettle();

          expect(keyed('transfer-export-csv-dialog'), findsOneWidget);
          expect(
            tester.widget<EditableText>(passwordInput).controller.text,
            'synthetic-master',
          );
          expect(api.exportCalls, isEmpty);
          await tester.tap(keyed('transfer-export-csv-cancel'));
          await tester.pumpAndSettle();
          expect(keyed('transfer-export-csv-dialog'), findsNothing);
          expect(api.exportCalls, isEmpty);
          expect(
            tester
                .widget<KButton>(keyed('transfer-export-csv'))
                .focusNode!
                .hasFocus,
            isTrue,
          );
        },
      );
    }

    testWidgets(
      'CSV export dialog shows plaintext warning, Escape closes cleanly, wrongPassword stays open, and success proceeds',
      (tester) async {
        api.expectedExportPassword = 'synthetic-master';
        api.onExportVault = (_, format, password) {
          expect(format, ExportFormatView.csv);
          if (password != 'synthetic-master') {
            throw TransferApiErrorView.wrongPassword;
          }
          return const ReplyView(
            changed: false,
            effects: [],
            events: [EventView.vaultExported(format: ExportFormatView.csv)],
          );
        };

        await mountTransfer(tester);
        await tester.tap(keyed('transfer-export-csv'));
        await tester.pumpAndSettle();

        expect(keyed('transfer-export-csv-dialog'), findsOneWidget);
        expect(keyed('transfer-export-csv-warning'), findsOneWidget);
        expect(
          find.text('CSV 文件不加密，会以明文保存密码。回收站、附件和历史版本不会包含在内。'),
          findsOneWidget,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(keyed('transfer-export-csv-dialog'), findsNothing);
        expect(api.exportCalls, isEmpty);

        await tester.tap(keyed('transfer-export-csv'));
        await tester.pumpAndSettle();
        final csvField = tester.widget<KInputSurface>(
          keyed('transfer-export-csv-password'),
        );
        expect(csvField.obscure, isTrue);
        expect(csvField.sensitive, isTrue);

        await tester.enterText(
          find.descendant(
            of: keyed('transfer-export-csv-password'),
            matching: find.byType(EditableText),
          ),
          'wrong-master',
        );
        await tester.tap(keyed('transfer-export-csv-confirm'));
        await tester.pumpAndSettle();

        expect(keyed('transfer-export-csv-dialog'), findsOneWidget);
        expect(
          find.text(transferApiErrorText(TransferApiErrorView.wrongPassword)),
          findsOneWidget,
        );

        await tester.enterText(
          find.descendant(
            of: keyed('transfer-export-csv-password'),
            matching: find.byType(EditableText),
          ),
          'synthetic-master',
        );
        await tester.tap(keyed('transfer-export-csv-confirm'));
        await tester.pumpAndSettle();

        expect(keyed('transfer-export-csv-dialog'), findsNothing);
        expect(api.exportCalls.last.format, ExportFormatView.csv);
        expect(api.exportCalls.last.hasPassword, isTrue);
        expect(api.exportCalls.last.matchesExpected, isTrue);
        expect(find.text('已导出明文 CSV'), findsOneWidget);
      },
    );

    testWidgets(
      'unexpected Object exception shows generic error toast instead of failing silently',
      (tester) async {
        api.onPickFile = (_) => throw StateError('synthetic unexpected');
        await mountTransfer(tester);

        await tester.tap(keyed('transfer-import-pick'));
        await tester.pumpAndSettle();

        expect(find.text('操作失败，请稍后重试。'), findsOneWidget);
      },
    );

    testWidgets(
      'disposing with pending Ready or NeedsCredentials calls workspaceImportCancel best-effort without toast',
      (tester) async {
        api.importPhase = ImportPhaseView.ready(
          fileName: 'synthetic.csv',
          preview: ImportPreviewView(
            format: ImportFormatView.csv,
            hint: ImportSourceHintView.generic,
            entryCount: BigInt.from(2),
            groupCount: BigInt.from(1),
            attachmentCount: BigInt.zero,
            skippedRows: BigInt.zero,
          ),
          targetGroupName: '导入',
        );
        await mountTransfer(tester);
        expect(api.cancelCalls, isEmpty);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();

        expect(api.cancelCalls, ['fixture-session']);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'save-blocked disables import with notice while keeping export enabled and commit SaveEventView_Failed shows error toast',
      (tester) async {
        api.saveBlock = SaveBlockKindView.externalModification;
        await mountTransfer(
          tester,
          saveBlock: SaveBlockKindView.externalModification,
        );
        expect(keyed('transfer-import-disabled-notice'), findsOneWidget);
        expect(
          tester.widget<KButton>(keyed('transfer-import-pick')).onPressed,
          isNull,
        );
        expect(
          tester.widget<KButton>(keyed('transfer-export-kdbx')).onPressed,
          isNotNull,
        );

        api.saveBlock = null;
        api.importPhase = ImportPhaseView.ready(
          fileName: 'synthetic.csv',
          preview: ImportPreviewView(
            format: ImportFormatView.csv,
            hint: ImportSourceHintView.generic,
            entryCount: BigInt.from(2),
            groupCount: BigInt.from(1),
            attachmentCount: BigInt.zero,
            skippedRows: BigInt.zero,
          ),
          targetGroupName: '导入',
        );
        api.onCommitImport = (_) => const ReplyView(
          changed: false,
          effects: [],
          events: [
            EventView.save(
              event: SaveEventView.failed(
                issue: DraftSaveIssueView.writeFailed,
              ),
            ),
          ],
        );
        await mountTransfer(tester);
        await tester.tap(keyed('transfer-import-confirm'));
        await tester.pumpAndSettle();
        expect(find.text('无法写入文件，修改尚未保存'), findsOneWidget);
      },
    );

    testWidgets(
      'NeedsCredentials shows inline key-file error, cancels on dispose, and stays overflow-free in compact textScale 1.3',
      (tester) async {
        api.importPhase = const ImportPhaseView.needsCredentials(
          fileName: 'very-long-synthetic-archive-name-for-narrow-screen.kdbx',
          hasKeyFile: false,
          error: TransferFailureView.transfer(TransferErrorView.invalidKeyFile),
        );
        await mountTransfer(
          tester,
          compact: true,
          size: const Size(360, 640),
          textScale: 1.3,
        );
        expect(keyed('transfer-import-credentials-error'), findsOneWidget);
        expect(
          find.text(transferErrorText(TransferErrorView.invalidKeyFile)),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        expect(api.cancelCalls, ['fixture-session']);
      },
    );

    testWidgets(
      'import idle row and export rows use SettingsActionRow with consistent subtitles and labels',
      (tester) async {
        await mountTransfer(tester);
        expect(find.byType(SettingsActionRow), findsNWidgets(3));
        expect(find.text('从文件导入'), findsOneWidget);
        expect(
          find.text('支持 CSV、Bitwarden JSON 与 KDBX，放入新分组。'),
          findsOneWidget,
        );
        expect(find.text('加密 KDBX 副本'), findsOneWidget);
        expect(find.text('保留全部条目、分组、附件和历史版本。'), findsOneWidget);
        expect(find.text('明文 CSV'), findsOneWidget);
        expect(find.text('未加密，不含回收站、附件和历史版本，需验证主密码。'), findsOneWidget);

        final pickBtn = tester.widget<KButton>(keyed('transfer-import-pick'));
        final kdbxBtn = tester.widget<KButton>(keyed('transfer-export-kdbx'));
        final csvBtn = tester.widget<KButton>(keyed('transfer-export-csv'));
        expect(pickBtn.label, '选择文件…');
        expect(kdbxBtn.label, '导出…');
        expect(kdbxBtn.kind, KButtonKind.neutral);
        expect(kdbxBtn.capsule, isTrue);
        expect(csvBtn.label, '导出…');
        expect(csvBtn.kind, KButtonKind.neutral);
        expect(csvBtn.capsule, isTrue);
      },
    );
  });

  group('Settings transfer category and routing integration', () {
    Future<({EffectHost host, MockStreamHandlerEventSink? events})>
    mountSettingsPage(
      WidgetTester tester, {
      Size size = const Size(900, 700),
      TargetPlatform platformKind = TargetPlatform.macOS,
      bool unlocked = true,
      bool readOnly = false,
      String? initialArgument,
      Stream<String>? windowArguments,
      bool standaloneWindow = false,
    }) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = size;
      addTearDown(tester.view.reset);
      const vault = VaultSummary(
        sourceKind: VaultSourceKindView.local,
        id: 'vault-transfer-fixture',
        displayName: '个人密码库',
        fileName: 'personal.kdbx',
        directory: '/synthetic',
        kdbxMinor: 1,
        readOnly: false,
        canRevealInFileManager: false,
      );
      api
        ..workspaceWriteRestriction = readOnly
            ? WriteRestrictionView.filePermission
            : null
        ..recent = unlocked ? [vault] : const []
        ..startup = unlocked ? vault.id : null
        ..phase = unlocked ? AccessPhase.unlocked : AccessPhase.locked;
      MockStreamHandlerEventSink? events;
      tester.binding.defaultBinaryMessenger.setMockStreamHandler(
        const EventChannel('keelune/platform/events'),
        MockStreamHandler.inline(
          onListen: (_, sink) {
            events = sink;
          },
        ),
      );
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('keelune/platform'),
        (_) async => null,
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('keelune/platform'),
          null,
        );
      });
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      final host = EffectHost(platform, observeSystemEvents: false);
      addTearDown(host.dispose);
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          theme: keeluneTheme(
            brightness: Brightness.light,
            highContrast: false,
            platform: platformKind,
          ),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context),
            child: KFocusVisibility(child: child!),
          ),
          home: AppSettingsPage(
            host: host,
            platform: platform,
            standaloneWindow: standaloneWindow,
            initialArgument: initialArgument,
            windowArguments: windowArguments,
          ),
        ),
      );
      await tester.pumpAndSettle();
      return (host: host, events: events);
    }

    test('SettingsCategory.transfer exposes teal mark, folder glyph, and LibrarySettingsSection.transfer', () {
      expect(SettingsCategory.transfer.title, '导入与导出');
      expect(SettingsCategory.transfer.glyph, IdentityGlyph.folder);
      expect(
        SettingsCategory.transfer.section,
        LibrarySettingsSection.transfer,
      );
      const colors = KColors.light;
      expect(SettingsCategory.transfer.mark(colors), (
        colors.tealC,
        colors.onTealC,
      ));
    });

    testWidgets(
      'shows 导入与导出 category when unlocked in wide and compact modes and hides when locked',
      (tester) async {
        await mountSettingsPage(
          tester,
          size: const Size(900, 700),
          platformKind: TargetPlatform.macOS,
          unlocked: true,
        );
        expect(keyed('settings-category-transfer'), findsOneWidget);
        await tester.tap(keyed('settings-category-transfer'));
        await tester.pumpAndSettle();
        expect(keyed('settings-detail-transfer'), findsOneWidget);
        expect(keyed('transfer-import-pick'), findsOneWidget);

        await mountSettingsPage(
          tester,
          size: const Size(390, 844),
          platformKind: TargetPlatform.android,
          unlocked: true,
        );
        expect(keyed('settings-category-transfer'), findsOneWidget);
        expect(find.text('CSV · JSON · KDBX'), findsOneWidget);
        await tester.ensureVisible(keyed('settings-category-transfer'));
        await tester.tap(keyed('settings-category-transfer'));
        await tester.pumpAndSettle();
        expect(keyed('settings-detail-transfer'), findsOneWidget);
        expect(keyed('settings-back'), findsOneWidget);
        expect(keyed('transfer-import-pick'), findsOneWidget);

        await tester.tap(keyed('settings-back'));
        await tester.pumpAndSettle();
        expect(keyed('settings-category-transfer'), findsOneWidget);

        await mountSettingsPage(
          tester,
          size: const Size(900, 700),
          platformKind: TargetPlatform.macOS,
          unlocked: false,
        );
        expect(
          find.byKey(
            const Key('settings-category-transfer'),
            skipOffstage: false,
          ),
          findsNothing,
        );
      },
    );

    testWidgets(
      'initialArgument and windowArguments vault-transfer open 导入与导出 category',
      (tester) async {
        await mountSettingsPage(
          tester,
          initialArgument: 'vault-transfer',
          unlocked: true,
        );
        expect(keyed('settings-detail-transfer'), findsOneWidget);
        expect(keyed('transfer-import-pick'), findsOneWidget);

        final args = StreamController<String>();
        addTearDown(args.close);
        await mountSettingsPage(
          tester,
          windowArguments: args.stream,
          unlocked: true,
        );
        expect(keyed('settings-detail-appearance'), findsOneWidget);
        args.add('vault-transfer');
        await tester.pumpAndSettle();
        expect(keyed('settings-detail-transfer'), findsOneWidget);
        expect(keyed('transfer-import-pick'), findsOneWidget);
      },
    );

    testWidgets(
      'in-flight import/export counts as busy for settings close-guard',
      (tester) async {
        final pickerCompleter = Completer<PickedFile?>();
        platform.nextOpenFile = pickerCompleter;
        api.onPickFile = (_) {
          api.importPhase = const ImportPhaseView.choosing();
          return ReplyView(
            changed: false,
            effects: [
              EffectView.pickOpenFile(
                token: BigInt.one,
                extensions: const ['csv', 'json', 'kdbx'],
              ),
            ],
            events: const [EventView.importChanged()],
          );
        };
        api.onReportEffect = (_) {
          api.importPhase = const ImportPhaseView.idle();
          return const ReplyView(
            changed: false,
            effects: [],
            events: [EventView.importChanged()],
          );
        };

        await mountSettingsPage(
          tester,
          initialArgument: 'vault-transfer',
          unlocked: true,
        );
        final state = tester.state<AppSettingsPageState>(
          find.byType(AppSettingsPage),
        );
        expect(state.canRequestClose, isTrue);

        await tester.tap(keyed('transfer-import-pick'));
        await tester.pump();
        expect(state.canRequestClose, isFalse);

        pickerCompleter.complete(null);
        await tester.pumpAndSettle();
        expect(state.canRequestClose, isTrue);
      },
    );

    testWidgets(
      'settings menu actions importVault and exportVault open 导入与导出 category',
      (tester) async {
        api.menuResults['import-ref'] = () =>
            const MenuResultView(action: 'importVault', reply: unchanged);
        api.menuResults['export-ref'] = () =>
            const MenuResultView(action: 'exportVault', reply: unchanged);
        final mounted = await mountSettingsPage(
          tester,
          standaloneWindow: true,
          unlocked: true,
        );
        expect(keyed('settings-detail-appearance'), findsOneWidget);

        mounted.events!.success({
          'event': 'menuSelected',
          'item': 'import-ref',
        });
        await tester.pumpAndSettle();
        expect(keyed('settings-detail-transfer'), findsOneWidget);

        await tester.tap(keyed('settings-category-appearance'));
        await tester.pumpAndSettle();
        expect(keyed('settings-detail-appearance'), findsOneWidget);

        mounted.events!.success({
          'event': 'menuSelected',
          'item': 'export-ref',
        });
        await tester.pumpAndSettle();
        expect(keyed('settings-detail-transfer'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  });
}
