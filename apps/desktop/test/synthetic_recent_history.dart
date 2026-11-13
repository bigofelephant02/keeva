import 'package:keeplune/platform/contracts.dart';

VaultFileReference syntheticFileReference(String id, [String? filename]) => (
  reference: id,
  filename: filename ?? '$id.kdbx',
  directory: null,
  readOnly: false,
      title: null,
      format: null,
);

class SyntheticRecentHistory implements VaultRecentHistory {
  SyntheticRecentHistory(this.load, {this.onRemember});

  final Future<List<VaultFileReference>> Function() load;
  final Future<void> Function(String)? onRemember;
  VaultFileReference? _latest;
  List<VaultFileReference>? _loaded;

  @override
  Future<List<VaultFileReference>> read() async {
    final latest = _latest;
    if (latest == null) return _loaded ??= await load();
    return [latest, ...?_loaded?.where((file) => file.reference != latest.reference)];
  }

  @override
  Future<void> remove(String reference) async {
    _loaded = (await read()).where((file) => file.reference != reference).toList();
    _latest = null;
  }

  @override
  String? startupCandidate(bool enabled, List<VaultFileReference> files) =>
      enabled ? files.firstOrNull?.reference : null;

  @override
  Future<VaultFileReference> remember(VaultLocation selection, {String? format}) async {
    await onRemember?.call(selection.selection);
    final previous = _loaded?.where((file) => file.filename == selection.name).firstOrNull;
    return _latest = previous ?? syntheticFileReference(selection.selection, selection.name);
  }
}
