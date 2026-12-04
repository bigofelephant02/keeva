import 'dart:ui' show Tristate;

import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/theme/theme.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

Widget _host(TargetPlatform platform, Widget child) => MaterialApp(
  theme: keeluneTheme(brightness: Brightness.light)
      .copyWith(platform: platform),
  home: Scaffold(
    body: Center(child: SizedBox(width: 320, child: child)),
  ),
);

void main() {
  for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
    testWidgets('$platform 点击分段选项上沿可选择', (t) async {
      var selected = 0;
      await t.pumpWidget(
        _host(
          platform,
          KSegmentedChoice<int>(
            selected: selected,
            settingsStyle: true,
            options: const {0: '浅色', 1: '深色'},
            optionKeys: const {1: Key('dark')},
            onSelected: (v) => selected = v,
          ),
        ),
      );
      final option = find.byKey(const Key('dark'));
      final hit = t.getRect(option);
      await t.tapAt(Offset(hit.center.dx, hit.top + 1));
      expect(selected, 1);
    });

    testWidgets('$platform 保护开关的命中区包含胶囊外沿', (t) async {
      var changed = false;
      Widget toggle({required bool enabled}) => KCompactSwitch(
        label: '保护',
        value: false,
        onChanged: enabled ? (v) => changed = v : null,
      );
      await t.pumpWidget(_host(platform, Align(child: toggle(enabled: true))));
      final control = find.byType(KCompactSwitch);
      final hit = t.getRect(control);
      final edge = Offset(hit.center.dx, hit.top + 1);
      await t.tapAt(edge);
      expect(changed, isTrue);
      changed = false;
      await t.pumpWidget(_host(platform, Align(child: toggle(enabled: false))));
      final semantics = t.getSemantics(control);
      expect(semantics.flagsCollection.isEnabled, Tristate.isFalse);
      await t.tapAt(edge);
      expect(changed, isFalse);
    });
  }
}
