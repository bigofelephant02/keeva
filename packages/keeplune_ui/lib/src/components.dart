import 'package:flutter/material.dart';
import 'tokens.dart';

enum KButtonKind { primary, secondary, quiet, danger }

class KButton extends StatelessWidget {
  const KButton(this.label, {super.key, this.onPressed, this.kind = KButtonKind.secondary, this.icon, this.busy = false, this.autofocus = false});
  final String label;
  final VoidCallback? onPressed;
  final KButtonKind kind;
  final IconData? icon;
  final bool busy, autofocus;
  @override
  Widget build(BuildContext context) {
    final d = KDesign.of(context);
    final filled = kind == KButtonKind.primary || kind == KButtonKind.danger;
    final color = kind == KButtonKind.danger ? d.danger : d.accent;
    final foreground = filled ? (kind == KButtonKind.primary ? d.onAccent : d.surface) : kind == KButtonKind.quiet ? d.accent : d.text;
    return TextButton(
      onPressed: busy ? null : onPressed, autofocus: autofocus,
      style: ButtonStyle(
        animationDuration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : KMotion.feedback,
        minimumSize: WidgetStatePropertyAll(Size(d.profile.target, d.profile.target)),
        padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 14, vertical: 7)),
        foregroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? d.secondary.withValues(alpha: .55) : foreground),
        backgroundColor: WidgetStateProperty.resolveWith((s) => filled ? (s.contains(WidgetState.disabled) ? d.navigation : color) : kind == KButtonKind.secondary ? d.surface : Colors.transparent),
        overlayColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.pressed) ? d.text.withValues(alpha: .10) : s.contains(WidgetState.hovered) ? d.text.withValues(alpha: .05) : Colors.transparent),
        side: WidgetStateProperty.resolveWith((s) => BorderSide(color: s.contains(WidgetState.focused) ? d.accent : kind == KButtonKind.secondary ? d.separator : Colors.transparent, width: s.contains(WidgetState.focused) ? 2 : 1)),
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(KRadius.control))),
        textStyle: WidgetStatePropertyAll(TextStyle(fontSize: d.profile.bodySize, fontWeight: FontWeight.w500)),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (busy) ...[SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: foreground)), const SizedBox(width: 8)]
        else if (icon != null) ...[Icon(icon, size: d.profile.iconSize), const SizedBox(width: 8)],
        Flexible(child: Text(label, textAlign: TextAlign.center)),
      ]),
    );
  }
}

class KIconAction extends StatelessWidget {
  const KIconAction({super.key, required this.icon, required this.label, this.onPressed, this.selected = false});
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool selected;
  @override
  Widget build(BuildContext context) {
    final d = KDesign.of(context);
    return SizedBox(width: d.profile.target, height: d.profile.target,
      child: IconButton(onPressed: onPressed, tooltip: label, iconSize: d.profile.iconSize,
        color: selected ? d.accent : d.secondary, padding: EdgeInsets.zero,
        icon: Icon(icon, semanticLabel: label)),
    );
  }
}

class KField extends StatelessWidget {
  const KField({super.key, required this.label, this.controller, this.hint, this.help, this.error, this.obscure = false, this.enabled = true, this.readOnly = false, this.trailing, this.lines = 1, this.onChanged, this.onSubmitted, this.keyboardType, this.inputAction});
  final String label;
  final TextEditingController? controller;
  final String? hint, help, error;
  final bool obscure, enabled, readOnly;
  final Widget? trailing;
  final int lines;
  final ValueChanged<String>? onChanged, onSubmitted;
  final TextInputType? keyboardType;
  final TextInputAction? inputAction;
  @override
  Widget build(BuildContext context) {
    final d = KDesign.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (label.isNotEmpty) ...[
        Text(label, style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500)),
        const SizedBox(height: 6),
      ],
      ConstrainedBox(constraints: BoxConstraints(minHeight: d.profile.fieldHeight), child: TextField(
        controller: controller, obscureText: obscure, enabled: enabled, readOnly: readOnly,
        maxLines: obscure ? 1 : lines, keyboardType: keyboardType, textInputAction: inputAction,
        onChanged: onChanged, onSubmitted: onSubmitted,
        autofillHints: null, enableSuggestions: !obscure, autocorrect: false,
        enableIMEPersonalizedLearning: false,
        decoration: InputDecoration(hintText: hint, suffixIcon: trailing,
          enabledBorder: error == null ? null : OutlineInputBorder(borderRadius: BorderRadius.circular(KRadius.control), borderSide: BorderSide(color: d.danger))),
      )),
      if (error != null || help != null) ...[
        const SizedBox(height: 6),
        Text(error ?? help!, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: error == null ? d.secondary : d.danger)),
      ],
    ]);
  }
}

