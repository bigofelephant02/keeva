import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import '../bridge/entry_detail.dart';
import '../src/rust/api.dart' show BridgeEntryDetail, BridgeEntryField;
import '../vault_detail_field.dart';
import 'vault_workspace_access.dart';
import 'entry_field_reveal.dart';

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

/// Copy and browser actions depend on the current session's system capabilities.
Widget workspaceEntryField({
  required BridgeEntryField field,
  required VaultWorkspaceAccess? access,
  required String? publicValue,
  required EntryFieldReveal reveal,
  required VoidCallback onToggle,
  required VoidCallback onCopy,
  required VoidCallback? onOpenWebsite,
}) {
  final name = field.name;
  return VaultDetailField(
    name: name,
    protected: field.protected,
    publicValue: publicValue,
    revealedValue: reveal.value(name),
    onToggle: reveal.isReading(name) ? null : onToggle,
    showWebsite: name == 'URL' && access?.canOpenWebsite == true,
    onOpenWebsite: onOpenWebsite,
    onCopy: access?.canCopy == true ? onCopy : null,
  );
}
