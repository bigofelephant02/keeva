import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../src/rust/api/diagnostics.dart';
import '../src/rust/api/session_views.dart';
import '../theme/theme.dart';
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
  bool _feedbackError = false;
  bool _exporting = false;
  bool _toggling = false;
  bool _clearing = false;
  bool _reportedBusy = false;
  final _clearFocus = FocusNode();
  final _recordingFocus = FocusNode();
  final _confirmation = KConfirmationController();

  bool get _busy => _exporting || _toggling || _clearing;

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

  void _syncBusy() {
    final busy = _busy;
    if (busy == _reportedBusy) return;
    _reportedBusy = busy;
    widget.onBusyChanged(busy);
  }

  void _refresh() {
    if (mounted) setState(() => _status = diagnosticStatus());
  }

  Future<void> _toggle(bool enabled) async {
    if (_busy) return;
    setState(() {
      _toggling = true;
      _feedback = null;
      _feedbackError = false;
    });
    _syncBusy();
    var persisted = false;
    try {
      persisted = await setDiagnosticLoggingEnabled(enabled: enabled);
      if (!mounted) return;
      setState(() {
        _feedback = persisted ? null : '未能保存诊断日志设置。';
        _feedbackError = !persisted;
        _status = diagnosticStatus();
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _feedback = '未能保存诊断日志设置。';
        _feedbackError = true;
        _status = diagnosticStatus();
      });
    } finally {
      _toggling = false;
      _syncBusy();
      if (mounted) setState(() {});
    }
    if (persisted && mounted) {
      await widget.host.notifyChanged();
    }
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
    if (_busy || !_status.canExport) return;
    setState(() {
      _exporting = true;
      _feedback = null;
      _feedbackError = false;
    });
    _syncBusy();
    try {
      await widget.host.run(exportDiagnosticLogs());
      if (!mounted) return;
      final status = diagnosticStatus();
      final (feedback, isError) = switch (status.lastExport) {
        DiagnosticExportOutcomeView_Succeeded() => ('已导出诊断日志。', false),
        DiagnosticExportOutcomeView_Cancelled() => (null, false),
        DiagnosticExportOutcomeView_OutcomeUncertain() ||
        null => ('无法确认导出结果，请检查目标文件。', true),
        DiagnosticExportOutcomeView_Failed(:final field0) => (
          _exportError(field0),
          true,
        ),
      };
      setState(() {
        _status = status;
        _feedback = feedback;
        _feedbackError = isError;
      });
    } on DiagnosticExportErrorView catch (error) {
      if (!mounted) return;
      setState(() {
        _status = diagnosticStatus();
        _feedback = _exportError(error);
        _feedbackError = true;
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _status = diagnosticStatus();
        _feedback = '未能导出诊断日志。';
        _feedbackError = true;
      });
    } finally {
      _exporting = false;
      _syncBusy();
      if (mounted) {
        setState(() {});
        unawaited(widget.host.notifyChanged());
      }
    }
  }

  Future<void> _clear() async {
    if (_busy || !_status.canClear) return;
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
    setState(() {
      _clearing = true;
      _feedback = null;
      _feedbackError = false;
    });
    _syncBusy();
    try {
      await clearDiagnosticLogs();
      if (!mounted) return;
      setState(() {
        _feedback = null;
        _feedbackError = false;
        _status = diagnosticStatus();
      });
    } on DiagnosticClearErrorView catch (error) {
      if (!mounted) return;
      setState(() {
        _feedback = error == DiagnosticClearErrorView.busy
            ? '日志操作正在进行，请稍后重试。'
            : '未能清除全部诊断日志。';
        _feedbackError = true;
        _status = diagnosticStatus();
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _feedback = '未能清除全部诊断日志。';
        _feedbackError = true;
        _status = diagnosticStatus();
      });
    } finally {
      _clearing = false;
      _syncBusy();
      if (mounted) {
        setState(() {});
        // A failed clear can still have removed some of the retained files.
        unawaited(widget.host.notifyChanged());
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final canExport = !_busy && _status.canExport;
    final canClear = !_busy && _status.canClear;
    final retainedTitle = _status.clearing || _clearing
        ? '正在清除诊断日志…'
        : switch (_status.hasLogs) {
            true => '已有诊断日志',
            false => '暂无诊断日志',
            null => '无法读取本机诊断日志。',
          };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSection(
          title: '诊断日志',
          child: SettingsRows(
            children: [
              KSwitchRow(
                key: const Key('diagnostics-enabled'),
                focusNode: _recordingFocus,
                fill: Colors.transparent,
                title: '记录诊断日志',
                subtitle: '仅存于本机，不含密码与路径。',
                value: _status.enabled,
                onChanged: _busy ? null : _toggle,
              ),
              SettingsActionRow(
                title: retainedTitle,
                actions: [
                  KButton(
                    '导出…',
                    key: const Key('diagnostics-export'),
                    kind: KButtonKind.neutral,
                    capsule: true,
                    busy: _exporting || _status.exportInProgress,
                    onPressed: canExport ? _export : null,
                  ),
                  KButton(
                    '清除',
                    key: const Key('diagnostics-clear'),
                    focusNode: _clearFocus,
                    kind: KButtonKind.neutral,
                    capsule: true,
                    busy: _clearing || _status.clearing,
                    onPressed: canClear ? _clear : null,
                  ),
                ],
              ),
            ],
          ),
        ),
        if (_feedback case final message?) _buildFeedback(ui, message),
      ],
    );
  }

  Widget _buildFeedback(KUi ui, String message) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: KSpace.md),
      child: Semantics(
        liveRegion: true,
        child: Text(
          message,
          style: ui.style(
            ui.type.body,
            color: _feedbackError
                ? ui.colors.error
                : ui.colors.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
