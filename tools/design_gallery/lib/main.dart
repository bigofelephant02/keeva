import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_color_utilities/material_color_utilities.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'button_draft.dart';
import 'entry_category.dart';
import 'list_draft.dart';
import 'catalogs.dart';
import 'samples.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  registerKeepluneFontLicenses();
  runApp(const DesignWorkbench());
}

class DesignWorkbench extends StatefulWidget {
  const DesignWorkbench({super.key});
  @override
  State<DesignWorkbench> createState() => _DesignWorkbenchState();
}

class _DesignWorkbenchState extends State<DesignWorkbench> {
  static const sections = [
    '设计语言',
    '设计规范',
    '设计 Token',
    '组件',
    '按钮比较',
    '列表',
    '交互状态',
    '界面示例',
  ];
  KProfile profile = KProfile.desktop;
  Brightness brightness = Brightness.light;
  bool highContrast = false, reduceMotion = false;
  double scale = 1;
  int section = 0;

  Color? sourceColor;
  late final Future<List<Color>> extractedColors = extractColors();

  Future<List<Color>> extractColors() async {
    final asset = await rootBundle.load('assets/keeplune-mark.png');
    final codec = await ui.instantiateImageCodec(
      asset.buffer.asUint8List(asset.offsetInBytes, asset.lengthInBytes),
      targetWidth: 96,
      targetHeight: 96,
    );
    try {
      final frame = await codec.getNextFrame();
      try {
        final data = await frame.image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        );
        if (data == null) return const [];
        final pixels = <int>[];
        for (var i = 0; i < data.lengthInBytes; i += 4) {
          final rgba = data.getUint32(i);
          if ((rgba & 0xff) == 0xff) pixels.add(0xff000000 | (rgba >> 8));
        }
        if (pixels.isEmpty) return const [];
        final quantized = await QuantizerCelebi().quantize(pixels, 32);
        return Score.score(
          quantized.colorToCount,
          desired: 4,
          fallbackColorARGB: pixels.first,
        ).map(Color.new).toList();
      } finally {
        frame.image.dispose();
      }
    } finally {
      codec.dispose();
    }
  }

  Widget sourcePicker() => FutureBuilder<List<Color>>(
    future: extractedColors,
    builder: (context, snapshot) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('图标取色', style: KDesign.of(context).typography.section),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            KButton(
              '自定配色',
              kind: sourceColor == null ? KButtonKind.tonal : KButtonKind.quiet,
              onPressed: () => setState(() => sourceColor = null),
            ),
            for (final color in snapshot.data ?? const <Color>[])
              KTextAction(
                onPressed: () => setState(() => sourceColor = color),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(width: 14, height: 14, color: color),
                    const SizedBox(width: 6),
                    Text(
                      '#${(color.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, '0').toUpperCase()}',
                    ),
                    if (sourceColor == color) const Icon(Icons.check, size: 14),
                  ],
                ),
              ),
          ],
        ),
        if (snapshot.hasError)
          const Text('无法读取图标配色。')
        else if (snapshot.connectionState != ConnectionState.done)
          const Text('正在提取颜色…'),
      ],
    ),
  );

  Widget controls(void Function(VoidCallback) update) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      choice('预览平台', profile, {
        for (final p in KProfile.values) p: p.label,
      }, (p) => update(() => profile = p)),
      const SizedBox(height: 16),
      choice('主题', brightness, {
        Brightness.light: '浅色',
        Brightness.dark: '深色',
      }, (v) => update(() => brightness = v)),
      const SizedBox(height: 16),
      choice('文字大小', scale, {
        1.0: '100%',
        1.3: '130%',
        1.6: '160%',
      }, (v) => update(() => scale = v)),
      const SizedBox(height: 8),
      KCheckRow(
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        title: const Text('增强对比'),
        value: highContrast,
        onChanged: (v) => update(() => highContrast = v!),
      ),
      KCheckRow(
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        title: const Text('减少动效'),
        value: reduceMotion,
        onChanged: (v) => update(() => reduceMotion = v!),
      ),
    ],
  );

  Widget choice<T>(
    String label,
    T selected,
    Map<T, String> values,
    ValueChanged<T> change,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(label),
      const SizedBox(height: 6),
      DropdownButtonHideUnderline(
        child: KChoice<T>(
          value: selected,
          isDense: true,
          isExpanded: true,
          items: [
            for (final entry in values.entries)
              DropdownMenuItem(value: entry.key, child: Text(entry.value)),
          ],
          onChanged: (v) {
            if (v != null) change(v);
          },
        ),
      ),
    ],
  );

  void showControls(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, redraw) => KDialog(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('预览设置', style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 20),
                  controls((change) {
                    setState(change);
                    redraw(() {});
                  }),
                  const SizedBox(height: 20),
                  KButton('完成', onPressed: () => Navigator.pop(dialog)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget specimen(int index) => switch (index) {
    0 => principles(),
    1 => principles(specification: true),
    2 => TokenCatalog(sourcePicker: sourcePicker()),
    3 => const ComponentCatalog(),
    4 => const ButtonDraft(),
    5 => const ListDraft(),
    6 => const FeedbackCatalog(),
    _ => const SamplePages(),
  };

  void select(int index) => setState(() => section = index);

  Widget principles({bool specification = false}) => Builder(
    builder: (context) {
      final d = KDesign.of(context);
      final topics = specification
          ? const [
              ('布局与密度', '用对齐建立阅读轴，用留白划分内容。'),
              ('操作层级', '同一区域突出一个主要动作。取消使用中性色，危险操作用独立色组。'),
              ('分类色', '亮色集中在小面积圆形图标。同类使用相同的图形和色组，选中行使用较浅的底色。'),
              ('反馈与文案', '就地显示结果，保留输入。按钮写动作，页面交代对象。'),
            ]
          : const [
              ('安静的界面', '背景保持中性，色彩集中在操作、选中与反馈。'),
              ('清楚的层次', '用留白、对齐和字重建立阅读顺序。先让人看懂，再让人操作。'),
              ('一致的手感', '桌面与触摸共享操作逻辑，根据输入方式调整尺寸与反馈。'),
            ];
      return ListView(
        padding: EdgeInsets.fromLTRB(
          d.metrics.pageInset,
          8,
          d.metrics.pageInset,
          32,
        ),
        children: [
          if (!specification)
            block(
              context,
              'Keelune 品牌图标',
              Wrap(
                spacing: KSpace.xl,
                runSpacing: KSpace.lg,
                children: [
                  for (final (letter, asset) in const [
                    ('p', 'assets/keeplune-mark.png'),
                    ('k', 'assets/keeplune-mark-k.png'),
                  ])
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('小写 $letter', style: d.typography.control),
                        const SizedBox(height: KSpace.sm),
                        Wrap(
                          spacing: KSpace.md,
                          runSpacing: KSpace.sm,
                          crossAxisAlignment: WrapCrossAlignment.end,
                          children: [
                            for (final size in const [96.0, 48.0, 24.0])
                              Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Image.asset(
                                    asset,
                                    width: size,
                                    height: size,
                                    excludeFromSemantics: true,
                                  ),
                                  const SizedBox(height: KSpace.xs),
                                  Text(
                                    '${size.toInt()} px',
                                    style: d.typography.caption,
                                  ),
                                ],
                              ),
                          ],
                        ),
                      ],
                    ),
                ],
              ),
              description: '在同一组颜色和尺寸下比较两种定制字形。',
            ),
          for (final (title, detail) in topics) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: d.typography.section),
                  const SizedBox(height: 8),
                  Text(
                    detail,
                    style: d.typography.body.copyWith(color: d.secondary),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
          ],
          if (!specification) ...[
            const SizedBox(height: 24),
            Text('图标各司其职', style: d.typography.section),
            const SizedBox(height: 8),
            Text(
              '列表和详情沿用同一个分类图标。标题辨认条目，名称头像可用于无分类的条目，命令使用轻量符号。',
              style: d.typography.body.copyWith(color: d.secondary),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 24,
              runSpacing: 16,
              children: [
                Column(
                  children: [
                    EntryCategory.login.marker(d),
                    const SizedBox(height: 8),
                    Text('分类入口', style: d.typography.caption),
                  ],
                ),
                Column(
                  children: [
                    const KNameAvatar(name: 'Northwind'),
                    const SizedBox(height: 8),
                    Text('条目身份', style: d.typography.caption),
                  ],
                ),
                Column(
                  children: [
                    SizedBox.square(
                      dimension: 40,
                      child: Icon(Icons.search, color: d.secondary),
                    ),
                    const SizedBox(height: 8),
                    Text('操作命令', style: d.typography.caption),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 24),
            const Divider(height: 1),
          ],
          if (specification) ...[
            const SizedBox(height: 24),
            Text('响应式布局', style: d.typography.section),
            const SizedBox(height: 8),
            Text(
              '栏数由可用内容宽度决定。桌面小窗、手机和平板都按相同的空间条件排版。',
              style: d.typography.body.copyWith(color: d.secondary),
            ),
            const SizedBox(height: 16),
            for (final (label, detail) in [
              ('单栏 · 低于 ${KLayout.medium.toInt()}', '导航、列表、详情依次进入。'),
              ('双栏 · 从 ${KLayout.medium.toInt()} 起', '列表与详情并排。'),
              (
                '三栏 · 从 ${KLayout.expanded.toInt()} 起',
                '导航、列表、详情同屏。以上宽度均指工作区可用空间。',
              ),
            ])
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: d.typography.control),
                    Text(
                      detail,
                      style: d.typography.caption.copyWith(color: d.secondary),
                    ),
                  ],
                ),
              ),
            Text(
              '缩放窗口、旋转屏幕或放大文字时，保留选择、草稿和返回关系。键盘弹出后，表单可滚动，主要操作仍可达。',
              style: d.typography.body.copyWith(color: d.secondary),
            ),
            const SizedBox(height: 24),
            Text('平台与输入', style: d.typography.section),
            const SizedBox(height: 8),
            for (final profile in KProfile.values)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(
                  '${profile.label} · 命中 ≥ ${KMetrics(profile).target.toInt()} · 页面内距 ${KMetrics(profile).pageInset.toInt()}',
                  style: d.typography.body,
                ),
              ),
            const SizedBox(height: 8),
            Text(
              '以上尺寸均为逻辑像素。桌面支持悬停与键盘焦点，触摸操作无需悬停。系统安全区由页面外壳处理一次。',
              style: d.typography.caption.copyWith(color: d.secondary),
            ),
            const SizedBox(height: 16),
            const Divider(height: 1),
          ],
          const SizedBox(height: 20),
          Align(
            alignment: Alignment.centerLeft,
            child: KButton(
              specification ? '查看设计 Token →' : '查看设计规范 →',
              kind: KButtonKind.quiet,
              onPressed: () => select(specification ? 2 : 1),
            ),
          ),
        ],
      );
    },
  );

  Widget navigation(KDesign chrome, {required bool vertical}) {
    Widget item(int index, {bool nested = false}) {
      final active = section == index;
      return vertical
          ? Padding(
              padding: EdgeInsets.only(left: nested ? 16 : 0),
              child: KItem(
                title: Text(sections[index]),
                minTileHeight: chrome.metrics.target,
                selected: active,
                selectedTileColor: chrome.navigationSelection,
                selectedColor: chrome.onNavigationSelection,
                onTap: () => select(index),
              ),
            )
          : KButton(
              sections[index],
              kind: active ? KButtonKind.tonal : KButtonKind.quiet,
              onPressed: () => select(index),
            );
    }

    if (vertical) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < sections.length; i++) item(i, nested: i >= 4),
        ],
      );
    }
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: [for (var i = 0; i < sections.length; i++) item(i)]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final chrome = KDesign(
      profile: KProfile.desktop,
      brightness: brightness,
      colorway: KColorway.slateDraft,
      sourceColor: sourceColor,
    );
    final design = KDesign(
      profile: profile,
      colorway: KColorway.slateDraft,
      sourceColor: sourceColor,
      brightness: brightness,
      highContrast: highContrast,
      typographyPlatform: switch (profile) {
        KProfile.desktop => defaultTargetPlatform,
        KProfile.ios => TargetPlatform.iOS,
        KProfile.android || KProfile.compact => TargetPlatform.android,
      },
    );
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Keelune 设计稿',
      theme: chrome.theme(),
      themeAnimationDuration: Duration.zero,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(
        backgroundColor: chrome.surface,
        body: SafeArea(
          child: Builder(
            builder: (context) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 12,
                  ),
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      Text('Keelune 设计稿', style: chrome.typography.section),
                      KButton(
                        '${profile.label} · ${brightness == Brightness.light ? '浅色' : '深色'} · ${(scale * 100).round()}%',
                        kind: KButtonKind.quiet,
                        onPressed: () => showControls(context),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final wide = constraints.maxWidth >= 620;
                      return Row(
                        children: [
                          if (wide) ...[
                            SizedBox(
                              width: 156,
                              child: Material(
                                color: chrome.surface,
                                child: ListView(
                                  padding: const EdgeInsets.all(12),
                                  children: [
                                    navigation(chrome, vertical: true),
                                  ],
                                ),
                              ),
                            ),
                            const VerticalDivider(width: 1),
                          ],
                          Expanded(
                            key: const ValueKey('design-preview'),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (!wide)
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      12,
                                      8,
                                      12,
                                      0,
                                    ),
                                    child: navigation(chrome, vertical: false),
                                  ),
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    24,
                                    20,
                                    24,
                                    12,
                                  ),
                                  child: Text(
                                    sections[section],
                                    style: chrome.typography.title,
                                  ),
                                ),
                                Expanded(
                                  child: Theme(
                                    data: design.theme(),
                                    child: LayoutBuilder(
                                      builder: (context, bounds) => MediaQuery(
                                        data: MediaQuery.of(context).copyWith(
                                          size: Size(
                                            bounds.maxWidth,
                                            bounds.maxHeight,
                                          ),
                                          textScaler: TextScaler.linear(scale),
                                          highContrast: highContrast,
                                          disableAnimations:
                                              reduceMotion ||
                                              MediaQuery.disableAnimationsOf(
                                                context,
                                              ),
                                        ),
                                        child: IndexedStack(
                                          index: section,
                                          sizing: StackFit.expand,
                                          children: [
                                            for (
                                              var i = 0;
                                              i < sections.length;
                                              i++
                                            )
                                              Navigator(
                                                key: ValueKey('specimen-$i'),
                                                pages: [
                                                  MaterialPage(
                                                    child: specimen(i),
                                                  ),
                                                ],
                                                onDidRemovePage: (_) {},
                                              ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
