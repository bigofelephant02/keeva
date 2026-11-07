import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import '../entry_theme.dart';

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

/// The host supplies its file commands and secure editor.
class VaultAccessPage extends StatelessWidget {
  const VaultAccessPage({
    super.key,
    required this.state,
    required this.selector,
    required this.passwordField,
    required this.onUnlock,
    required this.onOpen,
    required this.onCreate,
    this.showCreate = true,
    this.onRetry,
    this.feedback,
    this.passwordFeedback,
    this.alternative,
    this.busy = false,
    this.title = '解锁密码库',
    this.submitLabel = '解锁',
    this.focusKey,
  });

  final VaultAccessState state;
  final Widget selector, passwordField;
  final Widget? feedback, alternative;
  final String? passwordFeedback;
  final VoidCallback? onUnlock, onOpen, onCreate, onRetry;
  final bool showCreate;
  final bool busy;
  final String title, submitLabel;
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
              minHeight: (bounds.maxHeight - 2 * inset).clamp(0.0, double.infinity),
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
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const EntryFieldLabel('主密码'),
                              passwordField,
                              if (passwordFeedback case final message?) ...[
                                const SizedBox(height: KSpace.labelField),
                                Text(
                                  message,
                                  style: design.typography.caption.copyWith(
                                    color: design.danger,
                                  ),
                                ),
                              ],
                              const SizedBox(height: KSpace.fieldGap),
                              KButton(
                                submitLabel,
                                key: const Key('unlock'),
                                kind: KButtonKind.primary,
                                busy: busy,
                                disabledFill: design.navigation,
                                onPressed: onUnlock,
                              ),
                              if (alternative != null) ...[
                                const SizedBox(height: KSpace.md),
                                alternative!,
                              ],
                            ],
                          ),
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
