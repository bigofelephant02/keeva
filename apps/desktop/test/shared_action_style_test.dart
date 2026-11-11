import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

const _design = KDesign(
  profile: KProfile.desktop,
  brightness: Brightness.light,
  colorway: KColorway.keelune,
);

Widget _host(Widget child) => MaterialApp(
  theme: _design.theme(platform: TargetPlatform.macOS),
  home: Scaffold(body: Center(child: child)),
);

void main() {
  testWidgets('menu trigger honors its requested surface and geometry', (
    tester,
  ) async {
    const fill = Color(0xfff1f3f7);
    await tester.pumpWidget(
      _host(
        KMenu<String>(
          icon: const Icon(Icons.tune),
          style: ButtonStyle(
            backgroundColor: const WidgetStatePropertyAll(fill),
            minimumSize: const WidgetStatePropertyAll(Size.square(44)),
            fixedSize: const WidgetStatePropertyAll(Size.square(44)),
            padding: const WidgetStatePropertyAll(EdgeInsets.all(2)),
            shape: WidgetStatePropertyAll(
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
          ),
          itemBuilder: (_) => [
            const KMenuItem(value: 'title', child: Text('标题')),
          ],
        ),
      ),
    );

    final trigger = find.descendant(
      of: find.byType(KMenu<String>),
      matching: find.byType(TextButton),
    );
    final style = tester.widget<TextButton>(trigger).style!;
    expect(tester.getSize(trigger), const Size.square(44));
    expect(style.backgroundColor!.resolve({}), fill);
    expect(style.padding!.resolve({}), const EdgeInsets.all(2));
    expect(
      (style.shape!.resolve({})! as RoundedRectangleBorder).borderRadius,
      BorderRadius.circular(8),
    );
    await tester.tap(trigger);
    await tester.pumpAndSettle();
    expect(find.text('标题'), findsOneWidget);
  });

  testWidgets(
    'icon custom style survives selection and retains action states',
    (tester) async {
      const fill = Color(0xffffe9ed);
      const foreground = Color(0xffab3f59);
      const border = BorderSide(color: Color(0xffdce1ec));
      final states = WidgetStatesController();
      addTearDown(states.dispose);
      final originalStrategy = FocusManager.instance.highlightStrategy;
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;
      addTearDown(
        () => FocusManager.instance.highlightStrategy = originalStrategy,
      );
      var presses = 0;
      await tester.pumpWidget(
        _host(
          KIconButton(
            isSelected: true,
            statesController: states,
            icon: const Icon(Icons.star),
            onPressed: () => presses++,
            style: const ButtonStyle(
              backgroundColor: WidgetStatePropertyAll(fill),
              foregroundColor: WidgetStatePropertyAll(foreground),
              minimumSize: WidgetStatePropertyAll(Size.square(40)),
              padding: WidgetStatePropertyAll(EdgeInsets.zero),
              side: WidgetStatePropertyAll(border),
            ),
          ),
        ),
      );

      final button = tester.widget<TextButton>(find.byType(TextButton));
      final style = button.style!;
      expect(button.statesController, same(states));
      expect(tester.getSize(find.byType(TextButton)), const Size.square(40));
      expect(style.padding!.resolve({}), EdgeInsets.zero);
      expect(style.backgroundColor!.resolve({}), fill);
      expect(style.foregroundColor!.resolve({}), foreground);
      expect(
        style.foregroundColor!.resolve({WidgetState.pressed}),
        foreground.withValues(alpha: .65),
      );
      expect(
        style.foregroundColor!.resolve({WidgetState.disabled}),
        _design.disabled,
      );
      expect(style.side!.resolve({}), border);
      expect(
        style.side!.resolve({WidgetState.focused}),
        BorderSide(color: _design.focus, width: KStroke.focus),
      );
      expect(
        style.overlayColor!.resolve({WidgetState.hovered}),
        _design.hoverOverlay(foreground),
      );
      expect(
        style.overlayColor!.resolve({
          WidgetState.disabled,
          WidgetState.hovered,
        }),
        Colors.transparent,
      );
      expect(style.splashFactory, NoSplash.splashFactory);
      expect(style.elevation!.resolve({}), 0);
      await tester.tap(find.byType(TextButton));
      expect(presses, 1);
    },
  );

  final textActions =
      <
        ({
          String name,
          ButtonStyleButton Function(ButtonStyle?, VoidCallback?) build,
          Color background,
        })
      >[
        (
          name: 'KTextAction',
          build: (style, run) => KTextAction(
            onPressed: run,
            style: style,
            child: const Text('编辑'),
          ),
          background: Colors.transparent,
        ),
        (
          name: 'KPrimaryAction',
          build: (style, run) => KPrimaryAction(
            onPressed: run,
            style: style,
            child: const Text('编辑'),
          ),
          background: _design.actionFill,
        ),
        (
          name: 'KSecondaryAction',
          build: (style, run) => KSecondaryAction(
            onPressed: run,
            style: style,
            child: const Text('编辑'),
          ),
          background: _design.secondaryContainer,
        ),
      ];
  for (final action in textActions) {
    testWidgets(
      '${action.name} renders the shared style through its Material state',
      (tester) async {
        Material surfaceOf(Widget button) => tester.widget<Material>(
          find.descendant(
            of: find.byWidget(button),
            matching: find.byType(Material),
          ),
        );
        var button = action.build(null, () {});
        await tester.pumpWidget(_host(button));
        var surface = surfaceOf(button);
        expect(surface.color, action.background);
        expect(
          surface.textStyle!.fontSize,
          _design.typography.control.fontSize,
        );
        expect(surface.elevation, 0);
        final ink = tester.widget<InkWell>(
          find.descendant(
            of: find.byWidget(button),
            matching: find.byType(InkWell),
          ),
        );
        expect(ink.splashFactory, NoSplash.splashFactory);

        const border = BorderSide(color: Color(0xffdce1ec));
        const fill = Color(0xfff1f3f7);
        const foreground = Color(0xff344056);
        final custom = ButtonStyle(
          textStyle: const WidgetStatePropertyAll(TextStyle(fontSize: 17)),
          foregroundColor: const WidgetStatePropertyAll(foreground),
          backgroundColor: const WidgetStatePropertyAll(fill),
          side: const WidgetStatePropertyAll(border),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
        );
        button = action.build(custom, () {});
        await tester.pumpWidget(_host(button));
        surface = surfaceOf(button);
        expect(surface.color, fill);
        expect(surface.textStyle!.fontSize, 17);
        expect(surface.textStyle!.color, foreground);
        expect(
          (surface.shape! as RoundedRectangleBorder).borderRadius,
          BorderRadius.circular(8),
        );
        expect((surface.shape! as RoundedRectangleBorder).side, border);

        button = action.build(custom, null);
        await tester.pumpWidget(_host(button));
        surface = surfaceOf(button);
        expect(button.enabled, isFalse);
        expect(surface.textStyle!.color, _design.disabled);
        expect((surface.shape! as RoundedRectangleBorder).side, border);
      },
    );
  }
}
