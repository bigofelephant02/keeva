import 'dart:async';

import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import '../entry_theme.dart';
import '../platform/contracts.dart';
import '../secure_input.dart';
import '../vault_switch_menu.dart';
import '../vault_name_label.dart';
import 'action_registry.dart';
import '../bridge/vault_unlock.dart' show invalidVaultPassword;

const missingVaultPassword = '请输入主密码';
const vaultConnectionInterruptedMessage = '连接已中断，请重新打开密码库。';

/// Presentation projection of the host's entry state.
enum VaultAccessPhase { loading, welcome, unlock }

class VaultAccessState {
  const VaultAccessState({required this.hasSelection, this.loading = false});

  final bool hasSelection, loading;

  VaultAccessPhase get phase => loading
      ? VaultAccessPhase.loading
      : hasSelection
      ? VaultAccessPhase.unlock
      : VaultAccessPhase.welcome;
}

Widget? vaultAccessNotice({required String? error}) {
  if (error == null) return null;
  return KNotice(
    error,
    key: const Key('entry-feedback'),
    kind: KNoticeKind.error,
  );
}

/// The data and actions needed to show the shared locked session page.
class VaultAccessPresentation {
  const VaultAccessPresentation({
    required this.selection,
    required this.name,
    required this.vaultTitle,
    required this.restoring,
    required this.busy,
    required this.error,
    required this.canReselect,
    required this.password,
    required this.unlock,
    this.canSwitchSelection = true,
    this.recent = const [],
    this.unavailableRecent = const {},
    this.onRecent,
    this.quickUnlock,
    this.showQuickUnlock = false,
  });

  final String? selection, name, vaultTitle, error;
  final bool restoring, busy, canReselect, canSwitchSelection;
  final bool showQuickUnlock;
  final TextEditingController password;
  final ValueChanged<String>? unlock;
  final VoidCallback? quickUnlock;
  final List<RecentVaultLocation> recent;
  final Set<String> unavailableRecent;
  final ValueChanged<String>? onRecent;

  Widget buildPage(
    ActionRegistry commands, {
    bool requireReopen = false,
    VoidCallback? onGenerate,
  }) {
    final visibleName = requireReopen ? null : name;
    final visibleError =
        error ?? (requireReopen ? vaultConnectionInterruptedMessage : null);
    final passwordError =
        visibleName != null && visibleError == invalidVaultPassword
        ? visibleError
        : null;
    return VaultAccessPage.forSession(
      state: VaultAccessState(
        hasSelection: visibleName != null,
        loading: restoring,
      ),
      commands: commands,
      onGenerate: onGenerate,
      password: password,
      onUnlock: busy || canReselect || visibleName == null ? null : unlock,
      name: visibleName,
      vaultTitle: requireReopen ? null : vaultTitle,
      selection: requireReopen ? null : selection,
      busy: busy,
      canSwitchSelection: !busy && canSwitchSelection,
      recent: recent,
      unavailableRecent: unavailableRecent,
      onRecent: onRecent,
      reselect: canReselect && visibleName != null,
      feedback: passwordError != null || canReselect
          ? null
          : vaultAccessNotice(error: visibleError),
      passwordError: passwordError,
      alternative: requireReopen || quickUnlock == null
          ? null
          : Visibility(
              visible: showQuickUnlock && !canReselect,
              maintainState: true,
              maintainAnimation: true,
              maintainSize: true,
              child: KButton(
                '使用生物识别',
                key: const Key('quick-unlock'),
                onPressed: showQuickUnlock && !busy && !canReselect
                    ? quickUnlock
                    : null,
                icon: Icons.fingerprint,
              ),
            ),
    );
  }
}

/// The host supplies its file commands and secure editor.
class VaultAccessPage extends StatelessWidget {
  const VaultAccessPage._({
    required this.state,
    required this.selector,
    required this.unlockControls,
    required this.onOpen,
    required this.onCreate,
    this.onGenerate,
    required this.feedback,
    required this.title,
    required this.focusKey,
    required this.hasRecent,
  });

