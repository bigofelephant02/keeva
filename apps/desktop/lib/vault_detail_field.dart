import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

/// Shared reading row. The workspace supplies only authorized field values
/// and the commands available for the current session.
class VaultDetailField extends StatelessWidget {
  const VaultDetailField({
    super.key,
    required this.name,
    required this.label,
    required this.protected,
    this.publicValue,
    this.revealedValue,
    this.onToggle,
    this.onOpenWebsite,
    this.onCopy,
    this.showToggle = false,
    this.showWebsite = false,
  });

  final String name, label;
  final bool protected, showToggle, showWebsite;
  final String? publicValue, revealedValue;
  final VoidCallback? onToggle, onOpenWebsite, onCopy;

  @override
  Widget build(BuildContext context) => KDetailField(
    label: name == 'Notes' ? null : label,
    monospace: name == 'Password',
    value: !protected && publicValue != null
        ? SelectableText(publicValue!)
        : Text(
            revealedValue ??
                (protected && name != 'Notes' ? '••••••••' : '未显示'),
          ),
    actions: [
      if (showWebsite)
        KIconButton(
          key: const Key('open-entry-url'),
          tooltip: '打开网址',
          onPressed: onOpenWebsite,
          icon: const Icon(Icons.open_in_new, semanticLabel: '打开网址'),
        ),
      if (showToggle)
        KIconButton(
          tooltip: revealedValue == null ? '查看' : '隐藏',
          onPressed: onToggle,
          icon: Icon(
            revealedValue == null
                ? Icons.visibility_outlined
                : Icons.visibility_off_outlined,
            semanticLabel: '${revealedValue == null ? '查看' : '隐藏'}$label',
          ),
        ),
      if (onCopy != null)
        KIconButton(
          tooltip: '复制',
          onPressed: onCopy,
          icon: Icon(Icons.copy_outlined, semanticLabel: '复制$label'),
        ),
    ],
  );
}
