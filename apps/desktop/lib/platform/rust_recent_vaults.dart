import '../src/rust/api.dart';
import 'contracts.dart';

/// Translates the platform file reference into Rust's durable record.
class RustRecentVaults implements VaultRecentHistory, VaultRecentNames {
  RustRecentVaults({
    required this.directory,
    required this.files,
    this.identifyFileReference,
    this.releaseFileReference,
  });

  final Future<String> Function() directory;
  final VaultFileReferenceAccess files;
  final Future<String> Function(String)? identifyFileReference;
  final Future<void> Function(String)? releaseFileReference;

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
    try {
      final path = await directory();
      if (releaseFileReference != null) {
        await finishRecentGrantRetirements(directory: path, release: _release);
      }
      final entries = await _read(path);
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

  Future<bool> _release(String reference) async {
    try {
      await releaseFileReference!(reference);
      return true;
    } on PlatformFailure {
      return false;
    }
  }

  @override
  Future<void> remove(String reference) async {
    try {
      await removeRecentVault(
        directory: await directory(),
        reference: reference,
        releasesGrants: releaseFileReference != null,
        release: _release,
      );
    } on BridgeReadError {
      throw const PlatformFailure('recent_history', '无法移除最近记录，请重试。');
    }
  }

  @override
  Future<void> name(String reference, String title) async {
    try {
      await nameRecentVault(directory: await directory(), reference: reference, title: title);
    } on BridgeReadError {
      throw const PlatformFailure('recent_history', '暂时无法更新密码库名称。');
    }
  }

  @override
  Future<VaultFileReference> remember(VaultLocation selection, {String? format}) async {
    Object? capabilityError;
    try {
      final path = await directory();
      try {
        await _read(path);
      } on PlatformFailure {
        // Rust can admit a selection without a legacy platform index.
      }
      final entry = await rememberRecentVaultWithGrant(
        directory: path,
        releasesGrants: releaseFileReference != null,
        format: format,
        identify: () async {
          try {
            final identify = identifyFileReference;
            if (identify == null) {
              // TODO: Bind an exact reference lookup on hosts with releasable grants.
              throw UnimplementedError('File reference lookup is not configured');
            }
            return await identify(selection.selection);
          } catch (error) {
            capabilityError = error;
            return null;
          }
        },
        retain: () async {
          try {
            return _encode(await files.retainFileReference(selection.selection));
          } catch (error) {
            capabilityError = error;
            return null;
          }
        },
        release: _release,
      );
      return (
        reference: entry.reference,
        filename: entry.filename,
        directory: entry.directory,
        title: entry.title,
        format: entry.format,
        readOnly: entry.readOnly,
      );
    } on BridgeReadError {
      throw capabilityError ??
          const PlatformFailure('recent_history', '未能记住本次打开的密码库。');
    }
  }
}
