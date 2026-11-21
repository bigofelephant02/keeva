import 'package:flutter/foundation.dart' show VoidCallback;

import '../platform/contracts.dart' show ReadQuickUnlockContext;
import 'vault_creation_form_session.dart';
import 'vault_open_flow.dart';
import 'window_session.dart';

typedef VaultEntryBinding = ({
  VaultOpening opening,
  bool Function() busy,
  ({String? message, bool canReselect})? Function() feedback,
  Future<void> Function(String) unlock,
  Future<void> Function()? unlockQuick,
  ReadQuickUnlockContext? quickUnlockContext,
  Future<VaultCreationFormSession?> Function() prepareCreation,
  VaultSessionRetirement retirement,
  Future<bool> Function() retireDocumentForClose,
  void Function(VoidCallback)? listen,
  void Function(VoidCallback)? dispose,
});

