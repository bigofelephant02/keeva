import '../src/rust/api.dart' show BridgeEditingAuthorization, BridgeRecoveryUnlock;
import 'contracts.dart' show RecentLocation;

/// File transport is injected; only encrypted staging locators enter this layer.
abstract interface class DocumentFiles {
  Future<SelectedDocument?> choose();
  Future<void> release(String id);
  /// Persist the selected document as the startup location.
  Future<void> remember(String selectionId);
  Future<RecentLocation?> lastOpened();
  Future<SelectedDocument> reopen(String id);
  Future<SelectedDocument> refresh(String selectionId);
}

/// Scoped file-system capability for inspecting private recovery records.
abstract interface class DocumentRecoveryAccess {
  Future<int> openRecoveryRead(String selection, BigInt host, BigInt source);
  Future<void> closeRecoveryRead(BigInt host, int registration);
  Future<int> openRestoreScope(String selection, BigInt host, BigInt source);
  Future<void> closeRestoreScope(BigInt host, int registration);
}

abstract interface class DocumentRestoreAccess implements DocumentRecoveryAccess {
  Future<bool> claimRecovery(BridgeRecoveryUnlock receipt);
}

abstract interface class DocumentEditingAccess implements DocumentRecoveryAccess {
  Future<bool> claimEditing(BridgeEditingAuthorization receipt);
}

class SelectedDocument {
  const SelectedDocument(this.id, this.name, this.encryptedPath);
  final String id, name, encryptedPath;
}
