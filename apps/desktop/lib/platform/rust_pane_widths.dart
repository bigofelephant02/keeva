import '../src/rust/api.dart' as core;
import 'contracts.dart';

/// UI transport only. Rust owns storage, validation and one-time migration.
class RustPaneWidths implements WorkspacePaneWidthStorage {
  RustPaneWidths({required this.directory, this.legacy});

  final Future<String> Function() directory;
  final Future<String?> Function()? legacy;
  Future<void> _pending = Future.value();

  Future<T> _ordered<T>(Future<T> Function() action) {
    final result = _pending.then((_) => action());
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  @override
  Future<WorkspacePaneWidths?> readPaneWidths() => _ordered(() async {
    final path = await directory();
    var state = await core.workspacePaneWidths(directory: path);
    state ??= await core.workspacePaneWidths(
      directory: path,
      legacy: await legacy?.call() ?? '{}',
    );
    final widths = state?.widths;
    return widths == null
        ? null
        : (sidebar: widths.sidebar, entries: widths.entries);
  });

  @override
  Future<void> writePaneWidths(WorkspacePaneWidths widths) =>
      _ordered(() async {
        await core.updateWorkspacePaneWidths(
          directory: await directory(),
          widths: core.BridgePaneWidths(
            sidebar: widths.sidebar,
            entries: widths.entries,
          ),
        );
      });
}
