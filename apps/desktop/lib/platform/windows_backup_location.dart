import 'package:flutter/services.dart';

import '../src/rust/api.dart' as core;
import 'backup_location_access.dart';
import 'windows_documents.dart';

/// OS capability transport only. Rust owns reservation, selection persistence,
/// confirmation and leases; the shared settings flow owns presentation.
class WindowsBackupLocationAccess implements BackupLocationAccess {
  const WindowsBackupLocationAccess({required this.directory});
  final Future<String> Function() directory;

  @override
  Future<BackupLocationSnapshot> read() async =>
      BackupLocationSnapshot.fromCore(
        await core.readWindowsBackupLocation(directory: await directory()),
      );

  Future<BackupLocationSnapshot?> _change(bool useDefault) async {
    final value = await core.changeWindowsBackupLocation(
      directory: await directory(),
      useDefault: useDefault,
      choose: () => WindowsDocumentFiles.channel.invokeMethod<String>(
        'chooseBackupDirectory',
      ),
    );
    return value == null ? null : BackupLocationSnapshot.fromCore(value);
  }

  @override
  Future<BackupLocationSnapshot?> choose() => _change(false);

  @override
  Future<BackupLocationSnapshot> useDefault() async {
    final value = await _change(true);
    if (value == null) throw PlatformException(code: 'backup_unavailable');
    return value;
  }
}
