import 'package:material_ui/material_ui.dart';

import '../src/rust/api/access.dart';
import '../src/rust/api/remote.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';
import 'access_feedback.dart';
import 'remote_sources_controller.dart';

class WebdavFormView extends StatelessWidget {
  const WebdavFormView({
    super.key,
    required this.compact,
    required this.reauthorizing,
    required this.networkRecovery,
    required this.busy,
    required this.busyKind,
    required this.connection,
    required this.access,
    required this.error,
    required this.nameController,
    required this.urlController,
    required this.usernameController,
    required this.passwordController,
    required this.nameFocus,
    this.urlFocus,
    required this.usernameFocus,
    this.passwordFocus,
    required this.revealPassword,
    required this.onToggleRevealPassword,
    required this.onSubmit,
    required this.onCancel,
    required this.onRecoverAccess,
    required this.onClose,
    this.showCompactCancel = false,
    this.busyRecoveryAction,
  });

  final bool compact;
  final bool showCompactCancel;
  final AccessIntentKind? busyRecoveryAction;
  final bool reauthorizing;
  final bool networkRecovery;
  final bool busy;
  final RemoteBusyKind? busyKind;
  final ConnectionSummaryView? connection;
  final AccessView access;
  final RemoteErrorView? error;
  final TextEditingController nameController;
  final TextEditingController urlController;
  final TextEditingController usernameController;
  final TextEditingController passwordController;
  final FocusNode nameFocus;
  final FocusNode? urlFocus;
  final FocusNode usernameFocus;
  final FocusNode? passwordFocus;
  final bool revealPassword;
  final VoidCallback onToggleRevealPassword;
  final VoidCallback onSubmit;
  final VoidCallback onCancel;
  final ValueChanged<AccessAction> onRecoverAccess;
  final VoidCallback onClose;

  Widget? _recoveryButton(RecoveryActionView action) {
    final (
      String label,
      Key key,
      AccessIntentKind intentKind,
    ) = switch (action.kind) {
      RecoveryActionKindView_Retry() => (
        '重试',
        const Key('retry'),
        AccessIntentKind.retry,
      ),
      RecoveryActionKindView_OpenOfflineCache() => (
        '以只读离线缓存打开',
        const Key('offline-cache'),
        AccessIntentKind.openOfflineCache,
      ),
      _ => ('', const Key(''), AccessIntentKind.retry),
    };
    if (label.isEmpty) return null;
    final intent = AccessAction(
      kind: intentKind,
      id: action.id ?? access.target?.id,
      enabled: action.enabled,
    );
    return KButton(
      label,
      key: key,
      kind: action.isPrimary ? KButtonKind.primary : KButtonKind.tonal,
      layout: KButtonLayout.form,
      busy: busy && busyRecoveryAction == intentKind,
      onPressed: !busy && action.enabled ? () => onRecoverAccess(intent) : null,
    );
  }

