import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:keeplune/main.dart' show coreChannel;
import 'package:keeplune/src/rust/api.dart' as frb;
import 'package:keeplune/src/rust/frb_generated.dart';

/// Synthetic typed transport for Widget tests only; never bundled with the app.
class SyntheticRustApi implements RustLibApi {
  @override
  Future<frb.BridgeHostState> crateApiHostStateTyped({
    required BigInt hostHandle,
  }) async {
    String? raw;
    try {
      raw = await coreChannel.invokeMethod<String>('snapshot');
    } on PlatformException catch (error) {
      if (error.code == 'synthetic_host_locked')
        throw frb.BridgeReadError.locked;
      throw frb.BridgeReadError.internal;
    }
    final state = raw == null ? null : jsonDecode(raw) as Map;
    return frb.BridgeHostState(
      generation: BigInt.from((state?['generation'] as int?) ?? 0),
      sessions: [
        for (final session
            in (state?['sessions'] as List? ??
                [
                  {'handle': 1, 'epoch': 1, 'unlocked': true},
                ]))
          frb.BridgeHostSession(
            handle: BigInt.from(session['handle'] as int),
            epoch: BigInt.from(session['epoch'] as int),
            unlocked: session['unlocked'] as bool,
          ),
      ],
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError(
    'No synthetic FRB implementation for this query',
  );
}

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  RustLib.initMock(api: SyntheticRustApi());
  await testMain();
}
