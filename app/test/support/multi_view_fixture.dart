import 'dart:ui' show FlutterView, Scene, SemanticsUpdate, Size;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Uses Flutter's real View tree without submitting secondary scenes to the
/// single-view test engine, matching Flutter's own multi_view_testing fixture.
class SecondaryTestView extends TestFlutterView {
  SecondaryTestView(FlutterView view, {this.viewId = 100})
    : super(
        view: view,
        platformDispatcher: view.platformDispatcher as TestPlatformDispatcher,
        display: view.display as TestDisplay,
      );

  @override
  final int viewId;

  @override
  void render(Scene scene, {Size? size}) {}

  @override
  void updateSemantics(SemanticsUpdate update) {}
}

class MultiViewTestDispatcher extends TestPlatformDispatcher {
  MultiViewTestDispatcher(TestPlatformDispatcher dispatcher)
    : currentViews = dispatcher.views.toList(),
      super(platformDispatcher: dispatcher);

  final List<TestFlutterView> currentViews;

  @override
  Iterable<TestFlutterView> get views => currentViews;
}

Future<Object?> dispatchWindowCall(
  WidgetTester tester,
  String method, [
  Map<String, Object?>? arguments,
]) async {
  const codec = StandardMethodCodec();
  Object? reply;
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'keelune/platform',
    codec.encodeMethodCall(MethodCall(method, arguments)),
    (data) => reply = codec.decodeEnvelope(data!),
  );
  return reply;
}
