/// Encrypted document-provider transport contract. The Rust application owns
/// candidate/recovery state, conflict decisions and success acknowledgement.
/// No implementation may report success merely because a private cache saved.
abstract interface class DocumentPublication {
  /// Observe and bind the exact selected document; returns an opaque witness.
  /// A provider without conditional replacement support is not writable.
  Future<DocumentWriteCapability?> authorize(String selection);

  /// Borrow the exact Rust-owned encrypted candidate. The provider must compare
  /// the source witness immediately at its publication fence, never truncate the
  /// original first. No unsupported provider may fall back to an unsafe stream.
  Future<DocumentPublishReceipt> publish(DocumentPublishRequest request);

  /// Reconcile the same transaction after an interrupted/uncertain response.
  /// This must not publish the candidate again or silently overwrite a conflict.
  Future<DocumentPublishReceipt> reconcile(String transaction);

  /// Revoke in-flight publication by exact generation, not a global current file.
  Future<void> revoke(String capability);
}

class DocumentWriteCapability {
  const DocumentWriteCapability({
    required this.id,
    required this.sourceWitness,
  });
  final String id, sourceWitness;
}

class DocumentPublishRequest {
  const DocumentPublishRequest({
    required this.capability,
    required this.transaction,
    required this.sourceWitness,
    required this.encryptedCandidate,
  });
  final String capability, transaction, sourceWitness;
  // Opaque candidate reference, not an arbitrary path or user-supplied bytes.
  final String encryptedCandidate;
}

enum DocumentPublishOutcome {
  verified,
  conflict,
  unavailable,
  uncertain,
  revoked,
}

class DocumentPublishReceipt {
  const DocumentPublishReceipt({
    required this.transaction,
    required this.outcome,
    this.sourceWitness,
  });
  final String transaction;
  final DocumentPublishOutcome outcome;
  final String? sourceWitness;
}
