import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';
import '../entry_theme.dart';
import '../welcome_page.dart';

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
      switch (state.phase) {
        case VaultAccessPhase.loading:
          return const Center(child: CircularProgressIndicator());
        case VaultAccessPhase.unavailable:
          return Center(child: Padding(padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('无法读取密码库记录，请重试。', style: d.typography.body),
              const SizedBox(height: 16), KButton('重试', onPressed: onRetry),
            ])));
        case VaultAccessPhase.welcome:
          return WelcomePage(feedback: feedback, onOpen: onOpen, onCreate: onCreate);
        case VaultAccessPhase.unlock:
          return LayoutBuilder(builder: (context, bounds) => SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: (bounds.maxHeight - 48).clamp(0, double.infinity)),
              child: Center(child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 320),
                child: FocusScope(key: focusKey, child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(child: Image.asset('branding/keeplune-mark.png', width: 64, height: 64, excludeFromSemantics: true)),
                    const SizedBox(height: 24),
                    Text(title, textAlign: TextAlign.center, style: d.typography.title),
                    const SizedBox(height: 4),
                    Center(child: selector),
                    const SizedBox(height: 24),
                    if (feedback != null) ...[feedback!, const SizedBox(height: 16)],
                    const EntryFieldLabel('主密码'),
                    passwordField,
                    const SizedBox(height: 16),
                    KButton(submitLabel, key: const Key('unlock'), kind: KButtonKind.primary,
                      busy: busy, onPressed: onUnlock),
                    if (alternative != null) ...[const SizedBox(height: 12), alternative!],
                  ],
                )),
              )),
            ),
          ));
      }
    },
  ));
}
