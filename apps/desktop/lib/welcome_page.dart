import 'package:flutter/material.dart';
import 'application/vault_access_page.dart';

import 'platform/contracts.dart';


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
  Widget build(BuildContext context) => VaultAccessPage(
    state: const VaultAccessState(hasRecords: false, hasSelection: false),
    selector: const SizedBox.shrink(),
    passwordField: const SizedBox.shrink(),
    onUnlock: null,
    onOpen: onOpen,
    onCreate: onCreate,
    feedback: feedback,
  );
}
