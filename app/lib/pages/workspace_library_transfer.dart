import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../src/rust/api/session_views.dart';
import '../src/rust/api/workspace_save.dart';
import '../src/rust/api/workspace_transfer.dart';
import '../theme/theme.dart';
import '../ui/ui.dart';
import 'access_feedback.dart';
import 'workspace_library_transfer_actions.dart';
import 'workspace_library_transfer_dialogs.dart';
import 'workspace_library_transfer_feedback.dart';
import 'workspace_library_transfer_views.dart';

export 'workspace_library_transfer_feedback.dart';

/// Vault import and export controls inside Library Settings.
class WorkspaceLibraryTransfer extends StatefulWidget {
  const WorkspaceLibraryTransfer({
    super.key,
    required this.session,
    required this.compact,
    required this.writable,
    required this.host,
    required this.onRefresh,
    this.saveBlock,
    this.onBusyChanged,
  });

  final String session;
  final bool compact;
  final bool writable;
  final EffectHost host;
  final VoidCallback onRefresh;
  final SaveBlockKindView? saveBlock;
  final ValueChanged<bool>? onBusyChanged;

  @override
  State<WorkspaceLibraryTransfer> createState() =>
      _WorkspaceLibraryTransferState();
}

class _WorkspaceLibraryTransferState extends State<WorkspaceLibraryTransfer> {
  final _kdbxPassword = TextEditingController();
  final _kdbxPasswordFocus = FocusNode();
  final _pickFocus = FocusNode();
  final _exportCsvFocus = FocusNode();
  late final WorkspaceTransferController _controller;
  PopupRoute<ReplyView?>? _csvDialogRoute;

  @override
  void initState() {
    super.initState();
    _controller = WorkspaceTransferController(
      host: widget.host,
      session: widget.session,
      writable: widget.writable,
      hasSaveBlock: widget.saveBlock != null,
      onRefresh: widget.onRefresh,
      onBusyChanged: widget.onBusyChanged,
      onToast: _showToast,
      onFocusPick: () => _focusAfterLayout(_pickFocus),
      onFocusPassword: () => _focusAfterLayout(_kdbxPasswordFocus),
      onClearPassword: _kdbxPassword.clear,
    )..addListener(_onChanged);
    if (_controller.isBusy) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _controller.syncInitialBusy();
      });
    }
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  void _showToast(String message, KToastTone tone) {
    if (mounted) showToast(context, message, tone: tone);
  }

  void _focusAfterLayout(FocusNode node) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && node.context != null && node.canRequestFocus) {
        node.requestFocus();
      }
    });
  }

  void _dismissCsvDialog() {
    final route = _csvDialogRoute;
    _csvDialogRoute = null;
    if (route == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final nav = route.navigator;
      if (route.isActive && nav != null && nav.mounted) {
        nav.removeRoute(route);
      }
    });
  }

  @override
  void didUpdateWidget(WorkspaceLibraryTransfer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session) _dismissCsvDialog();
    if (oldWidget.session != widget.session ||
        oldWidget.writable != widget.writable ||
        oldWidget.saveBlock != widget.saveBlock) {
      _controller.updateContext(
        session: widget.session,
        writable: widget.writable,
        hasSaveBlock: widget.saveBlock != null,
      );
      if (oldWidget.session != widget.session) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _controller.syncInitialBusy();
        });
      }
    }
  }

  @override
  void dispose() {
    _dismissCsvDialog();
    _controller
      ..removeListener(_onChanged)
      ..dispose();
    _kdbxPassword.clear();
    _kdbxPassword.dispose();
    _kdbxPasswordFocus.dispose();
    _pickFocus.dispose();
    _exportCsvFocus.dispose();
    super.dispose();
  }

  Future<void> _exportKdbx() async {
    if (!_controller.canExport) return;
    await _controller.executeExport(
      ExportFormatView.kdbx,
      (session) =>
          workspaceExportVault(session: session, format: ExportFormatView.kdbx),
    );
  }

  Future<void> _exportCsv() async {
    if (!_controller.canExport) return;
    final session = widget.session;
    final navigator = Navigator.of(context);
    final route = confirmationRoute<ReplyView?>(
      context,
      cancelled: null,
      barrierDismissible: false,
      barrierLabel: '关闭 CSV 导出确认',
      sheetTransition: MediaQuery.sizeOf(context).width < KBreakpoint.medium,
      builder: (close) => CsvExportConfirmationDialog(
        onClose: close,
        onSubmitPassword: (password, onInlineError) {
          try {
            return workspaceExportVault(
              session: session,
              format: ExportFormatView.csv,
              currentPassword: password,
            );
          } on TransferApiErrorView catch (error) {
            onInlineError(transferApiErrorText(error));
            return null;
          } on Object {
            onInlineError(kTransferGenericErrorText);
            return null;
          }
        },
      ),
    );
    _csvDialogRoute = route;
    ReplyView? reply;
    try {
      reply = await navigator.push<ReplyView?>(route);
    } finally {
      if (identical(_csvDialogRoute, route)) _csvDialogRoute = null;
    }
    if (!mounted || widget.session != session) return;
    if (reply == null) {
      _focusAfterLayout(_exportCsvFocus);
      return;
    }
    await _controller.executeExport(ExportFormatView.csv, (_) => reply!);
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final status =
        _controller.status ??
        TransferStatusView(
          importPhase: const ImportPhaseView.idle(),
          exportPhase: ExportPhaseView.idle,
          canImport: widget.writable && widget.saveBlock == null,
          canExport: true,
          exportBusy: false,
        );
    final (credError, isPasswordError) = _controller.resolveCredentialsError();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TransferImportSection(
          compact: widget.compact,
          phase: status.importPhase,
          canImport: _controller.canImport,
          writable: widget.writable,
          hasSaveBlock: widget.saveBlock != null,
          pickingOrReading:
              _controller.activeImportOp == TransferImportOp.pickFile,
          unlocking: _controller.activeImportOp == TransferImportOp.unlockKdbx,
          cancelling: _controller.activeImportOp == TransferImportOp.cancel,
          saving: _controller.committing,
          lastReady: _controller.lastReady,
          pickFocusNode: _pickFocus,
          passwordController: _kdbxPassword,
          passwordFocusNode: _kdbxPasswordFocus,
          revealPassword: _controller.revealKdbxPassword,
          credentialsError: credError,
          isPasswordError: isPasswordError,
          formatSourceLabel: importFormatSourceLabel,
          onPickFile: _controller.pickImportFile,
          onPasswordChanged: _controller.onPasswordEdited,
          onToggleRevealPassword: _controller.toggleRevealKdbxPassword,
          onPickKeyFile: _controller.pickKeyFile,
          onClearKeyFile: _controller.clearKeyFile,
          onUnlockKdbx: () => _controller.unlockKdbx(_kdbxPassword.text),
          onCancelImport: _controller.cancelImport,
          onConfirmImport: _controller.confirmImport,
        ),
        SizedBox(height: ui.touch ? KSpace.xl : KSpace.lg),
        TransferExportSection(
          compact: widget.compact,
          canExport: _controller.canExport,
          exportBusy: status.exportBusy || _controller.exportingFormat != null,
          exportingFormat: _controller.exportingFormat,
          exportCsvFocusNode: _exportCsvFocus,
          onExportKdbx: _exportKdbx,
          onExportCsv: _exportCsv,
        ),
      ],
    );
  }
}
