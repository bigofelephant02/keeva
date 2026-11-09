import 'package:flutter/material.dart';
import 'application/vault_access_page.dart';

/// First-entry content. Commands retain existing file and creation workflows.
class WelcomePage extends StatelessWidget {
  const WelcomePage({
    super.key,
    this.onOpen,
    this.feedback,
    this.onCreate,
  });
  final Widget? feedback;
  final VoidCallback? onOpen;
  final VoidCallback? onCreate;

  @override
  Widget build(BuildContext context) => VaultAccessPage(
    state: const VaultAccessState(hasRecords: false, hasSelection: false),
    selector: const SizedBox.shrink(),
    onOpen: onOpen,
    onCreate: onCreate,
    feedback: feedback,
  );
}
