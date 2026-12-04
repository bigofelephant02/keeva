import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../src/rust/api/autofill.dart';
import '../src/rust/api/session.dart';
import '../theme/theme.dart';
import '../ui/settings_section.dart';
import '../ui/ui.dart';

const _chromeDirectory =
    '~/Library/Application Support/Google/Chrome/NativeMessagingHosts/';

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
  final _directoryFocus = FocusNode();
  final _enabledFocus = FocusNode();
  final _confirmation = KConfirmationController();
  bool _running = false;

  @override
  void dispose() {
    _directoryFocus.dispose();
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

  Future<void> _directory(bool authorized) async {
    final confirmed = await _confirmation.ask(
      context,
      title: authorized ? '撤销 Chrome 清单目录授权？' : '授权 Chrome 清单目录？',
      subject: _chromeDirectory,
      detail: authorized ? '重新授权后可继续自动填充。' : '在系统面板中选择此目录，供 Keelune 写入连接清单。',
      action: authorized ? '撤销授权' : '授权此目录',
      danger: authorized,
    );
    if (!mounted) return;
    if (confirmed) {
      await _run(
        authorized ? autofillRevokeDirectory : autofillAuthorizeDirectory,
      );
    }
    if (!mounted) return;
    restoreSettingsFocus(context, [_directoryFocus, _enabledFocus]);
  }

  Future<void> _revokeClient(String id, String label, FocusNode trigger) async {
    final confirmed = await _confirmation.ask(
      context,
      title: '撤销此客户端的配对？',
      subject: label,
      detail: '此客户端须重新配对才能请求填充。',
      action: '撤销配对',
      danger: true,
    );
    if (!mounted) return;
    if (confirmed) await _run(() => autofillRevokeClient(id: id));
    if (!mounted) return;
    restoreSettingsFocus(context, [trigger, _directoryFocus, _enabledFocus]);
  }

  Future<void> _retry(AutofillView view) {
    if (view.issue is AutofillIssueView_Directory &&
        view.enabled &&
        !view.authorized) {
      return _directory(false);
    }
    return _run(() => autofillSetEnabled(enabled: view.enabled));
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final view = autofillView();
    final busy = _running || view.busy;
    final status = switch ((view.enabled, view.authorized, view.listening)) {
      (_, _, _) when busy => '正在更新本机连接服务…',
      (_, _, true) => '本机连接服务已启动。',
      (false, _, _) => '本机连接服务已停止。',
      (true, false, _) => '请授权 Chrome 清单目录。',
      _ => '本机连接服务尚未启动。',
    };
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
              _AutofillRow(
                title: 'Chrome 清单目录',
                detail:
                    '${view.authorized ? '已授权' : '待授权'} · $_chromeDirectory',
                action: KButton(
                  view.authorized ? '撤销授权' : '授权目录',
                  key: const Key('autofill-directory'),
                  focusNode: _directoryFocus,
                  kind: KButtonKind.neutral,
                  onPressed: busy || (!view.authorized && !view.enabled)
                      ? null
                      : () => _directory(view.authorized),
                ),
              ),
              if (view.issue case final issue?)
                _AutofillRow(
                  title: _issueText(issue),
                  action: KButton(
                    '重试',
                    key: const Key('autofill-retry'),
                    kind: KButtonKind.neutral,
                    onPressed: busy ? null : () => _retry(view),
                  ),
                ),
            ],
          ),
        ),
        SizedBox(height: ui.touch ? KSpace.xl : KSpace.lg),
        SettingsSection(
          title: '扩展客户端',
          child: SettingsRows(
            children: [
              if (view.clientIds.isEmpty)
                _AutofillRow(
                  title: !view.listening
                      ? '启动本机服务后可查看已配对的客户端。'
                      : view.issue is AutofillIssueView_SecureStore || view.busy
                      ? '已配对的客户端列表暂不可用。'
                      : '暂无已配对的客户端。',
                ),
              for (final id in view.clientIds)
                _PairedClientRow(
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
    AutofillIssueView_Directory(:final error) => switch (error) {
      FileErrorView.invalidReference => '目录授权已失效，请重新选择 Chrome 清单目录。',
      FileErrorView.notFound => '找不到 Chrome 清单目录。',
      FileErrorView.permissionDenied => '没有权限访问 Chrome 清单目录。',
      FileErrorView.alreadyExists => '目标清单已存在。',
      FileErrorView.outcomeUncertain => '无法确认清单操作结果。',
      FileErrorView.unsupported => '此系统不支持清单目录操作。',
      _ => '无法更新 Chrome 连接清单。',
    },
    AutofillIssueView_SecureStore() => '无法访问本机安全存储。',
    AutofillIssueView_Connection() => '无法连接本机自动填充服务。',
  };
}

class _PairedClientRow extends StatefulWidget {
  const _PairedClientRow({super.key, required this.id, required this.onRevoke});

  final String id;
  final void Function(String id, String label, FocusNode trigger)? onRevoke;

  @override
  State<_PairedClientRow> createState() => _PairedClientRowState();
}

class _PairedClientRowState extends State<_PairedClientRow> {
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
      detail: '已配对',
      action: KButton(
        '撤销配对',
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
  const _AutofillRow({required this.title, this.detail, this.action});
  final String title;
  final String? detail;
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
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: ui.style(KTypeTokens.settingsRowTitle)),
                  if (detail != null)
                    Text(
                      detail!,
                      style: ui.style(
                        KTypeTokens.settingsRowSubtitle,
                        color: ui.colors.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
            ?action,
          ],
        ),
      ),
    );
  }
}
