import 'dart:io' show Platform;

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/src/rust/frb_generated.dart';

bool _rustLibInitialized = false;

Future<void> initTestRustLib() async {
  if (_rustLibInitialized) return;
  await RustLib.init(
    externalLibrary: Platform.isAndroid || Platform.isLinux
        ? ExternalLibrary.open('libkeeva_facade.so')
        : Platform.isWindows
        ? ExternalLibrary.open('keeva_facade.dll')
        : ExternalLibrary.process(iKnowHowToUseIt: true),
  );
  _rustLibInitialized = true;
}

/// 让 FRB 异步调用真正完成：runAsync 推进真实时间，再 pump 刷新界面。
Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 20; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await t.pump();
  }
}
