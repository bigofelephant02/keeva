import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

bool _registered = false;

/// Call at application startup when consuming the bundled font assets.
void registerKeepluneFontLicenses() {
  if (_registered) return;
  _registered = true;
  LicenseRegistry.addLicense(() async* {
    final text = await rootBundle.loadString(
      'packages/keeplune_ui/assets/fonts/harmonyos_sans_sc_3500/LICENSE.txt',
    );
    yield LicenseEntryWithLineBreaks([
      'HarmonyOS Sans Fonts',
    ], text.replaceAll(String.fromCharCode(0), ''));
  });
}
