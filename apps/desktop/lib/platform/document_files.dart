import 'contracts.dart' show QuickUnlockContext, VaultLocation, VaultSelectionAccess;

/// File transport is injected; only encrypted staging locators enter this layer.
abstract interface class DocumentFiles
    implements VaultSelectionAccess<SelectedDocument> {
  /// Re-read the same selection. The encrypted staging path can change.
  Future<SelectedDocument> refresh(String selectionId);
}

/// Optional protected store for the exact adopted document and Core source.
abstract interface class DocumentQuickUnlockAccess {
  Future<QuickUnlockContext> readQuickUnlockContext(
    String selection,
    BigInt host,
    BigInt source,
  );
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

/// Some hosts use different OS grants for retiring a saved record and
/// authorizing a write to the selected document.
abstract interface class DocumentRecoveryCleanupAccess {
  DocumentRestoreScopeAccess get cleanupAccess;
}

abstract interface class DocumentRestoreAccess
    implements DocumentRestoreScopeAccess {}

abstract interface class DocumentEditingAccess
    implements DocumentRestoreScopeAccess {}

/// Resolves the separate capabilities exposed by a document transport.
extension DocumentFileCapabilities on DocumentFiles {
  DocumentRecoveryAccess requireRecoveryRead() {
    final Object transport = this;
    if (transport is DocumentRecoveryAccess) return transport;
    // TODO: Supply recovery inspection on the remaining document hosts.
    throw UnimplementedError(
      'Document recovery read access is not configured for this host',
    );
  }

  DocumentRestoreScopeAccess? get recoveryCleanup => switch (this) {
    DocumentRecoveryCleanupAccess transport => transport.cleanupAccess,
    DocumentRestoreScopeAccess access => access,
    _ => null,
  };

  DocumentRestoreAccess requireRecoveryWriter() {
    final Object transport = this;
    if (transport is DocumentRestoreAccess) return transport;
    // TODO: Supply recovery writer grants on the remaining document hosts.
    throw UnimplementedError(
      'Document recovery save access is not configured for this host',
    );
  }

  DocumentEditingAccess requireEditingWriter() {
    final Object transport = this;
    if (transport is DocumentEditingAccess) return transport;
    // TODO: Supply an editing writer grant with document save support.
    throw UnimplementedError(
      'Document editing writer is not configured for this host',
    );
  }
}

class SelectedDocument extends VaultLocation {
  const SelectedDocument(String id, String name, this.encryptedPath)
    : super(selection: id, name: name);

  String get id => selection;
  final String encryptedPath;
}
