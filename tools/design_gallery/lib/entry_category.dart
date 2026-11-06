import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';
import 'package:material_color_utilities/material_color_utilities.dart';

enum EntryCategory {
  login('登录信息', Icons.key_rounded, 0xff1369ff),
  mail('邮件', Icons.mail_rounded, 0xff00ad73),
  network('网络', Icons.wifi_rounded, 0xffed1762),
  workspace('团队空间', Icons.groups_rounded, 0xff8341dd),
  note('笔记', Icons.sticky_note_2_rounded, 0xffff8200, lightInk: false),
  cloud('云服务', Icons.cloud_rounded, 0xff009dbd);

  const EntryCategory(this.label, this.glyph, this.seed, {this.lightInk = true});

  final String label;
  final IconData glyph;
  final int seed;
  final bool lightInk;

  (Color, Color) colors(KDesign design) {
    final palette = TonalPalette.fromHct(Hct.fromInt(seed));
    final strong = design.highContrast;
    final dark = design.brightness == Brightness.dark;
    if (dark || !lightInk) {
      return (
        Color(palette.get(strong ? 80 : 72)),
        Color(palette.get(strong ? 8 : 16)),
      );
    }
    return (Color(palette.get(strong ? 39 : 50)), Colors.white);
  }

  KCategoryIcon marker(KDesign design) =>
      KCategoryIcon(icon: glyph, colors: colors(design));
}

class CategoryEntryRow extends StatelessWidget {
  const CategoryEntryRow({
    super.key,
    required this.category,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
    this.trailing,
    this.maxLines = 2,
  });

  final EntryCategory category;
  final String title, subtitle;
  final bool selected;
  final VoidCallback onTap;
  final Widget? trailing;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final design = KDesign.of(context);
    return KItem(
      selected: selected,
      selectedTileColor: design.navigationSelection,
      selectedColor: design.onNavigationSelection,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: KSpace.md,
        vertical: 6,
      ),
      minTileHeight: design.profile.touch ? 76 : 64,
      horizontalTitleGap: KSpace.md,
      leading: category.marker(design),
      title: Text(title, maxLines: maxLines, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        subtitle,
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: trailing,
      onTap: onTap,
    );
  }
}
