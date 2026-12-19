import 'dart:io' show Platform;

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/src/rust/frb_generated.dart';

bool _rustLibInitialized = false;

Future<void> initTestRustLib() async {
  if (_rustLibInitialized) return;
  await RustLib.init(
    externalLibrary: Platform.isAndroid
        ? ExternalLibrary.open('libkeeva_facade.so')
        : Platform.isWindows
        ? ExternalLibrary.open('keeva_facade.dll')
        : ExternalLibrary.process(iKnowHowToUseIt: true),
  );
  _rustLibInitialized = true;
}

/// 让 FRB 异步调用（KDF）真正完成：runAsync 推进真实时间，再 pump 刷新界面。
Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 20; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await t.pump();
  }
}

/// 先点输入框取得焦点再输入；禁用后重新启用的输入框会失去焦点。
Future<void> typePassword(WidgetTester t, String text) async {
  final field = find.descendant(
    of: find.byKey(const Key('password')),
    matching: find.byType(EditableText),
  );
  for (var i = 0; i < 20 && field.hitTestable().evaluate().isEmpty; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
  expect(field.hitTestable(), findsOneWidget);
  await t.tap(field);
  await t.pump();
  await t.enterText(field, text);
  await t.pump();
  final controller = t.widget<EditableText>(field).controller;
  expect(controller.text.length, text.length, reason: '输入未写入');
}

const syntheticPassword = 'synthetic-fixture-only';
