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

Finder _face(Finder control) => find.descendant(
  of: control,
  matching: find.byKey(const Key('k-action-surface')),
);

void main() {
  for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
    testWidgets('$platform 分段滑块居中，滑块外侧可选择', (t) async {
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
      final ui = KUi.of(t.element(option));
      final hit = t.getRect(option);
      final thumb = t.getRect(_face(option));
      final track = t.getRect(
        find
            .descendant(
              of: find.descendant(
                of: find.byType(KSegmentedChoice<int>),
                matching: find.byType(Positioned),
              ),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      expect(hit.height, ui.metrics.target);
      expect(thumb.height, KControlShared.segmentThumb);
      expect(
        track.height,
        ui.touch ? KControlShared.segmentTouchFace : KControlShared.segmentFace,
      );
      expect(thumb.center.dy, hit.center.dy);
      expect(track.center.dy, hit.center.dy);
      await t.tapAt(Offset(hit.center.dx, (hit.top + thumb.top) / 2));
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
      final ui = KUi.of(t.element(control));
      final capsule = find.descendant(
        of: control,
        matching: find.byWidgetPredicate(
          (w) =>
              w is DecoratedBox &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).borderRadius ==
                  BorderRadius.circular(KRadius.pill),
        ),
      );
      final target = t.getRect(control);
      final face = t.getRect(capsule);
      expect(target.height, ui.metrics.target);
      expect(
        face.height,
        ui.touch
            ? KControlShared.protectionCompactFace
            : KControlShared.protectionFace,
      );
      expect(face.center, target.center);
      await t.tapAt(Offset(face.center.dx, (target.top + face.top) / 2));
      expect(changed, isTrue);
      await t.pumpWidget(_host(platform, Align(child: toggle(enabled: false))));
      expect(
        (t.widget<DecoratedBox>(capsule).decoration as BoxDecoration).color,
        Colors.transparent,
      );
    });

    testWidgets('$platform 预览卡的勾标贴近外角，标题使用卡片字号', (t) async {
      for (final trailing in [false, true]) {
        await t.pumpWidget(
          _host(
            platform,
            KChoice(
              label: '配色',
              selected: true,
              onPressed: () {},
              preview: const SizedBox(height: KSpace.xxl),
              trailingCheck: trailing,
            ),
          ),
        );
        final card = find.byType(KChoice);
        final check = find.descendant(
          of: card,
          matching: find.byWidgetPredicate(
            (w) =>
                w is DecoratedBox &&
                w.decoration is BoxDecoration &&
                (w.decoration as BoxDecoration).shape == BoxShape.circle,
          ),
        );
        final bounds = t.getRect(card);
        final badge = t.getRect(check);
        expect(bounds.right - badge.right, KControlShared.previewCheckInset);
        expect(
          trailing ? bounds.bottom - badge.bottom : badge.top - bounds.top,
          KControlShared.previewCheckInset,
        );
        expect(
          t.widget<Text>(find.text('配色')).style?.fontSize,
          KTypeTokens.settingsCardTitle.size,
        );
      }
    });

    testWidgets('$platform 标签行与字符按钮保留各自的高度', (t) async {
      await t.pumpWidget(
        _host(
          platform,
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              KCheckChoice(
                label: '标签',
                cardRow: true,
                trailing: true,
                value: true,
                onChanged: (_) {},
              ),
              KToggleChoice(label: '数字', value: true, onChanged: (_) {}),
            ],
          ),
        ),
      );
      final tag = find.byType(KCheckChoice);
      final toggle = find.byType(KToggleChoice);
      final ui = KUi.of(t.element(toggle));
      expect(t.getSize(tag).height, KControlShared.checkRow);
      expect(t.getSize(_face(toggle)).height, KControlShared.toggleFace);
      expect(t.getSize(toggle).height, greaterThanOrEqualTo(ui.metrics.target));
      final mark = find.descendant(
        of: tag,
        matching: find.byWidgetPredicate(
          (w) =>
              w is DecoratedBox &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).borderRadius ==
                  BorderRadius.circular(KRadius.liquidCheck),
        ),
      );
      expect(t.getSize(mark), const Size.square(KControlShared.checkBox));
    });
  }
}
