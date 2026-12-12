import 'package:material_ui/material_ui.dart';

import '../src/rust/api/session_views.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';

/// Confirmation dialog warning about plaintext CSV exposure and verifying the master password.
class CsvExportConfirmationDialog extends StatefulWidget {
  const CsvExportConfirmationDialog({
    super.key,
    required this.onSubmitPassword,
    required this.onClose,
  });

  final ReplyView? Function(String password, ValueChanged<String> onInlineError)
  onSubmitPassword;
  final ValueChanged<ReplyView?> onClose;

  @override
  State<CsvExportConfirmationDialog> createState() =>
      _CsvExportConfirmationDialogState();
}

class _CsvExportConfirmationDialogState
    extends State<CsvExportConfirmationDialog> {
  final _password = TextEditingController();
  final _passwordFocus = FocusNode();
  bool _reveal = false;
  String? _error;

  @override
  void dispose() {
    _password.clear();
    _password.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  void _confirm() {
    final reply = widget.onSubmitPassword(_password.text, (message) {
      if (!mounted) return;
      setState(() => _error = message);
      _passwordFocus.requestFocus();
    });
    if (reply != null && mounted) {
      widget.onClose(reply);
    }
  }

  Widget _buildFooter(KUi ui, bool compact) {
    final cancel = KButton(
      '取消',
      key: const Key('transfer-export-csv-cancel'),
      kind: KButtonKind.neutral,
      layout: KButtonLayout.confirmation,
      onPressed: () => widget.onClose(null),
    );
    final action = KButton(
      '导出明文 CSV',
      key: const Key('transfer-export-csv-confirm'),
      kind: KButtonKind.primary,
      layout: KButtonLayout.confirmation,
      onPressed: _confirm,
    );
    if (!compact) {
      return Wrap(
        alignment: WrapAlignment.end,
        spacing: KSpace.sm,
        runSpacing: KConfirm.stackGap,
        children: [cancel, action],
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final slotWidth = (constraints.maxWidth - KSpace.sm) / 2;
        final labelBudget = slotWidth - 2 * KSpace.lg;
        final style = ui.style(ui.type.confirmAction);
        final scaler = MediaQuery.textScalerOf(context);
        final direction = Directionality.of(context);
        bool fits(String text) {
          final painter = TextPainter(
            text: TextSpan(text: text, style: style),
            textDirection: direction,
            textScaler: scaler,
            maxLines: 1,
          )..layout(maxWidth: labelBudget);
          final ok = !painter.didExceedMaxLines;
          painter.dispose();
          return ok;
        }

        if (labelBudget > 0 && fits('取消') && fits('导出明文 CSV')) {
          return Row(
            spacing: KSpace.sm,
            children: [
              Expanded(child: cancel),
              Expanded(child: action),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: KConfirm.stackGap,
          children: [action, cancel],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final compact = MediaQuery.sizeOf(context).width < KBreakpoint.medium;
    return KDialogShell(
      key: const Key('transfer-export-csv-dialog'),
      title: '导出明文 CSV？',
      compact: compact,
      maxWidth: KLayout.dialogMax,
      showClose: false,
      onClose: () => widget.onClose(null),
      footer: _buildFooter(ui, compact),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: KSpace.fieldGap,
        children: [
          Container(
            key: const Key('transfer-export-csv-warning'),
            padding: const EdgeInsets.all(KSpace.md),
            decoration: BoxDecoration(
              color: ui.colors.orangeC,
              borderRadius: BorderRadius.circular(KRadius.control),
            ),
            child: Text(
              'CSV 文件不加密，会以明文保存密码。回收站、附件和历史版本不会包含在内。',
              style: ui.style(ui.type.control, color: ui.colors.onOrangeC),
            ),
          ),
          KField(
            label: '主密码',
            fieldKey: const Key('transfer-export-csv-password'),
            controller: _password,
            focusNode: _passwordFocus,
            sensitive: true,
            obscure: !_reveal,
            autofocus: true,
            reserveValidationSpace: false,
            error: _error,
            trailing: KIconAction(
              key: const Key('transfer-export-csv-password-toggle'),
              glyph: _reveal ? Glyph.eyeOff : Glyph.eye,
              label: _reveal ? '隐藏主密码' : '显示主密码',
              onPressed: () => setState(() => _reveal = !_reveal),
            ),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            onSubmitted: (_) => _confirm(),
          ),
        ],
      ),
    );
  }
}
