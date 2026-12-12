import 'package:material_ui/material_ui.dart';

import '../src/rust/api/workspace_transfer.dart';
import '../theme/theme.dart';
import '../ui/ui.dart';
import 'workspace_library_transfer_cards.dart';

/// Import section displaying idle/busy picker trigger, KDBX credentials form, or ready preview.
class TransferImportSection extends StatelessWidget {
  const TransferImportSection({
    super.key,
    required this.compact,
    required this.phase,
    required this.canImport,
    required this.writable,
    required this.hasSaveBlock,
    required this.pickingOrReading,
    required this.unlocking,
    required this.cancelling,
    required this.saving,
    required this.lastReady,
    required this.pickFocusNode,
    required this.passwordController,
    required this.passwordFocusNode,
    required this.revealPassword,
    required this.credentialsError,
    required this.isPasswordError,
    required this.formatSourceLabel,
    required this.onPickFile,
    required this.onPasswordChanged,
    required this.onToggleRevealPassword,
    required this.onPickKeyFile,
    required this.onClearKeyFile,
    required this.onUnlockKdbx,
    required this.onCancelImport,
    required this.onConfirmImport,
  });

  final bool compact;
  final ImportPhaseView phase;
  final bool canImport;
  final bool writable;
  final bool hasSaveBlock;
  final bool pickingOrReading;
  final bool unlocking;
  final bool cancelling;
  final bool saving;
  final ImportPhaseView_Ready? lastReady;
  final FocusNode pickFocusNode;
  final TextEditingController passwordController;
  final FocusNode passwordFocusNode;
  final bool revealPassword;
  final String? credentialsError;
  final bool isPasswordError;
  final String Function(ImportPreviewView preview) formatSourceLabel;
  final VoidCallback onPickFile;
  final VoidCallback onPasswordChanged;
  final VoidCallback onToggleRevealPassword;
  final VoidCallback onPickKeyFile;
  final VoidCallback onClearKeyFile;
  final VoidCallback onUnlockKdbx;
  final VoidCallback onCancelImport;
  final VoidCallback onConfirmImport;

  String _disabledMessage() {
    if (!writable) return '当前密码库为只读，无法导入。';
    if (hasSaveBlock) return '请先解决保存冲突后再导入。';
    return '请先完成当前编辑或保存后再导入。';
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final Widget content;
    Widget? extraRow;
    switch (phase) {
      case ImportPhaseView_NeedsCredentials(
        :final fileName,
        :final hasKeyFile,
        :final keyFileName,
      ):
        final editable = writable && !hasSaveBlock && !unlocking && !cancelling;
        content = Padding(
          padding: const EdgeInsets.all(KSpace.settingsCredentialCardInset),
          child: TransferNeedsCredentialsCard(
            fileName: fileName,
            hasKeyFile: hasKeyFile,
            keyFileName: keyFileName,
            editable: editable,
            unlocking: unlocking,
            canCancel: !unlocking && !cancelling,
            passwordController: passwordController,
            passwordFocusNode: passwordFocusNode,
            revealPassword: revealPassword,
            errorText: credentialsError,
            isPasswordError: isPasswordError,
            onPasswordChanged: onPasswordChanged,
            onToggleRevealPassword: onToggleRevealPassword,
            onPickKeyFile: onPickKeyFile,
            onClearKeyFile: onClearKeyFile,
            onUnlock: onUnlockKdbx,
            onCancel: onCancelImport,
          ),
        );
      case ImportPhaseView_Ready():
      case ImportPhaseView_Saving() when lastReady != null:
        final ready = phase is ImportPhaseView_Ready
            ? phase as ImportPhaseView_Ready
            : lastReady!;
        final activeSaving = saving || phase is ImportPhaseView_Saving;
        content = Padding(
          padding: const EdgeInsets.all(KSpace.settingsCredentialCardInset),
          child: TransferReadyCard(
            ready: ready,
            formatSource: formatSourceLabel(ready.preview),
            saving: activeSaving,
            canConfirm:
                writable && !hasSaveBlock && !activeSaving && !cancelling,
            canCancel: !activeSaving && !cancelling,
            onCancel: onCancelImport,
            onConfirm: onConfirmImport,
          ),
        );
      case ImportPhaseView_Saving():
        content = Padding(
          padding: ui.settingsRowPadding,
          child: Row(
            spacing: KSpace.sm,
            children: [
              const KSpinner(key: Key('transfer-import-saving-spinner')),
              Expanded(
                child: Text(
                  '正在导入并保存密码库…',
                  style: ui.style(ui.settingsRowTitle),
                ),
              ),
            ],
          ),
        );
      case ImportPhaseView_Idle() ||
          ImportPhaseView_Choosing() ||
          ImportPhaseView_Reading():
        final busy =
            pickingOrReading ||
            phase is ImportPhaseView_Choosing ||
            phase is ImportPhaseView_Reading;
        final disabledNotice = !canImport && phase is ImportPhaseView_Idle;
        content = SettingsActionRow(
          compact: compact,
          title: '从文件导入',
          subtitle: '支持 CSV、Bitwarden JSON 与 KDBX，放入新分组。',
          actions: [
            KButton(
              '选择文件…',
              key: const Key('transfer-import-pick'),
              focusNode: pickFocusNode,
              kind: KButtonKind.tonal,
              capsule: true,
              busy: busy,
              onPressed: canImport && !busy ? onPickFile : null,
            ),
          ],
        );
        if (disabledNotice) {
          extraRow = Padding(
            padding: ui.settingsRowPadding,
            child: KRemoteStatus(
              key: const Key('transfer-import-disabled-notice'),
              message: _disabledMessage(),
              error: false,
            ),
          );
        }
    }

    return SettingsSection(
      title: '导入',
      child: SettingsRows(children: [content, ?extraRow]),
    );
  }
}

