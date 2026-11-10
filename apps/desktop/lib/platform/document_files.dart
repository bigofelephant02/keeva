import '../src/rust/api.dart' show BridgeEditingAuthorization, BridgeRecoveryUnlock;
import 'contracts.dart' show VaultLocation, VaultSelectionAccess;

/// File transport is injected; only encrypted staging locators enter this layer.
abstract interface class DocumentFiles implements VaultSelectionAccess<SelectedDocument> {
  /// Re-read the same selection. The encrypted staging path can change.
  Future<SelectedDocument> refresh(String selectionId);
}

/// Scoped file-system capability for inspecting private recovery records.
abstract interface class DocumentRecoveryAccess {
  Future<int> openRecoveryRead(String selection, BigInt host, BigInt source);
  Future<void> closeRecoveryRead(BigInt host, int registration);
}

/// A writable directory lease used to clean up or resume a submitted save.
abstract interface class DocumentRestoreScopeAccess {
  Future<int> openRestoreScope(String selection, BigInt host, BigInt source);
  Future<void> closeRestoreScope(BigInt host, int registration);
}

abstract interface class DocumentRestoreAccess implements DocumentRestoreScopeAccess {
  Future<bool> claimRecovery(BridgeRecoveryUnlock receipt);
}

abstract interface class DocumentEditingAccess implements DocumentRestoreScopeAccess {
  Future<bool> claimEditing(BridgeEditingAuthorization receipt);
}

/// Resolves the separate capabilities exposed by a document transport.
extension DocumentFileCapabilities on DocumentFiles {
  DocumentRecoveryAccess requireRecoveryRead() {
    final Object transport = this;
    if (transport is DocumentRecoveryAccess) return transport;
    // TODO: Supply recovery inspection on the remaining document hosts.
    throw UnimplementedError('Document recovery read access is not configured for this host');
  }

  DocumentRestoreScopeAccess? get recoveryCleanup => switch (this) {
    DocumentRestoreScopeAccess access => access,
    _ => null,
  };

  DocumentRestoreAccess requireRecoveryWriter() {
    final Object transport = this;
    if (transport is DocumentRestoreAccess) return transport;
    // TODO: Supply recovery writer grants on the remaining document hosts.
    throw UnimplementedError('Document recovery save access is not configured for this host');
  }

  DocumentEditingAccess requireEditingWriter() {
    final Object transport = this;
    if (transport is DocumentEditingAccess) return transport;
    // TODO: Supply an editing writer grant with document save support.
    throw UnimplementedError('Document editing writer is not configured for this host');
  }
}

class SelectedDocument extends VaultLocation {
  const SelectedDocument(String id, String name, this.encryptedPath)
    : super(selection: id, name: name);

  String get id => selection;
  final String encryptedPath;
}
