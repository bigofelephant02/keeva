import '../src/rust/api.dart';
import 'contracts.dart';

/// Translates the platform file reference into Rust's durable record.
class RustRecentVaults implements VaultRecentHistory {
  RustRecentVaults({
    required this.directory,
    required this.files,
    this.releaseFileReference,
  });

  final Future<String> Function() directory;
  final VaultFileReferenceAccess files;
  final Future<void> Function(String)? releaseFileReference;
  Future<void> _pending = Future.value();
  final _retired = <String>{};

  BridgeRecentVault _encode(VaultFileReference item) => BridgeRecentVault(
    reference: item.reference,
    filename: item.filename,
    directory: item.directory,
  );

  Future<List<BridgeRecentVault>> _read(String path) async {
    final current = await recentVaults(directory: path);
    if (current != null) return current;
    final legacy = await files.legacyFileReferences();
    return (await recentVaults(
      directory: path,
      legacy: legacy.map(_encode).toList(),
    ))!;
  }

  @override
  Future<List<VaultFileReference>> read() async {
    await _pending;
    try {
      final entries = await _read(await directory());
      return entries.map((entry) => (
        reference: entry.reference,
        filename: entry.filename,
        directory: entry.directory,
        readOnly: false,
      )).toList(growable: false);
    } on BridgeReadError {
      throw const PlatformFailure('recent_history', '暂时无法读取最近打开的密码库。');
    }
  }

  @override
  String? startupCandidate(bool enabled, List<VaultFileReference> files) =>
      startupRecentVault(enabled: enabled, references: files.map((file) => file.reference).toList());

  @override
  Future<VaultFileReference> remember(VaultLocation selection) {
    final operation = _pending.then((_) => _remember(selection));
    _pending = operation.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return operation;
  }

  Future<VaultFileReference> _remember(VaultLocation selection) async {
    try {
      final path = await directory();
      var previous = const <BridgeRecentVault>[];
      try {
        previous = await _read(path);
      } on PlatformFailure {
        // A damaged pre-upgrade index must not block recording new selections.
        // Rust still refuses to replace a damaged current index.
      }
      final entry = await files.retainFileReference(selection.selection);
      final release = releaseFileReference;
      _retired.remove(entry.reference);
      try {
        final removed = await rememberRecentVault(directory: path, entry: _encode(entry));
        if (removed != null && release != null) _retired.add(removed);
      } on BridgeReadError {
        if (release != null && !previous.any((item) => item.reference == entry.reference)) {
          // Publication could have committed before the storage error. Confirm
          // the reference is absent before relinquishing its system grant.
          final current = await recentVaults(directory: path);
          if (current != null && !current.any((item) => item.reference == entry.reference)) {
            _retired.add(entry.reference);
          }
        }
        rethrow;
      } finally {
        if (release != null) {
          for (final reference in _retired.toList()) {
            try {
              await release(reference);
              _retired.remove(reference);
            } on PlatformFailure {
              // Retrying capability cleanup does not undo the committed history.
            }
          }
        }
      }
      return entry;
    } on BridgeReadError {
      throw const PlatformFailure('recent_history', '未能记住本次打开的密码库。');
    }
  }
}
