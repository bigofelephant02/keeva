import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

KDesign entryDesign(BuildContext context) {
  final host = Theme.of(context);
  return KDesign(
    profile: switch (host.platform) {
      TargetPlatform.iOS => KProfile.ios,
      TargetPlatform.android => KProfile.android,
      _ => KProfile.desktop,
    },
    brightness: host.brightness,
  );
}

/// Entry routes share tokens even when pushed from the legacy workspace.
class EntryTheme extends StatelessWidget {
  const EntryTheme({super.key, required this.child, this.colorway});
  final Widget child;
  final KColorway? colorway;
  @override
  Widget build(BuildContext context) =>
      Theme(
        data: entryDesign(context).copyWith(
          colorway: colorway,
          highContrast: colorway == null
              ? null
              : MediaQuery.maybeOf(context)?.highContrast,
        ).theme(),
        child: child,
      );
}

class EntryFieldLabel extends StatelessWidget {
  const EntryFieldLabel(this.label, {super.key});
  final String label;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: KSpace.labelField),
    child: Align(
      alignment: Alignment.centerLeft,
      child: Text(label, style: KDesign.of(context).typography.control),
    ),
  );
}
