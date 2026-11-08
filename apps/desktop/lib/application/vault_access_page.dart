import 'dart:async';

import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import '../entry_theme.dart';
import '../platform/contracts.dart' show RecentLocation;
import '../secure_input.dart';
import '../vault_switch_menu.dart';
import '../vault_name_label.dart';
import 'action_registry.dart';
import '../bridge/vault_unlock.dart' show invalidVaultPassword;

const missingVaultPassword = '请输入主密码';

/// Presentation projection of the host's entry state.
enum VaultAccessPhase { loading, unavailable, welcome, unlock }

class VaultAccessState {
  const VaultAccessState({
    required this.hasRecords,
    required this.hasSelection,
    this.loading = false,
    this.recordsUnavailable = false,
  });

  final bool hasRecords, hasSelection, loading, recordsUnavailable;

  VaultAccessPhase get phase => loading
      ? VaultAccessPhase.loading
      : recordsUnavailable && !hasSelection
      ? VaultAccessPhase.unavailable
      : hasRecords || hasSelection
      ? VaultAccessPhase.unlock
      : VaultAccessPhase.welcome;
}

Widget? vaultAccessNotice({
  required String? error,
  String? information,
  VoidCallback? reselect,
}) {
  final message = error ?? information;
  if (message == null) return null;
  return KNotice(
    message,
    key: const Key('entry-feedback'),
    kind: error == null ? KNoticeKind.info : KNoticeKind.error,
    action: reselect == null
        ? null
        : KButton('重新选择', kind: KButtonKind.quiet, onPressed: reselect),
  );
}

/// Converts the current session into the same locked page on every host.
Widget lockedVaultPage({
  required ActionRegistry commands,
  required List<RecentLocation> recent,
  required String? recentError,
  required String? selection,
  required String? name,
  required String? vaultTitle,
  required bool restoring,
  required bool busy,
  required String? error,
  required bool canReselect,
  required TextEditingController password,
  required ValueChanged<String>? unlock,
  VoidCallback? retry,
  String? information,
  bool showCreate = true,
  bool showSettings = true,
  bool canSwitchSelection = true,
  bool recovering = false,
  Widget? alternative,
}) {
  final passwordError = name != null && error == invalidVaultPassword ? error : null;
  return VaultAccessPage.forSession(
    state: VaultAccessState(
      hasRecords: recent.isNotEmpty,
      hasSelection: name != null,
      loading: restoring,
      recordsUnavailable: recentError != null,
    ),
    commands: commands,
    recent: recent,
    password: password,
    onUnlock: busy || name == null ? null : unlock,
    name: name,
    vaultTitle: vaultTitle,
    selection: selection,
    showCreate: showCreate,
    showSettings: showSettings,
    busy: busy,
    canSwitchSelection: !busy && canSwitchSelection,
    onRetry: busy ? null : retry,
    feedback: passwordError != null
        ? null
        : vaultAccessNotice(
            error: error,
            information: information,
            reselect: canReselect ? commands.callback(AppCommand.open) : null,
          ),
    passwordError: passwordError,
    alternative: alternative,
    title: recovering ? '恢复保留的修改' : '解锁密码库',
    submitLabel: recovering ? '验证并恢复' : '解锁',
  );
}

/// The host supplies its file commands and secure editor.
class VaultAccessPage extends StatelessWidget {
  const VaultAccessPage({
    super.key,
    required this.state,
    required this.selector,
    this.unlockControls,
    required this.onOpen,
    required this.onCreate,
    this.showCreate = true,
    this.onRetry,
    this.onSettings,
    this.feedback,
    this.title = '解锁密码库',
    this.focusKey,
  });

