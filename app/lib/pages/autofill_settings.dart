import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../platform/android_fill_bridge.dart';
import '../src/rust/api/autofill.dart';
import '../src/rust/api/session_views.dart';
import '../theme/theme.dart';
import '../ui/ui.dart';
import 'app_settings_detail_pane.dart' show SettingsNote;

class AutofillSettings extends StatefulWidget {
  const AutofillSettings({
    super.key,
    required this.host,
    required this.onBusyChanged,
    this.androidBridge = const AndroidFillBridge(),
  });

  final EffectHost host;
  final ValueChanged<bool> onBusyChanged;
  final AndroidFillBridge androidBridge;

  @override
  State<AutofillSettings> createState() => _AutofillSettingsState();
}

class _AutofillSettingsState extends State<AutofillSettings> {
  final _enabledFocus = FocusNode();
  final _confirmation = KConfirmationController();
  bool _running = false;
  String? _feedback;
  late AutofillView _view;
  late final StreamSubscription<void> _changes;
  late final StreamSubscription<EventView> _events;

  @override
  void initState() {
    super.initState();
    _view = autofillView();
    _changes = widget.host.changes.listen((_) => _refresh());
    _events = widget.host.events.listen((_) => _refresh());
  }

  void _refresh() {
    if (mounted) setState(() => _view = autofillView());
  }

  @override
  void dispose() {
    unawaited(_changes.cancel());
    unawaited(_events.cancel());
    _enabledFocus.dispose();
    _confirmation.dispose();
    super.dispose();
  }

  Future<void> _run(Future<ReplyView> Function() action) async {
    if (_running || _view.busy) return;
    final onBusyChanged = widget.onBusyChanged;
    setState(() {
      _running = true;
      _feedback = null;
    });
    onBusyChanged(true);
    try {
      final reply = await action();
      if (!mounted) return;
      await widget.host.run(reply);
    } on Object {
      if (mounted) {
        setState(() => _feedback = '未能更新自动填充设置。');
      }
    } finally {
      onBusyChanged(false);
      if (mounted) {
        setState(() {
          _running = false;
          _view = autofillView();
        });
      }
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
    if (defaultTargetPlatform == TargetPlatform.android) {
      return _AndroidAutofillSettings(bridge: widget.androidBridge);
    }
    final ui = KUi.of(context);
    final view = _view;
    final busy = _running || view.busy;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildServiceSection(view, busy),
        SizedBox(height: ui.touch ? KSpace.xl : KSpace.lg),
        _buildClientsSection(view, busy),
        if (_feedback case final message?) _AutofillFeedback(message: message),
      ],
    );
  }

  Widget _buildServiceSection(AutofillView view, bool busy) {
    final status = busy
        ? '正在更新自动填充服务…'
        : view.enabled && !view.listening
        ? '自动填充服务尚未启动。'
        : null;
    return SettingsSection(
      title: 'Chrome 自动填充',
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
                : (enabled) => _run(() => autofillSetEnabled(enabled: enabled)),
          ),
          if (view.issue case final issue?)
            SettingsActionRow(
              title: _issueText(issue),
              actions: [
                KButton(
                  '重试',
                  key: const Key('autofill-retry'),
                  kind: KButtonKind.neutral,
                  capsule: true,
                  onPressed: busy
                      ? null
                      : () => _run(
                          () => autofillSetEnabled(enabled: view.enabled),
                        ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildClientsSection(AutofillView view, bool busy) => SettingsSection(
    title: '已授权的浏览器',
    child: SettingsRows(
      children: [
        if (view.clientIds.isEmpty)
          SettingsNote(
            !view.listening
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
  );

  String _issueText(AutofillIssueView issue) => switch (issue) {
    AutofillIssueView.secureStore => '无法访问系统安全存储。',
    AutofillIssueView.connection => '无法连接自动填充服务。',
  };
}

class _AndroidAutofillSettings extends StatefulWidget {
  const _AndroidAutofillSettings({required this.bridge});

  final AndroidFillBridge bridge;

  @override
  State<_AndroidAutofillSettings> createState() =>
      _AndroidAutofillSettingsState();
}

class _AndroidAutofillSettingsState extends State<_AndroidAutofillSettings> {
  late final AppLifecycleListener _lifecycle;
  AndroidFillStatus? _status;
  String? _feedback;
  bool _loaded = false;
  bool _opening = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _refresh, onShow: _refresh);
    unawaited(_refresh());
  }

  @override
  void didUpdateWidget(_AndroidAutofillSettings oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bridge != widget.bridge) {
      unawaited(_refresh());
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final gen = ++_generation;
    final status = await widget.bridge.getSystemFillStatus();
    if (!mounted || gen != _generation) return;
    setState(() {
      _status = status;
      _loaded = true;
      if (status?.autofillEnabled == true) _feedback = null;
    });
  }

  Future<void> _openSystemSettings() async {
    if (_opening) return;
    setState(() {
      _opening = true;
      _feedback = null;
    });
    var opened = false;
    try {
      opened = await widget.bridge.openSystemFillSettings();
    } on Object {
      opened = false;
    } finally {
      if (mounted) {
        setState(() {
          _opening = false;
          if (!opened) {
            _feedback = '未能打开系统自动填充设置，请在系统设置中手动开启。';
          }
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    final statusLabel = !_loaded
        ? '正在读取系统自动填充状态…'
        : status == null
        ? '暂无法读取系统自动填充状态。'
        : status.autofillEnabled
        ? '已设为系统自动填充服务'
        : '未设为系统自动填充服务';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSection(
          title: '系统自动填充',
          child: SettingsRows(
            children: [
              SettingsActionRow(
                key: const Key('android-autofill-status'),
                title: statusLabel,
                subtitle: '支持系统自动填充与凭据管理器，仅只读填充密码。',
                actions: [
                  KButton(
                    '系统设置…',
                    key: const Key('android-autofill-open-settings'),
                    kind: KButtonKind.neutral,
                    capsule: true,
                    busy: _opening,
                    onPressed: _opening ? null : _openSystemSettings,
                  ),
                ],
              ),
            ],
          ),
        ),
        if (_feedback case final message?) _AutofillFeedback(message: message),
      ],
    );
  }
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
    return SettingsActionRow(
      title: label,
      actions: [
        KButton(
          '撤销',
          key: ValueKey('autofill-revoke-$id'),
          focusNode: _revokeFocus,
          kind: KButtonKind.neutral,
          capsule: true,
          onPressed: onRevoke == null
              ? null
              : () => onRevoke(id, label, _revokeFocus),
        ),
      ],
    );
  }
}

class _AutofillFeedback extends StatelessWidget {
  const _AutofillFeedback({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return Padding(
      key: const Key('autofill-settings-feedback'),
      padding: const EdgeInsets.symmetric(vertical: KSpace.md),
      child: Semantics(
        liveRegion: true,
        child: Text(
          message,
          style: ui.style(ui.type.body, color: ui.colors.error),
        ),
      ),
    );
  }
}
