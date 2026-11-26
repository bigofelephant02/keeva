import 'package:flutter/services.dart';

import '../platform/content_actions.dart';
import '../application/platform_error_text.dart';
import 'editing_state.dart';

PlatformException _failure(String reason) {
  final base = PlatformException(code: 'website', details: {'reason': reason});
  return PlatformException(
    code: 'website',
    message: PlatformErrorText.of(base),
    details: base.details,
  );
}

/// Opens an entry's address through the openEntryWebsite effect flow. Rust
/// decides validity and the address; the UI maps the reason to text.
Future<void> openEntryWebsite(
  BridgeUnlockState session,
  String entryID,
  int revision, {
  required EntryWebsiteLauncher launcher,
  required bool Function() isCurrent,
}) async {
  if (!isCurrent() || revision < 0 || revision > 0x7fffffffffffffff) {
    throw _failure('stale');
  }
  final failure = await launcher.open(
    host: session.host,
    handle: session.handle,
    epoch: session.epoch,
    entryId: entryID,
    revision: revision,
  );
  if (!isCurrent()) {
    throw _failure('stale');
  }
  if (failure == 'unimplemented') {
    // TODO: Register the openUrl capability when bringing up a new host.
    throw UnimplementedError(
      'openUrl capability is not registered for this host',
    );
  }
  if (failure != null) {
    throw _failure(failure);
  }
}
