import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../platform/android_fill_bridge.dart';
import '../src/rust/api/autofill.dart';
import '../src/rust/api/session_views.dart';
import '../src/rust/api/ui.dart';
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

  Future<void> _run(Future<CommandResultView> Function() action) async {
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
        setState(() => _feedback = '更新自动填充设置失败');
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
      title: '撤销浏览器授权？',
      subject: label,
      detail: '撤销后需重新授权',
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
        ? '正在更新…'
        : view.enabled && !view.listening
        ? '服务未启动'
        : null;
    return SettingsSection(
      title: 'Chrome 扩展',
      child: SettingsRows(
        children: [
          KSwitchRow(
            key: const Key('autofill-enabled'),
            focusNode: _enabledFocus,
            fill: Colors.transparent,
            title: '开启',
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
    title: '已授权浏览器',
    child: SettingsRows(
      children: [
        if (view.clientIds.isEmpty)
          SettingsNote(
            !view.enabled
                ? '开启后显示'
                : view.issue == AutofillIssueView.secureStore
                ? '无法访问系统安全存储'
                : !view.listening
                ? '服务未启动，请重试'
                : view.busy
                ? '正在刷新…'
                : '暂无已授权扩展',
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
    AutofillIssueView.secureStore => '无法访问系统安全存储',
    AutofillIssueView.connection => '无法连接自动填充服务',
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
            _feedback = '无法打开，请在系统设置中开启';
          }
        });
      }
    }
  }

  Future<void> _openChromeSettings() async {
    if (_opening) return;
    setState(() {
      _opening = true;
      _feedback = null;
    });
    var opened = false;
    try {
      opened = await widget.bridge.openSystemFillSettings(
        target: 'chrome',
        packageName: _status?.chromePackage,
      );
    } on Object {
      opened = false;
    } finally {
      if (mounted) {
        setState(() {
          _opening = false;
          if (!opened) {
            _feedback = '无法打开 Chrome 设置，请在 Chrome 中开启“使用其他服务自动填充”';
          }
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    final statusLabel = !_loaded
        ? '正在检查…'
        : status == null
        ? '无法读取状态'
        : status.autofillEnabled
        ? '已开启'
        : '未开启';
    final chromeStatus =
        status?.chromeThirdPartyAutofill ??
        ChromeThirdPartyAutofillStatus.unknown;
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
                subtitle: '仅响应系统自动填充请求',
                actions: [
                  if (_loaded && status == null)
                    KButton(
                      '重试',
                      key: const Key('android-autofill-retry'),
                      kind: KButtonKind.tonal,
                      capsule: true,
                      onPressed: () => unawaited(_refresh()),
                    ),
                  KButton(
                    '打开系统设置',
                    key: const Key('android-autofill-open-settings'),
                    kind: KButtonKind.neutral,
                    capsule: true,
                    busy: _opening,
                    onPressed: _opening ? null : _openSystemSettings,
                  ),
                ],
              ),
              if (chromeStatus != ChromeThirdPartyAutofillStatus.unknown)
                SettingsActionRow(
                  key: const Key('android-chrome-autofill-status'),
                  title: chromeStatus == ChromeThirdPartyAutofillStatus.enabled
                      ? 'Chrome 第三方自动填充已开启'
                      : 'Chrome 第三方自动填充未开启',
                  subtitle:
                      chromeStatus == ChromeThirdPartyAutofillStatus.enabled
                      ? 'Chrome 已开启原生第三方自动填充'
                      : '请在 Chrome 设置开启“使用其他服务自动填充”并重启 Chrome',
                  actions: [
                    if (chromeStatus == ChromeThirdPartyAutofillStatus.disabled)
                      KButton(
                        '打开 Chrome 设置',
                        key: const Key('android-chrome-autofill-open-settings'),
                        kind: KButtonKind.neutral,
                        capsule: true,
                        busy: _opening,
                        onPressed: _opening ? null : _openChromeSettings,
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
