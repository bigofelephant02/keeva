import 'dart:typed_data';

import '../bridge/entry_detail.dart';
import '../src/rust/api.dart' show BridgeEntryDetail;
import '../vault_detail_field.dart';
import 'vault_workspace_access.dart';

typedef WorkspaceEntryDetail = ({
  BridgeEntryDetail detail,
  Uint8List? icon,
  Map<String, String> publicValues,
});

/// Publish metadata and its visible values together for the current selection.
Future<WorkspaceEntryDetail?> readWorkspaceEntryDetail({
  required VaultWorkspaceAccess access,
  required String id,
  required bool Function() isCurrent,
}) async {
  bool current() => access.active && isCurrent();
  if (!current()) return null;
  final detail = await access.detail(id);
  if (!current()) return null;
  final values = <String, String>{};
  for (final field in detail.fields) {
    if (field.empty ||
        !showsEntryFieldByDefault(field.name, protected: field.protected)) {
      continue;
    }
    final value = await access.field(id, field.name, detail.revision.toInt());
    if (!current()) return null;
    values[field.name] = value;
  }
  return (detail: detail, icon: decodeEntryIcon(detail.icon), publicValues: values);
}