  factory VaultAccessPage.forSession({
    required VaultAccessState state,
    required ActionRegistry commands,
    required TextEditingController password,
    required ValueChanged<String>? onUnlock,
    VoidCallback? onGenerate,
    String? name,
    String? vaultTitle,
    String? selection,
    bool busy = false,
    bool canSwitchSelection = true,
    bool reselect = false,
    List<RecentVaultLocation> recent = const [],
    Set<String> unavailableRecent = const {},
    ValueChanged<String>? onRecent,
    Widget? feedback,
    String? passwordError,
    Widget? alternative,
    String title = '解锁密码库',
    String submitLabel = '解锁',
  }) {
    final current = state.hasSelection
        ? recent.where((item) => item.current).firstOrNull
        : null;
    final switchMenu = VaultSwitchMenu(
      key: const Key('locked-vault-menu'),
      name:
          vaultTitle ??
          current?.title ??
          (name == null ? '最近打开的密码库' : vaultFileLabel(name)),
      filename: name,
      current: current,
      recent: recent,
      unavailable: reselect && current != null
          ? {...unavailableRecent, current.id}
          : unavailableRecent,
      onRecent: onRecent,
      enabled: canSwitchSelection,
      canSwitch: commands.isEnabled(AppCommand.open),
      canCreate: commands.isEnabled(AppCommand.newVault),
      onSelected: (action) => unawaited(
        commands.invoke(switch (action) {
          VaultMenuAction.switchVault => AppCommand.open,
          VaultMenuAction.createVault => AppCommand.newVault,
        }),
      ),
    );
    return VaultAccessPage._(
      state: state,
      onOpen: commands.callback(AppCommand.open),
      onCreate: commands.callback(AppCommand.newVault),
      onGenerate: onGenerate,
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
      hasRecent: recent.isNotEmpty,
      focusKey: ValueKey(selection),
      selector: reselect
          ? Row(
              children: [
                Expanded(child: switchMenu),
                const SizedBox(width: KSpace.xs),
                KButton(
                  '重新选择',
                  kind: KButtonKind.quiet,
                  onPressed: canSwitchSelection
                      ? commands.callback(AppCommand.open)
                      : null,
                ),
              ],
            )
          : switchMenu,
    );
  }

  final VaultAccessState state;
  final Widget selector, unlockControls;
  final Widget? feedback;
  final VoidCallback? onOpen, onCreate, onGenerate;
  final String title;
  final Key focusKey;
  final bool hasRecent;

  @override
  Widget build(BuildContext context) => EntryTheme(
    colorway: KColorway.keelune,
    child: LayoutBuilder(
      builder: (context, bounds) {
        final design = KDesign.of(context);
        final inset = design.metrics.pageInset;
        final phase = state.phase;
        final unlocking = phase == VaultAccessPhase.unlock;
        final form = SingleChildScrollView(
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
                        width: 58,
                        height: 58,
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
                    if (phase == VaultAccessPhase.welcome) ...[
                      const SizedBox(height: KSpace.sm),
                      Text(
                        '管理本地密码库',
                        textAlign: TextAlign.center,
                        style: design.typography.body.copyWith(
                          color: design.secondary,
                        ),
                      ),
                    ],
                    if (unlocking ||
                        (phase == VaultAccessPhase.welcome && hasRecent)) ...[
                      const SizedBox(height: KSpace.lg),
                      selector,
                    ],
                    const SizedBox(height: KSpace.xl),
                    if (phase == VaultAccessPhase.loading) ...[
                      const Center(child: CircularProgressIndicator()),
                      const SizedBox(height: KSpace.md),
                      Text(
                        '正在打开上次使用的密码库…',
                        textAlign: TextAlign.center,
                        style: design.typography.caption.copyWith(
                          color: design.secondary,
                        ),
                      ),
                    ] else ...[
                      if (feedback != null) ...[
                        feedback!,
                        const SizedBox(height: KSpace.fieldGap),
                      ],
                      if (unlocking)
                        FocusScope(key: focusKey, child: unlockControls)
                      else ...[
                        KButton(
                          '打开密码库',
                          key: const Key('open'),
                          icon: Icons.folder_open_outlined,
                          kind: KButtonKind.primary,
                          disabledFill: design.navigation,
                          onPressed: onOpen,
                        ),
                        const SizedBox(height: KSpace.md),
                        KButton(
                          '新建密码库',
                          icon: Icons.add,
                          kind: KButtonKind.quiet,
                          onPressed: onCreate,
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
        if (phase == VaultAccessPhase.loading || onGenerate == null)
          return form;
        return Stack(
          children: [
            Positioned.fill(child: form),
            PositionedDirectional(
              top: KSpace.sm,
              end: KSpace.md,
              child: KTextAction.icon(
                key: const Key('access-password-generator'),
                onPressed: onGenerate,
                icon: const Icon(Icons.casino_outlined, size: 17),
                label: const Text('生成密码'),
              ),
            ),
          ],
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
                helperText: ' ',
                errorText: missing
                    ? missingVaultPassword
                    : edited
                    ? null
                    : widget.passwordError,
                errorMaxLines: 2,
              ),
            ),
            semanticLabel: '主密码',
          ),
        ),
        const SizedBox(height: KSpace.xs),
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
