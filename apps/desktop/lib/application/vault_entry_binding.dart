import 'package:flutter/foundation.dart' show VoidCallback;
import 'package:flutter/services.dart' show PlatformException;

import 'vault_creation_form_session.dart';
import 'vault_open_flow.dart';
import 'window_session.dart';

typedef VaultEntryBinding = ({
  VaultOpening opening,
  bool Function() busy,
  ({String? message, bool canReselect})? Function() feedback,
  Future<void> Function(String) unlock,
  Future<VaultCreationFormSession?> Function() prepareCreation,
  VaultSessionRetirement retirement,
  void Function(VoidCallback)? listen,
  void Function(VoidCallback)? dispose,
});