  factory VaultAccessPage.forSession({
    required VaultAccessState state,
    required ActionRegistry commands,
    required List<RecentLocation> recent,
    required TextEditingController password,
    required ValueChanged<String>? onUnlock,
    String? name,
    String? vaultTitle,
    String? selection,
    bool showCreate = true,
    bool showSettings = true,
    bool busy = false,
    bool canSwitchSelection = true,
    VoidCallback? onRetry,
    Widget? feedback,
    String? passwordError,
    Widget? alternative,
    String title = '解锁密码库',
    String submitLabel = '解锁',
  }) {
    return VaultAccessPage(
      state: state,
      showCreate: showCreate,
      onOpen: commands.callback(AppCommand.open),
      onCreate: commands.callback(AppCommand.newVault),
      onRetry: onRetry,
      onSettings: showSettings ? commands.callback(AppCommand.settings) : null,
      feedback: feedback,
      unlockControls: _VaultUnlockControls(
        password: password,
        onUnlock: onUnlock,
        passwordError: passwordError,
        busy: busy,
        submitLabel: submitLabel,
        alternative: alternative,
      ),
      title: title,
      focusKey: ValueKey(selection),
      selector: VaultSwitchMenu(
        key: const Key('locked-vault-menu'),
        name: vaultTitle ?? vaultFileLabel(name ?? recent.firstOrNull?.name ?? '密码库'),
        enabled: canSwitchSelection,
        recent: recent,
        onClear: commands.callback(AppCommand.clearRecent),
        canSwitch: commands.isEnabled(AppCommand.open),
        canClose: commands.isEnabled(AppCommand.closeVault),
        canCreate: commands.isEnabled(AppCommand.newVault),
        showCreate: showCreate,
        onOpenRecent: (id) =>
            unawaited(commands.invokeArgument(selectRecentVaultCommand, id)),
        onForgetRecent: (id) =>
            unawaited(commands.invokeArgument(forgetRecentVaultCommand, id)),
        onSelected: (action) => unawaited(
          commands.invoke(switch (action) {
            VaultMenuAction.switchVault => AppCommand.open,
            VaultMenuAction.createVault => AppCommand.newVault,
            VaultMenuAction.closeVault => AppCommand.closeVault,
          }),
        ),
      ),
    );
  }

  final VaultAccessState state;
  final Widget selector;
  final Widget? feedback, unlockControls;
  final VoidCallback? onOpen, onCreate, onRetry;
  final VoidCallback? onSettings;
  final bool showCreate;
  final String title;
  final Key? focusKey;

