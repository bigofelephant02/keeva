import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';
import '../entry_theme.dart';
import 'dart:math' as math;

/// A presentation projection only. Rust sessions and platform grants remain
/// authoritative; this object owns no duplicated vault lifecycle state.
enum VaultAccessPhase { loading, unavailable, welcome, unlock }
class VaultAccessState {
  const VaultAccessState({required this.hasRecords, required this.hasSelection,
    this.loading = false, this.recordsUnavailable = false});
  final bool hasRecords, hasSelection, loading, recordsUnavailable;
  VaultAccessPhase get phase => loading ? VaultAccessPhase.loading
      : recordsUnavailable && !hasSelection ? VaultAccessPhase.unavailable
      : hasRecords || hasSelection ? VaultAccessPhase.unlock : VaultAccessPhase.welcome;
}

/// One shared welcome/unlock surface. Hosts inject actions, selector and secure
/// editor capabilities, never a second copy of the page or its layout.
class VaultAccessPage extends StatelessWidget {
  const VaultAccessPage({super.key, required this.state, required this.selector,
    required this.passwordField, required this.onUnlock, required this.onOpen,
    required this.onCreate, this.onRetry, this.feedback, this.alternative,
    this.busy = false, this.title = '解锁密码库', this.submitLabel = '解锁',
    this.focusKey});
  final VaultAccessState state;
  final Widget selector, passwordField;
  final Widget? feedback, alternative;
  final VoidCallback? onUnlock, onOpen, onCreate, onRetry;
  final bool busy;
  final String title, submitLabel;
  final Key? focusKey;

  @override Widget build(BuildContext context) => EntryTheme(child: Builder(
    builder: (context) {
      final d = KDesign.of(context);
      final phase = state.phase;
      final unlocking = phase == VaultAccessPhase.unlock;
      final subtitleHeight = math.max(48.0,
        MediaQuery.textScalerOf(context).scale(d.typography.control.fontSize!) * d.typography.control.height! + 16);
      return LayoutBuilder(builder: (context, bounds) {
        // Anchor the persistent identity region to the viewport, not the height
        // of whichever task happens to appear below it. Small windows scroll.
        final top = math.max(24.0, (bounds.maxHeight - 400) / 2);
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(24, top, 24, 24),
          child: Align(alignment: Alignment.topCenter, child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(child: Image.asset('branding/keeplune-mark.png',
                  key: const ValueKey('vault-access-brand'), width: 64, height: 64,
                  gaplessPlayback: true, excludeFromSemantics: true)),
                const SizedBox(height: 24),
                Text(unlocking ? title : 'Keeplune', textAlign: TextAlign.center, style: d.typography.title),
                const SizedBox(height: 4),
                SizedBox(height: subtitleHeight, child: Center(child: unlocking
                  ? selector
                  : Text('你的密码，安心收好', style: d.typography.body.copyWith(color: d.secondary)))),
                const SizedBox(height: 24),
                if (phase == VaultAccessPhase.loading)
                  const Center(child: CircularProgressIndicator())
                else if (phase == VaultAccessPhase.unavailable) ...[
                  Text('无法读取密码库记录，请重试。', style: d.typography.body),
                  const SizedBox(height: 16), KButton('重试', onPressed: onRetry),
                ] else ...[
                  if (feedback != null) ...[feedback!, const SizedBox(height: 16)],
                  if (phase == VaultAccessPhase.welcome) ...[
                    KButton('打开密码库', key: const Key('open'), icon: Icons.folder_open_outlined,
                      kind: KButtonKind.primary, onPressed: onOpen),
                    const SizedBox(height: 12),
                    KButton('新建密码库', icon: Icons.add, onPressed: onCreate),
                  ] else
                    FocusScope(key: focusKey, child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const EntryFieldLabel('主密码'), passwordField,
                        const SizedBox(height: 16),
                        KButton(submitLabel, key: const Key('unlock'), kind: KButtonKind.primary,
                          busy: busy, onPressed: onUnlock),
                        if (alternative != null) ...[const SizedBox(height: 12), alternative!],
                      ],
                    )),
                ],
              ],
            ),
          )),
        );
      });
    },
  ));
}
