import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../src/rust/api/autofill.dart';
import '../src/rust/api/session.dart';
import '../theme/theme.dart';
import '../ui/settings_section.dart';
import '../ui/ui.dart';

class AutofillSettings extends StatefulWidget {
  const AutofillSettings({
    super.key,
    required this.host,
    required this.onBusyChanged,
  });

  final EffectHost host;
  final ValueChanged<bool> onBusyChanged;

  @override
  State<AutofillSettings> createState() => _AutofillSettingsState();
}

class _AutofillSettingsState extends State<AutofillSettings> {
  final _enabledFocus = FocusNode();
  final _confirmation = KConfirmationController();
  bool _running = false;

  @override
  void dispose() {
    _enabledFocus.dispose();
    _confirmation.dispose();
    super.dispose();
  }

  Future<void> _run(ReplyView Function() action) async {
    if (_running || autofillView().busy) return;
    final onBusyChanged = widget.onBusyChanged;
    setState(() => _running = true);
    onBusyChanged(true);
    try {
      await widget.host.run(action());
    } finally {
      if (mounted) setState(() => _running = false);
      onBusyChanged(false);
    }
  }

  Future<void> _revokeClient(String id, String label, FocusNode trigger) async {
    final confirmed = await _confirmation.ask(
      context,
      title: '撤销此浏览器的授权？',
      subject: label,
      detail: '此浏览器需要重新授权才能请求自动填充。',
      action: '撤销授权',
      danger: true,
    );
    if (!mounted) return;
    if (confirmed) await _run(() => autofillRevokeClient(id: id));
    if (!mounted) return;
    restoreSettingsFocus(context, [trigger, _enabledFocus]);
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final view = autofillView();
    final busy = _running || view.busy;
    final status = busy
        ? '正在更新自动填充服务…'
        : view.enabled && !view.listening
        ? '自动填充服务尚未启动。'
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSection(
          title: 'macOS 上的 Chrome',
          child: SettingsRows(
            children: [
              KSwitchRow(
                key: const Key('autofill-enabled'),
                focusNode: _enabledFocus,
                fill: Colors.transparent,
                title: '启用自动填充',
                subtitle: status,
                value: view.enabled,
                onChanged: busy
                    ? null
                    : (enabled) =>
                          _run(() => autofillSetEnabled(enabled: enabled)),
              ),
              if (view.issue case final issue?)
                _AutofillRow(
                  title: _issueText(issue),
                  action: KButton(
                    '重试',
                    key: const Key('autofill-retry'),
                    kind: KButtonKind.neutral,
                    onPressed: busy
                        ? null
                        : () => _run(
                            () => autofillSetEnabled(enabled: view.enabled),
                          ),
                  ),
                ),
            ],
          ),
        ),
        SizedBox(height: ui.touch ? KSpace.xl : KSpace.lg),
        SettingsSection(
          title: '已授权的浏览器',
          child: SettingsRows(
            children: [
              if (view.clientIds.isEmpty)
                _AutofillRow(
                  title: !view.listening
                      ? '启动自动填充服务后可查看已授权的浏览器。'
                      : view.issue == AutofillIssueView.secureStore || view.busy
                      ? '已授权的浏览器列表暂不可用。'
                      : '暂无已授权的浏览器。',
                ),
              for (final id in view.clientIds)
                _AuthorizedBrowserRow(
                  key: ValueKey(id),
                  id: id,
                  onRevoke: busy ? null : _revokeClient,
                ),
            ],
          ),
        ),
      ],
    );
  }

  String _issueText(AutofillIssueView issue) => switch (issue) {
    AutofillIssueView.secureStore => '无法访问系统钥匙串。',
    AutofillIssueView.connection => '无法连接自动填充服务。',
  };
}

class _AuthorizedBrowserRow extends StatefulWidget {
  const _AuthorizedBrowserRow({
    super.key,
    required this.id,
    required this.onRevoke,
  });

  final String id;
  final void Function(String id, String label, FocusNode trigger)? onRevoke;

  @override
  State<_AuthorizedBrowserRow> createState() => _AuthorizedBrowserRowState();
}

class _AuthorizedBrowserRowState extends State<_AuthorizedBrowserRow> {
  final _revokeFocus = FocusNode();

  @override
  void dispose() {
    _revokeFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.id;
    final abbreviation = id.length <= 8 ? id : id.substring(0, 8);
    final label = 'Chrome 扩展 · $abbreviation';
    final onRevoke = widget.onRevoke;
    return _AutofillRow(
      title: label,
      action: KButton(
        '撤销授权',
        key: ValueKey('autofill-revoke-$id'),
        focusNode: _revokeFocus,
        kind: KButtonKind.neutral,
        onPressed: onRevoke == null
            ? null
            : () => onRevoke(id, label, _revokeFocus),
      ),
    );
  }
}

class _AutofillRow extends StatelessWidget {
  const _AutofillRow({required this.title, this.action});
  final String title;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: ui.metrics.settingsRow),
      child: Padding(
        padding: ui.settingsRowPadding,
        child: Row(
          spacing: KSpace.md,

          children: [
            Expanded(
              child: Text(title, style: ui.style(KTypeTokens.settingsRowTitle)),
            ),
            ?action,
          ],
        ),
      ),
    );
  }
}
