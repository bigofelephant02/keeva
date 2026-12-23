import 'package:material_ui/material_ui.dart';

import '../src/rust/api/access.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart' show Glyph, IdentityGlyph;
import '../ui/ui.dart';
import 'access_feedback.dart';

class UnlockFormCard extends StatelessWidget {
  const UnlockFormCard({
    super.key,
    required this.target,
    required this.passwordController,
    required this.passwordFocusNode,
    required this.keyFileFocusNode,
    required this.revealPassword,
    required this.onToggleReveal,
    required this.busy,
    this.checking = false,
    required this.compact,
    required this.canUnlock,
    required this.onPasswordChanged,
    required this.onUnlock,
    required this.onIntent,
    this.passwordError,
    this.chooseKeyFileAction,
    this.clearKeyFileAction,
    this.keyFileError,
    this.quickUnlockAction,
    this.biometric,
  });

  final VaultSummary target;
  final TextEditingController passwordController;
  final FocusNode passwordFocusNode;
  final FocusNode keyFileFocusNode;
  final bool revealPassword;
  final VoidCallback onToggleReveal;
  final bool busy;
  final bool checking;
  final bool compact;
  final bool canUnlock;
  final String? passwordError;
  final ValueChanged<String> onPasswordChanged;
  final VoidCallback onUnlock;
  final ValueChanged<AccessIntent> onIntent;
  final AccessAction? chooseKeyFileAction;
  final AccessAction? clearKeyFileAction;
  final String? keyFileError;
  final AccessAction? quickUnlockAction;
  final BiometricMethod? biometric;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final acceptsPassword = canUnlock && !busy;
    final quick = quickUnlockAction;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildPasswordField(acceptsPassword, ui.touch),
        if (chooseKeyFileAction case final action?) ...[
          const SizedBox(height: KSpace.labelField),
          _UnlockKeyFileRow(
            name: target.keyFileName,
            focusNode: keyFileFocusNode,
            onChoose: action.enabled
                ? () => onIntent(AccessIntent(kind: action.kind, id: target.id))
                : null,
            showClear: target.keyFileName != null && clearKeyFileAction != null,
            onClear: clearKeyFileAction?.enabled == true
                ? () => onIntent(
                    AccessIntent(kind: clearKeyFileAction!.kind, id: target.id),
                  )
                : null,
            error: keyFileError,
          ),
          SizedBox(height: ui.touch ? KSpace.lg : KSpace.formAction),
        ] else ...[
          if (keyFileError case final message?) ...[
            const SizedBox(height: KSpace.xs),
            Semantics(
              liveRegion: true,
              child: Text(
                message,
                key: const Key('key-file-error'),
                style: ui.style(ui.type.caption, color: ui.colors.error),
              ),
            ),
          ],
          const SizedBox(height: KSpace.md),
        ],
        KButton(
          checking
              ? '正在检查…'
              : busy
              ? '正在解锁…'
              : '解锁',
          key: const Key('unlock'),
          kind: KButtonKind.primary,
          layout: KButtonLayout.form,
          busy: busy,
          onPressed: canUnlock ? onUnlock : null,
        ),
        ..._buildQuickUnlockSection(quick),
      ],
    );
  }

  Widget _buildPasswordField(bool acceptsPassword, bool touch) => KField(
    // Flutter #196761: a field that also clears its value must not
    // retain its native accessibility identity when disabled.
    key: ValueKey(acceptsPassword),
    label: '主密码',
    labelGap: touch ? KSpace.labelField : KSpace.sm,
    fieldKey: const Key('password'),
    controller: passwordController,
    focusNode: passwordFocusNode,
    sensitive: true,
    obscure: !revealPassword || !acceptsPassword,
    autofocus: !touch,
    enabled: acceptsPassword,
    error: passwordError,
    trailing: KIconAction(
      key: const Key('toggle-password-visibility'),
      glyph: revealPassword && acceptsPassword ? Glyph.eyeOff : Glyph.eye,
      label: revealPassword && acceptsPassword ? '隐藏主密码' : '显示主密码',
      onPressed: acceptsPassword ? onToggleReveal : null,
    ),
    onSubmitted: (_) => onUnlock(),
    onChanged: onPasswordChanged,
  );

  List<Widget> _buildQuickUnlockSection(AccessAction? quick) {
    final quickButton = KButton(
      quickUnlockActionLabel(biometric),
      key: quick == null ? null : const Key('quick-unlock'),
      kind: KButtonKind.tonal,
      layout: KButtonLayout.form,
      glyph: Glyph.fingerprint,
      onPressed: quick?.enabled == true && !busy
          ? () => onIntent(
              AccessIntent(kind: AccessIntentKind.quickUnlock, id: target.id),
            )
          : null,
    );
    // 宽屏指针模式下未配置时仅隐藏仍占位，避免多库切换跳动；紧凑宽度直接移除避免底部大块空白。
    if (compact) {
      if (quick == null) return const [];
      return [const SizedBox(height: KSpace.md), quickButton];
    }
    return [
      const SizedBox(height: KSpace.md),
      Visibility(
        visible: quick != null,
        maintainSize: true,
        maintainAnimation: true,
        maintainState: true,
        child: quickButton,
      ),
    ];
  }
}

class _UnlockKeyFileRow extends StatelessWidget {
  const _UnlockKeyFileRow({
    required this.name,
    required this.focusNode,
    required this.onChoose,
    required this.showClear,
    required this.onClear,
    this.error,
  });

  final String? name, error;
  final FocusNode focusNode;
  final VoidCallback? onChoose, onClear;
  final bool showClear;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final name = this.name;
    final clear = onClear;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Flexible(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: ui.metrics.target),
                child: KFileButton(
                  key: const Key('choose-key-file'),
                  label: name ?? '密钥文件（可选）',
                  actionLabel: name == null ? '选择密钥文件' : '更换密钥文件 · $name',
                  identityGlyph: IdentityGlyph.keyFile,
                  subtle: name == null,
                  focusNode: focusNode,
                  onPressed: onChoose,
                ),
              ),
            ),
            if (showClear) ...[
              const SizedBox(width: KSpace.xs),
              SizedBox.square(
                dimension: ui.metrics.target,
                child: KIconAction(
                  key: const Key('clear-key-file'),
                  label: '移除密钥文件',
                  glyph: Glyph.removeCircle,
                  onPressed: clear == null
                      ? null
                      : () {
                          focusNode.requestFocus();
                          clear();
                        },
                ),
              ),
            ],
          ],
        ),
        if (error case final message?) ...[
          const SizedBox(height: KSpace.xs),
          Semantics(
            liveRegion: true,
            child: Text(
              message,
              key: const Key('key-file-error'),
              style: ui.style(ui.type.caption, color: ui.colors.error),
            ),
          ),
        ],
      ],
    );
  }
}
