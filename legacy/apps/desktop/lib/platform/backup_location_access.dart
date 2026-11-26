import '../src/rust/api.dart' as core;

/// Display-only location metadata. Bookmarks and write authority stay native.
class BackupLocationSnapshot {
  const BackupLocationSnapshot({
    required this.isDefault,
    required this.path,
    required this.available,
    required this.canChange,
  });
  final bool isDefault, available, canChange;
  final String path;
  core.BridgeBackupLocation toCore() => core.BridgeBackupLocation(
    isDefault: isDefault,
    path: path,
    available: available,
    canChange: canChange,
  );
  factory BackupLocationSnapshot.fromCore(core.BridgeBackupLocation value) =>
      BackupLocationSnapshot(
        isDefault: value.isDefault,
        path: value.path,
        available: value.available,
        canChange: value.canChange,
      );
  static BackupLocationSnapshot? parse(Object? raw) {
    if (raw is! Map ||
        raw.length != 4 ||
        !raw.keys.toSet().containsAll({
          'isDefault',
          'path',
          'available',
          'canChange',
        }) ||
        raw['isDefault'] is! bool ||
        raw['available'] is! bool ||
        raw['canChange'] is! bool ||
        raw['path'] is! String)
      return null;
    final path = raw['path'] as String;
    final unavailableUnknownExternal =
        path.isEmpty && raw['isDefault'] == false && raw['available'] == false;
    if (!unavailableUnknownExternal &&
        (path.isEmpty ||
            path.codeUnits.any((value) => value < 32 || value == 127) ||
            !(path.startsWith('/') ||
                RegExp(r'^[A-Za-z]:[\\/]').hasMatch(path) ||
                path.startsWith(r'\\'))))
      return null;
    return BackupLocationSnapshot(
      isDefault: raw['isDefault'] as bool,
      path: path,
      available: raw['available'] as bool,
      canChange: raw['canChange'] as bool,
    );
  }
}

/// Platform-owned directory access for the shared settings surface.
abstract interface class BackupLocationAccess {
  Future<BackupLocationSnapshot> read();

  /// A null result represents cancellation of the directory picker.
  Future<BackupLocationSnapshot?> choose();
  Future<BackupLocationSnapshot> useDefault();
}
