/// File transport is injected; only encrypted staging locators enter this layer.
abstract interface class DocumentFiles {
  Future<SelectedDocument?> choose();
  Future<StagedDocument> stage();
  Future<SelectedDocument?> publish(StagedDocument stage, String name);
  Future<void> release(String id);
}

class SelectedDocument {
  const SelectedDocument(this.id, this.name, this.encryptedPath);
  final String id, name, encryptedPath;
}

class StagedDocument {
  const StagedDocument(this.id, this.directory);
  final String id, directory;
}
