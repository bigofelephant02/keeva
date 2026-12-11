import 'package:material_ui/material_ui.dart';

import '../src/rust/api/vault.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';
import 'app_settings_choice_grid.dart';

const kAppearanceModeLabels = {
  AppearanceModeView.system: '跟随系统',
  AppearanceModeView.light: '浅色',
  AppearanceModeView.dark: '深色',
};

const kSurfaceMaterialLabels = {
  SurfaceMaterialView.liquid: '高通透液态',
  SurfaceMaterialView.standard: '标准材质',
};

const kIconPackOptions = {
  IconPackView.solar: (KIconPack.solar, 'Solar 双层'),
  IconPackView.phosphor: (KIconPack.phosphor, 'Phosphor 双色'),
  IconPackView.mingcute: (KIconPack.mingcute, 'MingCute 柔润'),
  IconPackView.hugeicons: (KIconPack.hugeicons, 'Hugeicons'),
};

String colorStyleLabel(ColorStyleView style) => switch (style) {
  ColorStyleView.ocean => '蔚蓝星海',
  ColorStyleView.violet => '暮光鸢尾',
  ColorStyleView.emerald => '翡翠森境',
  ColorStyleView.terracotta => '落日陶红',
  ColorStyleView.amber => '琥珀流金',
  ColorStyleView.berry => '浆果玫瑰',
};

class AppearanceSettingsSection extends StatelessWidget {
  const AppearanceSettingsSection({
    super.key,
    required this.projection,
    required this.compact,
    required this.busy,
    required this.onColorStyle,
    required this.onAppearanceMode,
    required this.onSurfaceMaterial,
    required this.onIconPack,
  });

  final SettingsProjectionView projection;
  final bool compact, busy;
  final ValueChanged<ColorStyleView> onColorStyle;
  final ValueChanged<AppearanceModeView> onAppearanceMode;
  final ValueChanged<SurfaceMaterialView> onSurfaceMaterial;
  final ValueChanged<IconPackView> onIconPack;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final gap = SizedBox(height: ui.touch ? KSpace.xl : KSpace.lg);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildColorSection(context, Theme.of(context).brightness),
        if (MediaQuery.highContrastOf(context)) ...[
          const SizedBox(height: KSpace.sm),
          Text(
            '已使用系统高对比度',
            style: ui.style(ui.type.caption, color: ui.colors.onSurfaceVariant),
          ),
        ],
        gap,
        _segmented<AppearanceModeView>(
          title: '深浅色',
          options: kAppearanceModeLabels,
          keyPrefix: 'mode',
          selected: projection.appearanceMode,
          onSelected: onAppearanceMode,
        ),
        gap,
        _segmented<SurfaceMaterialView>(
          title: '表面材质',
          options: kSurfaceMaterialLabels,
          keyPrefix: 'material',
          selected: projection.surfaceMaterial,
          onSelected: onSurfaceMaterial,
        ),
        gap,
        _buildIconPackSection(context, ui),
      ],
    );
  }

  Widget _choiceGrid(BuildContext context, int columns, List<Widget> children) {
    final direction = Directionality.of(context);
    return Column(
      spacing: KSpace.sm,
      children: [
        for (var start = 0; start < children.length; start += columns)
          EqualChoiceRow(
            columns: columns,
            spacing: KSpace.sm,
            textDirection: direction,
            children: children
                .skip(start)
                .take(columns)
                .toList(growable: false),
          ),
      ],
    );
  }

  Widget _segmented<T extends Enum>({
    required String title,
    required Map<T, String> options,
    required String keyPrefix,
    required T selected,
    required ValueChanged<T> onSelected,
  }) => SettingsSection(
    title: title,
    child: KSegmentedChoice<T>(
      options: options,
      optionKeys: {
        for (final v in options.keys) v: Key('settings-$keyPrefix-${v.name}'),
      },
      selected: selected,
      settingsStyle: true,
      onSelected: (value) {
        if (!busy) onSelected(value);
      },
    ),
  );

  Widget _buildColorSection(BuildContext context, Brightness brightness) =>
      SettingsSection(
        title: '配色主题',
        child: _choiceGrid(context, compact ? 2 : 3, [
          for (final style in ColorStyleView.values)
            KChoice(
              key: Key('settings-palette-${style.name}'),
              label: colorStyleLabel(style),
              selected: projection.colorStyle == style,
              onPressed: () {
                if (!busy) onColorStyle(style);
              },
              preview: PaletteChoicePreview(
                compact: compact,
                colors: keeluneColors(
                  brightness: brightness,
                  highContrast: false,
                  style: KColorStyle.values.byName(style.name),
                ),
              ),
            ),
        ]),
      );

  Widget _iconBadge(KIconPack pack, IdentityGlyph g, Color fill, Color ink) =>
      DecoratedBox(
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(KRadius.tag),
        ),
        child: SizedBox.square(
          dimension: KIconSize.lg,
          child: Center(
            child: IdentityGlyphIcon(
              g,
              pack: pack,
              color: ink,
              size: KIconSize.md,
            ),
          ),
        ),
      );

  Widget _buildIconPackSection(BuildContext context, KUi ui) {
    final c = ui.colors;
    return SettingsSection(
      title: '图标风格',
      child: _choiceGrid(context, 2, [
        for (final MapEntry(key: pack, value: (style, label))
            in kIconPackOptions.entries)
          KChoice(
            key: Key('settings-pack-${pack.name}'),
            label: label,
            selected: projection.iconPack == pack,
            trailingCheck: true,
            preview: Wrap(
              spacing: KSpace.xs,
              runSpacing: KSpace.xs,
              children: [
                _iconBadge(style, IdentityGlyph.vault, c.blueC, c.onBlueC),
                _iconBadge(style, IdentityGlyph.lock, c.tealC, c.onTealC),
                _iconBadge(style, IdentityGlyph.star, c.orangeC, c.onOrangeC),
              ],
            ),
            onPressed: () {
              if (!busy) onIconPack(pack);
            },
          ),
      ]),
    );
  }
}
