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
    colorway: host.extension<KDesign>()?.colorway ?? KColorway.slateDraft,
    highContrast: MediaQuery.maybeOf(context)?.highContrast ?? false,
  );
}

ThemeData entryTheme(BuildContext context, {KColorway? colorway}) =>
    entryDesign(context).copyWith(colorway: colorway).theme().copyWith(
      platform: Theme.of(context).platform,
    );

/// Entry routes share tokens even when pushed from the legacy workspace.
class EntryTheme extends StatelessWidget {
  const EntryTheme({super.key, required this.child, this.colorway});
  final Widget child;
  final KColorway? colorway;
  @override
  Widget build(BuildContext context) => Theme(
    data: entryTheme(context, colorway: colorway),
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
