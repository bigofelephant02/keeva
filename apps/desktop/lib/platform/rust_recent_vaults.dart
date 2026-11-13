import '../src/rust/api.dart';
import 'contracts.dart';

/// Translates the platform file reference into Rust's durable record.
class RustRecentVaults implements VaultRecentHistory, VaultRecentNames {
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
    title: item.title,
    format: item.format,
    readOnly: item.readOnly,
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
        readOnly: entry.readOnly,
        title: entry.title,
        format: entry.format,
      )).toList(growable: false);
    } on BridgeReadError {
      throw const PlatformFailure('recent_history', '暂时无法读取最近打开的密码库。');
    }
  }

  @override
  String? startupCandidate(bool enabled, List<VaultFileReference> files) =>
      startupRecentVault(enabled: enabled, references: files.map((file) => file.reference).toList());

  @override
  Future<VaultFileReference> remember(VaultLocation selection, {String? format}) {
    final operation = _pending.then((_) => _remember(selection, format));
    _pending = operation.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return operation;
  }

  @override
  Future<void> remove(String reference) {
    final operation = _pending.then((_) async {
      try {
        await removeRecentVault(directory: await directory(), reference: reference);
      } on BridgeReadError {
        throw const PlatformFailure('recent_history', '无法移除最近记录，请重试。');
      }
    });
    _pending = operation.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return operation;
  }

  @override
  Future<void> name(String reference, String title) {
    final operation = _pending.then((_) async {
      try {
        await nameRecentVault(directory: await directory(), reference: reference, title: title);
      } on BridgeReadError {
        throw const PlatformFailure('recent_history', '暂时无法更新密码库名称。');
      }
    });
    _pending = operation.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return operation;
  }

  Future<VaultFileReference> _remember(VaultLocation selection, String? format) async {
    try {
      final path = await directory();
      var previous = const <BridgeRecentVault>[];
      try {
        previous = await _read(path);
      } on PlatformFailure {
        // A damaged pre-upgrade index must not block recording new selections.
        // Rust still refuses to replace a damaged current index.
      }
      final retained = await files.retainFileReference(selection.selection);
      final entry = (
        reference: retained.reference,
        filename: retained.filename,
        directory: retained.directory,
        title: retained.title,
        format: format ?? retained.format,
        readOnly: retained.readOnly,
      );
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
