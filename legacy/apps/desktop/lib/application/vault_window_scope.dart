import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'window_navigation.dart';
import 'window_session.dart';

/// Owns the Flutter presentation state for one vault window.
class VaultWindowScope extends StatelessWidget {
  const VaultWindowScope({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ProviderScope(
    overrides: [
      windowNavigationProvider.overrideWith(WindowNavigationController.new),
      windowSessionProvider.overrideWith(
        (ref) => WindowSessionController(
          resetNavigation: () =>
              ref.read(windowNavigationProvider.notifier).resetSession(),
        ),
      ),
    ],
    child: child,
  );
}
