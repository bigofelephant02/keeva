import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

/// Text, rather than text + disclosure, shares the identity area's axis.
class VaultNameLabel extends StatelessWidget {
  const VaultNameLabel(this.name, {super.key, this.enabled = true});
  final String name;
  final bool enabled;
  @override Widget build(BuildContext context) {
    final d = KDesign.of(context);
    final color = enabled ? d.secondary : d.disabled;
    return Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center,
      children: [
        const SizedBox(width: 24),
        Flexible(child: Text(name.replaceFirst(RegExp(r'\.kdbx$', caseSensitive: false), ''),
          maxLines: 1, softWrap: false, textWidthBasis: TextWidthBasis.longestLine,
          overflow: TextOverflow.ellipsis, style: d.typography.control.copyWith(color: color))),
        const SizedBox(width: 6), Icon(Icons.expand_more, size: 18, color: color),
      ],
    );
  }
}
