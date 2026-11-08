import 'dart:typed_data';

import 'package:flutter/services.dart';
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
Future<WorkspaceEntryDetail?> _readWorkspaceEntryDetail({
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

/// Holds one inspector snapshot. Only the latest active read can publish it.
class WorkspaceEntryDetailState {
  WorkspaceEntryDetail? snapshot;
  bool loading = false;
  String? error;
  int _request = 0;

  void reset() {
    _request++;
    snapshot = null;
    loading = false;
    error = null;
  }

  Future<void> load({
    required VaultWorkspaceAccess access,
    required String id,
    required bool Function() isCurrent,
    required void Function(VoidCallback) update,
    VoidCallback? onBegin,
    VoidCallback? onFailure,
    ValueChanged<WorkspaceEntryDetail>? onLoaded,
  }) async {
    late final int request;
    update(() {
      onBegin?.call();
      reset();
      request = _request;
      loading = true;
    });
    bool current() => request == _request && access.active && isCurrent();
    WorkspaceEntryDetail? result;
    try {
      result = await _readWorkspaceEntryDetail(
        access: access,
        id: id,
        isCurrent: current,
      );
    } catch (failure) {
      if (current()) {
        update(() {
          loading = false;
          error = (failure is PlatformException ? failure.message : null) ??
              '暂时无法加载条目详情，请重试。';
          onFailure?.call();
        });
      }
      return;
    }
    if (result == null || !current()) return;
    update(() {
      snapshot = result;
      loading = false;
    });
    onLoaded?.call(result);
  }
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
