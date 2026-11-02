import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'platform/contracts.dart';
import 'recent_vault_list.dart';

/// First-entry content. Commands retain existing file and creation workflows.
class WelcomePage extends StatelessWidget {
  const WelcomePage({
    super.key,
    this.onOpen,
    this.feedback,
    this.onCreate,
    this.recent = const [],
    this.recentError,
    this.onRetryRecent,
    this.onOpenRecent,
    this.onForgetRecent,
  });
  final Widget? feedback;
  final List<RecentLocation> recent;
  final String? recentError;
  final VoidCallback? onRetryRecent;
  final ValueChanged<String>? onOpenRecent, onForgetRecent;
  final VoidCallback? onOpen;
  final VoidCallback? onCreate;

  @override
  Widget build(BuildContext context) {
    final platform = Theme.of(context).platform;
    final profile = platform == TargetPlatform.iOS
        ? KProfile.ios
        : platform == TargetPlatform.android
        ? KProfile.android
        : KProfile.desktop;
    final design = KDesign(
      profile: profile,
      brightness: Theme.of(context).brightness,
    );
    return Theme(
      data: design.theme(),
      child: ColoredBox(
        color: design.surface,
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: (constraints.maxHeight - 48).clamp(
                  0,
                  double.infinity,
                ),
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 320),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Image.asset(
                          'branding/keeplune-mark.png',
                          width: 80,
                          height: 80,
                          excludeFromSemantics: true,
                        ),
                      ),
                      const SizedBox(height: 24),
                      Text(
                        'Keeplune',
                        textAlign: TextAlign.center,
                        style: design.typography.pageTitle,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '你的密码，安心收好',
                        textAlign: TextAlign.center,
                        style: design.typography.body.copyWith(
                          color: design.secondary,
                        ),
                      ),
                      const SizedBox(height: 32),
                      if (feedback != null) ...[
                        feedback!,
                        const SizedBox(height: 16),
                      ],
                      KButton(
                        '打开密码库',
                        key: const Key('open'),
                        icon: Icons.folder_open_outlined,
                        kind: KButtonKind.primary,
                        onPressed: onOpen,
                      ),
                      const SizedBox(height: 12),
                      KButton('新建密码库', icon: Icons.add, onPressed: onCreate),
                      if (recent.isNotEmpty || recentError != null) ...[
                        const SizedBox(height: 32),
                        RecentVaultList(
                          items: recent,
                          error: recentError,
                          onRetry: onRetryRecent,
                          onOpen: onOpenRecent,
                          onForget: onForgetRecent,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
