import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../src/rust/api/diagnostics.dart';
import '../src/rust/api/session.dart';
import '../theme/theme.dart';
import '../ui/settings_section.dart';
import '../ui/ui.dart';

class DiagnosticsSettings extends StatefulWidget {
  const DiagnosticsSettings({
    super.key,
    required this.host,
    required this.onBusyChanged,
  });

  final EffectHost host;
  final ValueChanged<bool> onBusyChanged;

  @override
  State<DiagnosticsSettings> createState() => _DiagnosticsSettingsState();
}

class _DiagnosticsSettingsState extends State<DiagnosticsSettings> {
  late DiagnosticStatusView _status;
  late final StreamSubscription<void> _changes;
  late final AppLifecycleListener _lifecycle;
  String? _feedback;
  bool _exporting = false;
  final _clearFocus = FocusNode();
  final _recordingFocus = FocusNode();
  final _confirmation = KConfirmationController();

  @override
  void initState() {
    super.initState();
    _status = diagnosticStatus();
    _changes = widget.host.changes.listen((_) => _refresh());
    _lifecycle = AppLifecycleListener(onShow: _refresh, onResume: _refresh);
  }

  @override
  void dispose() {
    _clearFocus.dispose();
    _recordingFocus.dispose();
    _confirmation.dispose();
    _changes.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() => _status = diagnosticStatus());
  }

  void _toggle(bool enabled) {
    final persisted = setDiagnosticLoggingEnabled(enabled: enabled);
    _feedback = persisted ? null : '未能保存诊断日志设置。';
    _refresh();
    if (persisted) unawaited(widget.host.notifyChanged());
  }

  String _exportError(DiagnosticExportErrorView error) => switch (error) {
    DiagnosticExportErrorView_NoLogs() => '没有可导出的诊断日志。',
    DiagnosticExportErrorView_Busy() => '日志操作正在进行，请稍后重试。',
    DiagnosticExportErrorView_File(field0: FileErrorView.alreadyExists) =>
      '文件已存在，请选择新的文件名。',
    DiagnosticExportErrorView_File(field0: FileErrorView.permissionDenied) =>
      '没有权限导出诊断日志。',
    _ => '未能导出诊断日志。',
  };

  Future<void> _export() async {
    if (_exporting) return;
    setState(() {
      _exporting = true;
      _feedback = null;
    });
    final onBusyChanged = widget.onBusyChanged;
    onBusyChanged(true);
    try {
      await widget.host.run(exportDiagnosticLogs());
      if (!mounted) return;
      _status = diagnosticStatus();
      _feedback = switch (_status.lastExport) {
        DiagnosticExportOutcomeView_Succeeded() => '已导出诊断日志。',
        DiagnosticExportOutcomeView_Cancelled() => null,
        DiagnosticExportOutcomeView_OutcomeUncertain() ||
        null => '无法确认导出结果，请检查目标文件。',
        DiagnosticExportOutcomeView_Failed(:final field0) => _exportError(
          field0,
        ),
      };
    } on DiagnosticExportErrorView catch (error) {
      _status = diagnosticStatus();
      _feedback = _exportError(error);
    } finally {
      if (mounted) setState(() => _exporting = false);
      onBusyChanged(false);
    }
  }

  Future<void> _clear() async {
    final confirmed = await _confirmation.ask(
      context,
      title: '清除诊断日志？',
      detail: '将删除本机保留的全部诊断日志。此操作不可撤销。',
      action: '清除日志',
      danger: true,
    );
    if (!mounted) return;
    restoreSettingsFocus(context, [_clearFocus, _recordingFocus]);
    if (!confirmed) return;
    try {
      clearDiagnosticLogs();
      _feedback = null;
    } on DiagnosticClearErrorView catch (error) {
      _feedback = error == DiagnosticClearErrorView.busy
          ? '日志操作正在进行，请稍后重试。'
          : '未能清除全部诊断日志。';
    }
    _refresh();
    // A failed clear can still have removed some of the retained files.
    unawaited(widget.host.notifyChanged());
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final canUseLogs =
        _status.hasLogs != false &&
        !_status.clearing &&
        !_status.exportInProgress &&
        !_exporting;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSection(
          title: '本地记录',
          child: SettingsRows(
            children: [
              KSwitchRow(
                key: const Key('diagnostics-enabled'),
                focusNode: _recordingFocus,
                fill: Colors.transparent,
                title: '记录诊断日志',
                subtitle: '仅在本机记录，不含密码、文件名与路径。',
                value: _status.enabled,
                onChanged: _toggle,
              ),
            ],
          ),
        ),
        SizedBox(height: ui.touch ? KSpace.xl : KSpace.lg),
        SettingsSection(
          title: '已保留的日志',
          child: SettingsRows(
            children: [
              Builder(
                builder: (context) {
                  final compact =
                      MediaQuery.sizeOf(context).width < KBreakpoint.medium;
                  final statusText = Text(
                    _status.clearing
                        ? '正在清除诊断日志…'
                        : switch (_status.hasLogs) {
                            true => '已有诊断日志',
                            false => '暂无诊断日志',
                            null => '无法读取本机诊断日志。',
                          },
                    style: ui.style(ui.settingsRowTitle),
                  );
                  final actions = Wrap(
                    spacing: KSpace.sm,
                    runSpacing: KSpace.sm,
                    children: [
                      KButton(
                        '导出日志…',
                        key: const Key('diagnostics-export'),
                        kind: KButtonKind.neutral,
                        onPressed: canUseLogs ? _export : null,
                      ),
                      KButton(
                        '清除日志',
                        key: const Key('diagnostics-clear'),
                        focusNode: _clearFocus,
                        kind: KButtonKind.neutral,
                        onPressed: canUseLogs ? _clear : null,
                      ),
                    ],
                  );
                  return ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: ui.metrics.settingsRow,
                    ),
                    child: Padding(
                      padding: ui.settingsRowPadding,
                      child: compact
                          ? Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              spacing: KSpace.md,
                              children: [statusText, actions],
                            )
                          : OverflowBar(
                              alignment: MainAxisAlignment.spaceBetween,
                              spacing: KSpace.md,
                              overflowSpacing: KSpace.sm,
                              children: [statusText, actions],
                            ),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
        if (_feedback case final message?)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: KSpace.md),
            child: Semantics(
              liveRegion: true,
              child: Text(
                message,
                style: ui.style(
                  ui.type.body,
                  color: ui.colors.onSurfaceVariant,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