/// Export section with encrypted KDBX copy and password-confirmed plaintext CSV actions.
class TransferExportSection extends StatelessWidget {
  const TransferExportSection({
    super.key,
    required this.compact,
    required this.canExport,
    required this.exportBusy,
    required this.exportingFormat,
    required this.exportCsvFocusNode,
    required this.onExportKdbx,
    required this.onExportCsv,
  });

  final bool compact;
  final bool canExport;
  final bool exportBusy;
  final ExportFormatView? exportingFormat;
  final FocusNode exportCsvFocusNode;
  final VoidCallback onExportKdbx;
  final VoidCallback onExportCsv;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final enabled = canExport && !exportBusy;
    final kdbxBusy = exportingFormat == ExportFormatView.kdbx;
    final csvBusy = exportingFormat == ExportFormatView.csv;
    return SettingsSection(
      title: '导出',
      child: SettingsRows(
        children: [
          SettingsActionRow(
            compact: compact,
            title: '加密 KDBX 副本',
            subtitle: '保留全部条目、分组、附件和历史版本。',
            actions: [
              KButton(
                '导出…',
                key: const Key('transfer-export-kdbx'),
                kind: KButtonKind.neutral,
                capsule: true,
                busy: kdbxBusy,
                onPressed: enabled ? onExportKdbx : null,
              ),
            ],
          ),
          SettingsActionRow(
            compact: compact,
            title: '明文 CSV',
            subtitle: '未加密，不含回收站、附件和历史版本，需验证主密码。',
            actions: [
              KButton(
                '导出…',
                key: const Key('transfer-export-csv'),
                focusNode: exportCsvFocusNode,
                kind: KButtonKind.neutral,
                capsule: true,
                busy: csvBusy,
                onPressed: enabled ? onExportCsv : null,
              ),
            ],
          ),
          if (exportBusy && !kdbxBusy && !csvBusy)
            Padding(
              padding: ui.settingsRowPadding,
              child: Row(
                spacing: KSpace.sm,
                children: [
                  const KSpinner(key: Key('transfer-export-busy')),
                  Expanded(
                    child: Text('正在导出…', style: ui.style(ui.settingsRowTitle)),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
