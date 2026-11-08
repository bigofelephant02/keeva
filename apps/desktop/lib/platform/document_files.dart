import '../src/rust/api.dart' show BridgeEditingAuthorization, BridgeRecoveryUnlock;
import 'contracts.dart' show RecentLocation;

/// The provider may have published the new document without a verifiable reply.
const documentPublicationUncertain = 'publication_uncertain';

/// File transport is injected; only encrypted staging locators enter this layer.
abstract interface class DocumentFiles {
  Future<SelectedDocument?> choose();
  Future<StagedDocument> stage();
  Future<SelectedDocument?> publish(StagedDocument stage, String name);
  Future<void> release(String id);
  Future<String> remember(String selectionId);
  Future<List<RecentLocation>> recent();
  Future<SelectedDocument> reopen(String id);
  Future<SelectedDocument> refresh(String selectionId);
  Future<void> forget(String id);
  Future<void> clearRecent();
}

/// Optional file-system capability for inspecting private recovery records.
abstract interface class DocumentRecoveryAccess {
  Future<int?> openRecoveryRead(String selection, BigInt host, BigInt source);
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

class StagedDocument {
  const StagedDocument(this.id, this.directory);
  final String id, directory;
}
