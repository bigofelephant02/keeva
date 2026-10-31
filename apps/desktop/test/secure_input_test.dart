import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:keeplune/protected_clipboard.dart';
import 'package:keeplune/secure_input.dart';

class InputSlot {
  InputSlot(this.id, {this.type = 'dev.keeplune/secure-input'});
  final String type;
  final int id;
  int revision = 0;
  bool disposed = false;
  final values = <String>[];
  final settings = <Map>[];
  Completer<Object?>? heldReplace;
  String get name => '$type/$id';
}

class InputHost {
  final slots = <InputSlot>[];
  final creationParameters = <Map>[];
  Completer<Object?>? heldCreation;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  void install() {
    messenger.setMockMethodCallHandler(
      const MethodChannel('dev.keeplune/core'),
      (call) async {
        if (call.method == 'clipboardContext') return 'synthetic-input-context';
        return null;
      },
    );
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
      call,
    ) async {
      if (call.method == 'create') {
        final args = call.arguments as Map;
        final slot = InputSlot(
          args['id'] as int,
          type: args['viewType'] as String,
        );
        slots.add(slot);
        final params = args['params'] as Uint8List;
        creationParameters.add(
          const StandardMessageCodec().decodeMessage(
            ByteData.sublistView(params),
          ) as Map,
        );
        messenger.setMockMethodCallHandler(MethodChannel(slot.name), (
          call,
        ) async {
          if (call.method == 'replace') {
            slot.values.add((call.arguments as Map)['value'] as String);
            slot.revision++;
            if (slot.heldReplace != null) return slot.heldReplace!.future;
            return {'revision': slot.revision};
          }
          if (call.method == 'settings')
            slot.settings.add(call.arguments as Map);
          if (call.method == 'dispose') slot.disposed = true;
          return null;
        });
        if (heldCreation != null) return heldCreation!.future;
      }
      return null;
    });
  }

  Future<void> event(InputSlot slot, String method, [Object? arguments]) async {
    final done = Completer<void>();
    // ignore: deprecated_member_use
    messenger.handlePlatformMessage(
      slot.name,
      const StandardMethodCodec().encodeMethodCall(
        MethodCall(method, arguments),
      ),
      (_) => done.complete(),
    );
    await done.future;
  }

  void uninstall() {
    messenger.setMockMethodCallHandler(
      const MethodChannel('dev.keeplune/core'),
      null,
    );
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
    for (final slot in slots) {
      messenger.setMockMethodCallHandler(MethodChannel(slot.name), null);
    }
  }
}