  Widget _networkRecoveryView() {
    final actions = access.recovery?.actions ?? const <RecoveryActionView>[];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        KRemoteStatus(
          message: remoteErrorText(error ?? RemoteErrorView.networkUnavailable),
        ),
        const SizedBox(height: KSpace.md),
        for (final action in actions)
          if (_recoveryButton(action) case final button?) ...[
            button,
            const SizedBox(height: KSpace.md),
          ],
        KButton(
          '取消',
          key: const Key('webdav-cancel'),
          kind: KButtonKind.neutral,
          layout: KButtonLayout.form,
          onPressed: busy ? null : onCancel,
        ),
      ],
    );
  }

  List<Widget> _connectionFields(KUi ui) => [
    KField(
      label: '连接名称',
      hint: '例如 我的 WebDAV',
      fieldKey: const Key('webdav-name'),
      focusNode: nameFocus,
      controller: nameController,
      reserveValidationSpace: false,
      error: error == RemoteErrorView.invalidConnection ? '请检查连接名称' : null,
      enabled: !busy,
      autofocus: !ui.touch,
      onSubmitted: (_) => urlFocus?.requestFocus(),
    ),
    const SizedBox(height: KSpace.fieldGap),
    KField(
      label: 'HTTPS 地址',
      hint: 'https://example.com/dav（存放密码库的文件夹地址）',
      fieldKey: const Key('webdav-url'),
      focusNode: urlFocus,
      controller: urlController,
      reserveValidationSpace: false,
      enabled: !busy,
      error:
          error == RemoteErrorView.invalidUrl ||
              error == RemoteErrorView.insecureTransport
          ? remoteErrorText(error!)
          : null,
      onSubmitted: (_) => usernameFocus.requestFocus(),
    ),
    const SizedBox(height: KSpace.fieldGap),
  ];

  List<Widget> _credentialFields(KUi ui) {
    final credentialError = error == RemoteErrorView.authExpired
        ? '请检查用户名和密码'
        : reauthorizing && error == RemoteErrorView.invalidConnection
        ? '请检查用户名和密码格式'
        : null;
    return [
      KField(
        label: '用户名',
        fieldKey: const Key('webdav-username'),
        focusNode: usernameFocus,
        controller: usernameController,
        reserveValidationSpace: false,
        enabled: !busy,
        autofocus: !ui.touch && reauthorizing,
        onSubmitted: (_) => passwordFocus?.requestFocus(),
      ),
      const SizedBox(height: KSpace.fieldGap),
      KField(
        label: '密码',
        fieldKey: const Key('webdav-password'),
        focusNode: passwordFocus,
        controller: passwordController,
        reserveValidationSpace: false,
        enabled: !busy,
        sensitive: true,
        obscure: !revealPassword,
        trailing: KIconAction(
          key: const Key('toggle-webdav-password'),
          glyph: revealPassword ? Glyph.eyeOff : Glyph.eye,
          label: revealPassword ? '隐藏密码' : '显示密码',
          onPressed: busy ? null : onToggleRevealPassword,
        ),
        error: credentialError,
        onSubmitted: (_) {
          if (!busy) onSubmit();
        },
      ),
    ];
  }

  bool get _hasFieldError => switch (error) {
    RemoteErrorView.invalidUrl ||
    RemoteErrorView.insecureTransport ||
    RemoteErrorView.authExpired ||
    RemoteErrorView.invalidConnection => true,
    _ => false,
  };

  Widget _formFields(KUi ui) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (!reauthorizing) ..._connectionFields(ui),
      ..._credentialFields(ui),
      if (error != null && !_hasFieldError) ...[
        const SizedBox(height: KSpace.fieldGap),
        KRemoteStatus(message: remoteErrorText(error!)),
      ] else if (busyKind == RemoteBusyKind.submitWebdav ||
          busyKind == RemoteBusyKind.reauthorizeWebdav) ...[
        const SizedBox(height: KSpace.fieldGap),
        KRemoteStatus(
          key: const Key('webdav-loading'),
          message: reauthorizing ? '正在更新 WebDAV 授权…' : '正在连接 WebDAV…',
          error: false,
          loading: true,
        ),
      ],
    ],
  );

  Widget _reauthCard(KUi ui) => Container(
    padding: const EdgeInsets.all(KSpace.md),
    decoration: BoxDecoration(
      color: ui.colors.container,
      borderRadius: BorderRadius.circular(KRadius.standardCard),
      border: Border.all(color: ui.colors.outline, width: KStroke.border),
    ),
    child: Row(
      spacing: KSpace.md,
      children: [
        const KRemoteMark.provider(ConnectionKindView.webDav),
        Expanded(
          child: Text(
            connection?.displayName ?? 'WebDAV',
            style: ui
                .style(ui.type.control)
                .copyWith(fontWeight: KTypeTokens.medium),
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (networkRecovery) return _networkRecoveryView();
    final ui = KUi.of(context);
    final fields = _formFields(ui);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (reauthorizing) ...[
          _reauthCard(ui),
          const SizedBox(height: KSpace.md),
        ],
        if (compact)
          fields
        else
          Container(
            padding: const EdgeInsets.all(KSpace.lg),
            decoration: BoxDecoration(
              color: ui.colors.container,
              borderRadius: BorderRadius.circular(KRadius.standardCard),
              border: Border.all(
                color: ui.colors.outline,
                width: KStroke.border,
              ),
            ),
            child: fields,
          ),
        const SizedBox(height: KSpace.lg),
        KButton(
          reauthorizing ? '更新授权' : '连接并浏览',
          key: const Key('webdav-submit'),
          kind: KButtonKind.primary,
          layout: KButtonLayout.form,
          busy:
              busy &&
              busyKind != RemoteBusyKind.submitWebdav &&
              busyKind != RemoteBusyKind.reauthorizeWebdav,
          onPressed: busy ? null : onSubmit,
        ),
        if (!compact || showCompactCancel) ...[
          const SizedBox(height: KSpace.md),
          KButton(
            '取消',
            key: const Key('webdav-cancel'),
            kind: KButtonKind.neutral,
            layout: KButtonLayout.form,
            onPressed: busy ? null : onCancel,
          ),
        ],
      ],
    );
  }
}