enum KNoticeKind { info, error, warning, success }

class KNotice extends StatelessWidget {
  const KNotice(this.message, {super.key, this.kind = KNoticeKind.info, this.action});
  final String message;
  final KNoticeKind kind;
  final Widget? action;
  @override
  Widget build(BuildContext context) {
    final d = KDesign.of(context);
    final color = switch (kind) { KNoticeKind.info => d.accent, KNoticeKind.error => d.danger, KNoticeKind.warning => d.warning, KNoticeKind.success => d.success };
    return Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: color.withValues(alpha: d.dark ? .10 : .06), borderRadius: BorderRadius.circular(8)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(switch (kind) { KNoticeKind.info => Icons.info_outline, KNoticeKind.error => Icons.error_outline, KNoticeKind.warning => Icons.warning_amber_rounded, KNoticeKind.success => Icons.check_circle_outline }, size: 18, color: color),
          const SizedBox(width: 8), Expanded(child: Text(message)),
        ]),
        if (action != null) Align(alignment: Alignment.centerRight, child: Padding(padding: const EdgeInsets.only(top: 8), child: action!)),
      ]),
    );
  }
}

class KListRow extends StatelessWidget {
  const KListRow({super.key, required this.title, this.subtitle, this.icon = Icons.key_outlined, this.selected = false, this.trailing, this.onTap});
  final String title;
  final String? subtitle;
  final IconData icon;
  final bool selected;
  final Widget? trailing;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final d = KDesign.of(context);
    return Material(color: selected ? d.selection : Colors.transparent, borderRadius: BorderRadius.circular(7),
      child: InkWell(onTap: onTap, borderRadius: BorderRadius.circular(7), child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: d.profile.rowHeight),
        child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10), child: Row(children: [
          Icon(icon, size: d.profile.iconSize, color: selected ? d.accent : d.secondary), const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500)),
            if (subtitle != null) Text(subtitle!, maxLines: 2, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall),
          ])),
          if (trailing != null) ...[const SizedBox(width: 8), trailing!],
        ])),
      )),
    );
  }
}

class KContentState extends StatelessWidget {
  const KContentState({super.key, required this.title, required this.description, this.loading = false, this.action});
  final String title, description;
  final bool loading;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [
    if (loading) const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)) else Icon(Icons.inbox_outlined, color: KDesign.of(context).secondary),
    const SizedBox(height: 12), Text(title, style: Theme.of(context).textTheme.titleMedium, textAlign: TextAlign.center),
    const SizedBox(height: 8), Text(description, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
    if (action != null) Padding(padding: const EdgeInsets.only(top: 16), child: action!),
  ])));
}

class KConfirmDialog extends StatelessWidget {
  const KConfirmDialog({super.key, required this.title, required this.message, required this.confirmLabel, this.danger = false});
  final String title, message, confirmLabel;
  final bool danger;
  @override
  Widget build(BuildContext context) => Dialog(
    backgroundColor: KDesign.of(context).surface,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(KRadius.dialog)),
    insetPadding: const EdgeInsets.all(24),
    child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420), child: SingleChildScrollView(child: Padding(
      padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(title, style: Theme.of(context).textTheme.titleLarge), const SizedBox(height: 12), Text(message),
        const SizedBox(height: 24), Wrap(alignment: WrapAlignment.end, spacing: 8, runSpacing: 8, children: [
          KButton('取消', autofocus: true, onPressed: () => Navigator.pop(context, false)),
          KButton(confirmLabel, kind: danger ? KButtonKind.danger : KButtonKind.primary, onPressed: () => Navigator.pop(context, true)),
        ]),
      ]),
    ))),
  );
}
