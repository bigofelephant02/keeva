import '../src/rust/api.dart';
import 'contracts.dart';

BridgeRecentVault _encode(VaultFileReference item) => BridgeRecentVault(
  reference: item.reference,
  filename: item.filename,
  directory: item.directory,
  title: item.title,
  format: item.format,
  readOnly: item.readOnly,
);

Future<List<VaultFileReference>> importLegacyReferences(
  BridgeLegacyReferenceFormat format,
  String? payload,
  Future<VaultFileReference> Function(String) describe,
) async {
  try {
    final records = await importLegacyFileReferences(
      format: format,
      payload: payload,
      describe: (id) async {
        try {
          return _encode(await describe(id));
        } on Exception {
          return null;
        }
      },
    );
    return records.map(_decode).toList(growable: false);
  } on BridgeReadError {
    throw const PlatformFailure('recent_history', '无法读取以前打开的密码库。');
  }
}

VaultFileReference _decode(BridgeRecentVault entry) => (
  reference: entry.reference,
  filename: entry.filename,
  directory: entry.directory,
  readOnly: entry.readOnly,
  title: entry.title,
  format: entry.format,
);

/// Translates the platform file reference into Rust's durable record.
class RustRecentVaults implements VaultRecentHistory {
  RustRecentVaults({
    required this.directory,
    required this.files,
    this.identifyFileReference,
    this.recentSource,
    this.releaseFileReference,
  });

  final Future<String> Function() directory;
  final VaultFileReferenceAccess files;
  final Future<String> Function(String)? identifyFileReference;
  final Future<BridgeRecentSource> Function(String)? recentSource;
  final Future<void> Function(String)? releaseFileReference;

  Future<List<BridgeRecentVault>> _read(String path) async {
    Object? legacyFailure;
    StackTrace? legacyTrace;
    try {
      return await readRecentVaultHistory(
        directory: path,
        releasesGrants: releaseFileReference != null,
        legacy: () async {
          try {
            return (await files.legacyFileReferences()).map(_encode).toList();
          } catch (failure, trace) {
            legacyFailure = failure;
            legacyTrace = trace;
            return null;
          }
        },
        release: _release,
      );
    } on BridgeReadError {
      if (legacyFailure != null)
        Error.throwWithStackTrace(legacyFailure!, legacyTrace!);
      rethrow;
    }
  }

  @override
  Future<List<VaultFileReference>> read() async {
    try {
      final entries = await _read(await directory());
      return entries.map(_decode).toList(growable: false);
    } on BridgeReadError {
      throw const PlatformFailure('recent_history', '暂时无法读取最近打开的密码库。');
    }
  }

  Future<bool> _release(String reference) async {
    try {
      await releaseFileReference!(reference);
      return true;
    } catch (_) {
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
  Future<VaultFileReference> remember(
    VaultLocation selection, {
    String? format,
    BridgeRecentSource? source,
  }) async {
    Object? capabilityError;
    try {
      final path = await directory();
      final entry = await rememberRecentVaultWithGrant(
        directory: path,
        observeSource: () async {
          try {
            return source ?? await recentSource?.call(selection.selection);
          } catch (error) {
            capabilityError = error;
            return null;
          }
        },
        releasesGrants: releaseFileReference != null,
        format: format,
        legacy: () async {
          try {
            return (await files.legacyFileReferences()).map(_encode).toList();
          } catch (_) {
            return null;
          }
        },
        identify: () async {
          try {
            final identify = identifyFileReference;
            if (identify == null) {
              // TODO: Bind an exact reference lookup on hosts with releasable grants.
              throw UnimplementedError(
                'File reference lookup is not configured',
              );
            }
            return await identify(selection.selection);
          } catch (error) {
            capabilityError = error;
            return null;
          }
        },
        retain: (expected) async {
          try {
            return _encode(
              await files.retainFileReference(
                selection.selection,
                expectedReference: expected,
              ),
            );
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