  @override
  Widget build(BuildContext context) => EntryTheme(
    colorway: KColorway.slateDraft,
    child: LayoutBuilder(
      builder: (context, bounds) {
        final design = KDesign.of(context);
        final inset = design.metrics.pageInset;
        final phase = state.phase;
        final unlocking = phase == VaultAccessPhase.unlock;
        return SingleChildScrollView(
          padding: EdgeInsets.all(inset),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: (bounds.maxHeight - 2 * inset).clamp(
                0.0,
                double.infinity,
              ),
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: KLayout.authMax),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Image.asset(
                        'branding/keeplune-mark.png',
                        key: const ValueKey('vault-access-brand'),
                        width: 72,
                        height: 72,
                        gaplessPlayback: true,
                        excludeFromSemantics: true,
                      ),
                    ),
                    const SizedBox(height: KSpace.xl),
                    Text(
                      unlocking ? title : 'Keelune',
                      textAlign: TextAlign.center,
                      style: design.typography.pageTitle,
                    ),
                    if (unlocking || phase == VaultAccessPhase.welcome) ...[
                      const SizedBox(height: KSpace.sm),
                      Center(
                        child: unlocking
                            ? selector
                            : Text(
                                '管理本地密码库',
                                textAlign: TextAlign.center,
                                style: design.typography.body.copyWith(
                                  color: design.secondary,
                                ),
                              ),
                      ),
                    ],
                    const SizedBox(height: KSpace.sectionGap),
                    if (phase == VaultAccessPhase.loading)
                      const Center(child: CircularProgressIndicator())
                    else if (phase == VaultAccessPhase.unavailable)
                      KNotice(
                        '无法读取密码库记录，请重试。',
                        kind: KNoticeKind.error,
                        action: KButton(
                          '重试',
                          kind: KButtonKind.quiet,
                          onPressed: onRetry,
                        ),
                      )
                    else ...[
                      if (feedback != null) ...[
                        feedback!,
                        const SizedBox(height: KSpace.fieldGap),
                      ],
                      if (unlocking)
                        FocusScope(
                          key: focusKey,
                          child: unlockControls ?? const SizedBox.shrink(),
                        )
                      else ...[
                        KButton(
                          '打开密码库',
                          key: const Key('open'),
                          icon: Icons.folder_open_outlined,
                          kind: KButtonKind.primary,
                          disabledFill: design.navigation,
                          onPressed: onOpen,
                        ),
                        if (showCreate) ...[
                          const SizedBox(height: KSpace.md),
                          KButton(
                            '新建密码库',
                            icon: Icons.add,
                            kind: KButtonKind.quiet,
                            onPressed: onCreate,
                          ),
                        ],
                      ],
                      if (onSettings != null) ...[
                        const SizedBox(height: KSpace.md),
                        KButton(
                          '设置',
                          icon: Icons.settings_outlined,
                          kind: KButtonKind.quiet,
                          onPressed: onSettings,
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    ),
  );
}


class _VaultUnlockControls extends StatefulWidget {
  const _VaultUnlockControls({
    required this.password,
    required this.onUnlock,
    required this.passwordError,
    required this.busy,
    required this.submitLabel,
    this.alternative,
  });

  final TextEditingController password;
  final ValueChanged<String>? onUnlock;
  final String? passwordError;
  final bool busy;
  final String submitLabel;
  final Widget? alternative;

  @override
  State<_VaultUnlockControls> createState() => _VaultUnlockControlsState();
}

class _VaultUnlockControlsState extends State<_VaultUnlockControls> {
  bool missing = false, edited = false;

  @override
  void didUpdateWidget(_VaultUnlockControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.passwordError != widget.passwordError) edited = false;
  }

  void submit() {
    final unlock = widget.onUnlock;
    if (!mounted || unlock == null) return;
    final secret = widget.password.text;
    if (secret.isEmpty) {
      setState(() => missing = true);
      return;
    }
    setState(() {
      missing = false;
      edited = false;
    });
    widget.password.clear();
    unlock(secret);
  }

  @override
  Widget build(BuildContext context) {
    final design = KDesign.of(context);
    final available = widget.onUnlock != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const EntryFieldLabel('主密码'),
        Semantics(
          label: '主密码',
          child: protectedTextField(
            KTextInput(
              key: const Key('password'),
              style: design.typography.body,
              textAlignVertical: TextAlignVertical.center,
              controller: widget.password,
              autofocus: available,
              enabled: available,
              obscureText: true,
              autofillHints: null,
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              smartDashesType: SmartDashesType.disabled,
              smartQuotesType: SmartQuotesType.disabled,
              spellCheckConfiguration: const SpellCheckConfiguration.disabled(),
              textInputAction: TextInputAction.done,
              onSubmitted: available ? (_) => submit() : null,
              onChanged: (_) {
                if (missing || (!edited && widget.passwordError != null)) {
                  setState(() {
                    missing = false;
                    edited = true;
                  });
                }
              },
              decoration: InputDecoration(
                errorText: missing ? missingVaultPassword : edited ? null : widget.passwordError,
                errorMaxLines: 2,
              ),
            ),
            semanticLabel: '主密码',
          ),
        ),
        const SizedBox(height: KSpace.fieldGap),
        KButton(
          widget.submitLabel,
          key: const Key('unlock'),
          kind: KButtonKind.primary,
          busy: widget.busy,
          disabledFill: design.navigation,
          onPressed: available ? submit : null,
        ),
        if (widget.alternative case final alternative?) ...[
          const SizedBox(height: KSpace.md),
          alternative,
        ],
      ],
    );
  }
}