Widget input(
  TextEditingController controller, {
  bool concealed = true,
  ValueChanged<String>? submitted,
}) => MaterialApp(
  home: Scaffold(
    body: Center(
      child: SizedBox(
        width: 320,
        child: protectedTextField(
          TextField(
            controller: controller,
            obscureText: concealed,
            onSubmitted: submitted,
            decoration: const InputDecoration(
              label: ExcludeSemantics(child: Text('主密码')),
            ),
          ),
        ),
      ),
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    protectedClipboard.invalidate();
  });

  testWidgets('native search scales control geometry with text size', (
    tester,
  ) async {
    final host = InputHost()..install();
    final controller = TextEditingController();
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Scaffold(
            body: SizedBox(
              width: 320,
              child: platformSearchField(TextField(controller: controller)),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(host.slots.single.settings.last['fontSize'], 28);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    controller.dispose();
    host.uninstall();
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets(
    'Mac search uses a named native control and rejects late edits and navigation',
    (tester) async {
      final host = InputHost()..install();
      final controller = TextEditingController(text: 'initial-query');
      final focus = FocusNode();
      final queries = <String>[], moves = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 320,
              child: platformSearchField(
                TextField(
                  controller: controller,
                  focusNode: focus,
                  onChanged: queries.add,
                ),
                onNavigate: moves.add,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final slot = host.slots.single;
      expect(slot.type, 'dev.keeplune/search-input');
      expect(host.creationParameters.single['label'], '搜索条目');
      expect(find.byType(EditableText), findsNothing);
      await host.event(slot, 'changed', {'revision': 100, 'value': 'mail'});
      await tester.pumpAndSettle();
      expect(controller.text, 'mail');
      expect(queries, ['mail']);
      await host.event(slot, 'navigate', 1);
      await host.event(slot, 'navigate', -1);
      await host.event(slot, 'navigate', 99);
      expect(moves, [1, -1]);
      protectedClipboard.invalidate();
      await host.event(slot, 'changed', {'revision': 101, 'value': 'late'});
      await host.event(slot, 'navigate', 1);
      expect(controller.text, 'mail');
      expect(moves, [1, -1]);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(slot.disposed, isTrue);
      controller.dispose();
      focus.dispose();
      host.uninstall();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'concealed Mac inputs use the platform surface and never create editable Flutter semantics',
    (tester) async {
      final host = InputHost()..install();
      final controller = TextEditingController(text: 'synthetic-initial');
      await tester.pumpWidget(input(controller));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      expect(find.byType(EditableText), findsNothing);
      expect(find.text('synthetic-initial'), findsNothing);
      expect(host.slots.single.values, ['synthetic-initial']);
      expect(host.creationParameters.single['label'], '主密码');
      expect(host.creationParameters.single.containsKey('value'), isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(host.slots.single.disposed, isTrue);
      expect(controller.text, 'synthetic-initial');
      controller.dispose();
      host.uninstall();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'native user edits and submission update the UI controller without echoing values',
    (tester) async {
      final host = InputHost()..install();
      final controller = TextEditingController();
      String? submitted;
      await tester.pumpWidget(
        input(controller, submitted: (value) => submitted = value),
      );
      await tester.pumpAndSettle();
      final slot = host.slots.single;
      await host.event(slot, 'changed', {
        'revision': 2,
        'value': 'synthetic-typed',
      });
      await tester.pump();
      expect(controller.text, 'synthetic-typed');
      expect(slot.values, ['']);
      await host.event(slot, 'submitted');
      expect(submitted, 'synthetic-typed');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      controller.dispose();
      host.uninstall();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'older native edits cannot overwrite a pending explicit controller replacement',
    (tester) async {
      final host = InputHost()..install();
      final controller = TextEditingController();
      await tester.pumpWidget(input(controller));
      await tester.pumpAndSettle();
      final slot = host.slots.single;
      slot.heldReplace = Completer<Object?>();
      controller.text = 'synthetic-generated';
      await tester.pump();
      await host.event(slot, 'changed', {
        'revision': 1,
        'value': 'older-input',
      });
      slot.heldReplace!.complete({'revision': 2});
      await tester.pumpAndSettle();
      expect(controller.text, 'synthetic-generated');
      await host.event(slot, 'changed', {
        'revision': 3,
        'value': 'newer-input',
      });
      await tester.pump();
      expect(controller.text, 'newer-input');
      expect(slot.values, ['', 'synthetic-generated']);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      controller.dispose();
      host.uninstall();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'revocation clears the controller and rejects delayed native edits and replacements',
    (tester) async {
      final host = InputHost()..install();
      final controller = TextEditingController(text: 'synthetic-secret');
      await tester.pumpWidget(input(controller));
      await tester.pumpAndSettle();
      final slot = host.slots.single;
      await host.event(slot, 'revoked');
      await tester.pump();
      expect(controller.text, isEmpty);
      await host.event(slot, 'changed', {
        'revision': 99,
        'value': 'late-input',
      });
      await tester.pump();
      expect(controller.text, isEmpty);
      controller.text = 'late-controller-change';
      await tester.pump();
      expect(slot.values, ['synthetic-secret']);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      controller.dispose();
      host.uninstall();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'a delayed platform creation after context revocation is disposed without sending input',
    (tester) async {
      final host = InputHost()..install();
      host.heldCreation = Completer<Object?>();
      final controller = TextEditingController(text: 'synthetic-secret');
      await tester.pumpWidget(input(controller));
      await tester.pumpAndSettle();
      expect(host.slots.length, 1);
      protectedClipboard.invalidate();
      await tester.pumpWidget(const SizedBox.shrink());
      host.heldCreation!.complete(null);
      await tester.pumpAndSettle();
      expect(host.slots.single.values, isEmpty);
      expect(host.slots.single.disposed, isTrue);
      controller.dispose();
      host.uninstall();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'submission waits for an in-flight replacement and the latest native edit',
    (tester) async {
      final host = InputHost()..install();
      final controller = TextEditingController();
      String? submitted;
      await tester.pumpWidget(
        input(controller, submitted: (value) => submitted = value),
      );
      await tester.pumpAndSettle();
      final slot = host.slots.single;
      slot.heldReplace = Completer<Object?>();
      controller.text = 'synthetic-generated';
      await tester.pump();
      await host.event(slot, 'changed', {
        'revision': 3,
        'value': 'newer-typed',
      });
      await host.event(slot, 'submitted');
      expect(submitted, isNull);
      slot.heldReplace!.complete({'revision': 2});
      await tester.pumpAndSettle();
      expect(submitted, 'newer-typed');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      controller.dispose();
      host.uninstall();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'visibility remains a separate actionable control while the editor has focus',
    (tester) async {
      final host = InputHost()..install();
      final controller = TextEditingController(
        text: 'synthetic-visible-toggle',
      );
      final semantics = tester.ensureSemantics();
      var hidden = true;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 320,
                child: StatefulBuilder(
                  builder: (context, update) => Semantics(
                    label: '内容',
                    child: protectedTextField(
                      TextField(
                        controller: controller,
                        obscureText: hidden,
                        decoration: const InputDecoration(
                          suffixIcon: SizedBox(width: 48),
                        ),
                      ),
                      visibilityControl: IconButton(
                        tooltip: hidden ? '显示密码' : '隐藏密码',
                        onPressed: () => update(() => hidden = !hidden),
                        icon: Icon(
                          Icons.visibility,
                          semanticLabel: hidden ? '显示密码' : '隐藏密码',
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('显示密码'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();
      final hide = find.byTooltip('隐藏密码');
      expect(
        find.ancestor(of: hide, matching: find.byType(TextField)),
        findsNothing,
      );
      expect(tester.getSemantics(hide).label, contains('隐藏密码'));
      var node = tester.getSemantics(hide);
      while (true) {
        expect(node.getSemanticsData().flagsCollection.isTextField, isFalse);
        final parent = node.parent;
        if (parent == null) break;
        node = parent;
      }
      expect(controller.text, 'synthetic-visible-toggle');
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      expect(find.byTooltip('显示密码'), findsOneWidget);
      expect(controller.text, 'synthetic-visible-toggle');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      semantics.dispose();
      controller.dispose();
      host.uninstall();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('an explicit reveal retains normal Flutter editing behavior', (
    tester,
  ) async {
    final controller = TextEditingController();
    await tester.pumpWidget(input(controller, concealed: false));
    expect(find.byType(TextField), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'synthetic-visible');
    expect(controller.text, 'synthetic-visible');
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  testWidgets(
    'native traversal and Flutter reverse traversal preserve the input boundary',
    (tester) async {
      final host = InputHost()..install();
      final controller = TextEditingController();
      final native = FocusNode();
      final visibility = FocusNode();
      final generator = FocusNode();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                protectedTextField(
                  TextField(
                    controller: controller,
                    focusNode: native,
                    obscureText: true,
                  ),
                ),
                TextButton(
                  focusNode: visibility,
                  onPressed: () {},
                  child: const Text('显示密码'),
                ),
                TextButton(
                  focusNode: generator,
                  onPressed: () {},
                  child: const Text('生成密码'),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final slot = host.slots.single;
      await host.event(slot, 'focus', true);
      await tester.pumpAndSettle();
      expect(native.hasPrimaryFocus, isTrue);
      await host.event(slot, 'traverse', true);
      await tester.pumpAndSettle();
      expect(visibility.hasPrimaryFocus, isTrue);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      expect(native.hasPrimaryFocus, isTrue);
      await host.event(slot, 'traverse', true);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(generator.hasPrimaryFocus, isTrue);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      expect(visibility.hasPrimaryFocus, isTrue);
      // A revoked native callback must not move focus after lock.
      await host.event(slot, 'revoked');
      await tester.pumpAndSettle();
      generator.requestFocus();
      await tester.pumpAndSettle();
      await host.event(slot, 'traverse', false);
      await tester.pumpAndSettle();
      expect(generator.hasPrimaryFocus, isTrue);
      expect(controller.text, isEmpty);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
      native.dispose();
      visibility.dispose();
      generator.dispose();
      host.uninstall();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}
