import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../bridge/entry_detail.dart';
import '../src/rust/api.dart' show BridgeEntryDetail, BridgeEntryField;
import '../vault_detail_field.dart';
import 'vault_workspace_access.dart';
import 'entry_field_copy_action.dart';
import 'entry_field_reveal.dart';
import 'entry_website_action.dart';

typedef WorkspaceEntryDetail = ({
  BridgeEntryDetail detail,
  Uint8List? icon,
  Map<String, String> publicValues,
});

/// Keeps the selected row's presentation together while the list is refreshed.
class WorkspaceEntrySelection {
  Map<String, dynamic>? _summary;
  Uint8List? _icon;
  int _stamp = 0;

  Map<String, dynamic>? get summary => _summary;
  String? get id => _summary?['id'] as String?;
  Uint8List? get icon => _icon;
  int get stamp => _stamp;

  void choose(Map<String, dynamic> entry) {
    clear();
    _summary = Map.unmodifiable(entry);
  }

  void refresh(Iterable<Map<String, dynamic>> entries) {
    final selected = id;
    if (selected == null) return;
    final entry = entries.where((entry) => entry['id'] == selected).firstOrNull;
    if (entry != null) _summary = Map.unmodifiable(entry);
  }

  void updateIcon(int selectionStamp, Uint8List? icon) {
    if (selectionStamp != _stamp || id == null || identical(_icon, icon)) return;
    _evictIcon();
    _icon = icon;
  }

  void clear() {
    _stamp++;
    _summary = null;
    _evictIcon();
  }

  void _evictIcon() {
    if (_icon case final bytes?) unawaited(MemoryImage(bytes).evict());
    _icon = null;
  }
}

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
    final value = await access.field(
      id,
      field.name,
      detail.revision.toInt(),
      isSelected: current,
    );
    if (!current()) return null;
    values[field.name] = value;
  }
  return (detail: detail, icon: decodeEntryIcon(detail.icon), publicValues: values);
}

/// Holds one inspector snapshot. Only the latest active read can publish it.
class WorkspaceEntryDetailState {
  final fields = WorkspaceEntryFieldActions();
  WorkspaceEntryDetail? snapshot;
  bool loading = false;
  String? error;
  int _request = 0;

  void reset() {
    _request++;
    fields.reset();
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

/// Transient field actions are tied to the inspector selection that rendered them.
class WorkspaceEntryFieldActions {
  final _reveal = EntryFieldReveal();
  final _copy = EntryFieldCopyAction();
  final _website = EntryWebsiteAction();

  bool get hasRevealedFields => _reveal.hasRevealedFields;

  void reset() {
    _reveal.reset();
    _copy.reset();
    _website.reset();
  }

  Widget row({
    required BuildContext context,
    required BridgeEntryField field,
    required WorkspaceEntryDetail? snapshot,
    required VaultWorkspaceAccess? access,
    required String id,
    required bool Function() isCurrent,
    required bool Function() canOpenWebsite,
    required void Function(VoidCallback) update,
    required ValueChanged<PlatformException> onFailure,
  }) {
    final name = field.name;
    final revision = snapshot?.detail.revision.toInt();
    final canAct = access != null && revision != null;
    final showWebsite = name == 'URL' && access?.canOpenWebsite == true;
    bool current() => context.mounted && access?.active == true && isCurrent();
    void report(PlatformException failure) => update(() => onFailure(failure));

    return VaultDetailField(
      name: name,
      protected: field.protected,
      publicValue: snapshot?.publicValues[name],
      revealedValue: _reveal.value(name),
      onToggle: canAct && !_reveal.isReading(name)
          ? () => _reveal.toggle(
                name,
                isCurrent: current,
                read: (selected) => access.field(id, name, revision, isSelected: selected),
                update: update,
                onFailure: (failure) => onFailure(failure is PlatformException && failure.message != null
                    ? failure
                    : PlatformException(code: 'field', message: '无法读取字段，请重试。')),
              )
          : null,
      onCopy: canAct && access.canCopy
          ? () => _copy.run(
                context: context,
                isCurrent: current,
                access: access,
                id: id,
                field: name,
                revision: revision,
                onFailure: report,
              )
          : null,
      showWebsite: showWebsite,
      onOpenWebsite: canAct && showWebsite && canOpenWebsite() && !_website.busy
          ? () => _website.open(
                access: access,
                id: id,
                revision: revision,
                isCurrent: () => current() && canOpenWebsite(),
                onChanged: () => update(() {}),
                onFailure: report,
              )
          : null,
    );
  }
}
