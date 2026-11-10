import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';

import '../src/rust/api.dart';
import '../src/rust/frb_generated.dart';
import 'contracts.dart';

class DynamicRustRuntime implements CoreRuntime {
  const DynamicRustRuntime(this.libraryPath);

  final String Function() libraryPath;

  @override
  Future<void> initialize() =>
      initializeRustRuntime(ExternalLibrary.open(libraryPath()));
}

/// One initialization per application entry, with retry after a failed attempt.
class SharedCoreRuntime implements CoreRuntime {
  SharedCoreRuntime(this._runtime);

  final CoreRuntime _runtime;
  Future<void>? _initializing;

  @override
  Future<void> initialize() => _initializing ??= _start();

  Future<void> _start() async {
    try {
      await Future<void>.sync(_runtime.initialize);
    } catch (_) {
      _initializing = null;
      rethrow;
    }
  }
}

Future<void> initializeRustRuntime(ExternalLibrary library) async {
  try {
    await RustLib.init(externalLibrary: library);
    if (await bridgeAbiVersion() != 2) {
      throw StateError('Unsupported bridge ABI');
    }
  } catch (_) {
    RustLib.dispose();
    rethrow;
  }
}
