import 'package:flutter/services.dart';

import '../src/rust/api.dart' as core;
import 'contracts.dart';

/// UI transport only. Rust owns storage, validation and one-time migration.
class RustPaneWidths implements WorkspacePaneWidthStorage {
  RustPaneWidths({required this.directory, this.legacy});

  late final _writer = core.BridgePaneWidthWriter();
  final Future<String> Function() directory;
  final Future<String?> Function()? legacy;
  @override
  Future<WorkspacePaneWidths?> readPaneWidths() async {
    Object? failure;
    StackTrace? trace;
    try {
      final state = await core.workspacePaneWidths(
        directory: await directory(),
        legacy: () async {
          try {
            return await legacy?.call() ?? '{}';
          } catch (error, stack) {
            failure = error;
            trace = stack;
            return null;
          }
        },
      );
      final widths = state.widths;
      return widths == null
          ? null
          : (sidebar: widths.sidebar, entries: widths.entries);
    } on core.BridgeReadError catch (error) {
      if (failure != null) Error.throwWithStackTrace(failure!, trace!);
      throw PlatformException(code: error.name);
    }
  }

  @override
  Future<void> writePaneWidths(WorkspacePaneWidths widths) async {
    try {
      final ticket = _writer.begin();
      await _writer.write(
        ticket: ticket,
        directory: await directory(),
        widths: core.BridgePaneWidths(
          sidebar: widths.sidebar,
          entries: widths.entries,
        ),
      );
    } on core.BridgeReadError catch (error) {
      throw PlatformException(code: error.name);
    }
  }
}
