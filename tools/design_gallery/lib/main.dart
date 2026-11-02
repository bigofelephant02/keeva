import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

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
  static const sections = ['Tokens', '组件与状态', '提示与反馈', '页面样板', '移动端约定'];
  KProfile profile = KProfile.desktop;
  Brightness brightness = Brightness.light;
  bool highContrast = false, reduceMotion = false;
  double scale = 1;
  int section = 3;
  KColorway colorway = KColorway.graphiteTeal;

  Color? sourceColor;
  final seedController = TextEditingController(text: '37665B');
  @override
  void dispose() {
    seedController.dispose();
    super.dispose();
  }

  Widget controls(void Function(VoidCallback) update) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      choice(
        '源色预设',
        colorway,
        {for (final c in KColorway.values) c: c.label},
        (v) => update(() {
          colorway = v;
          sourceColor = v.seed;
          seedController.text = v.seed
              .toARGB32()
              .toRadixString(16)
              .substring(2)
              .toUpperCase();
        }),
      ),
      const SizedBox(height: 16),
      TextField(
        controller: seedController,
        maxLength: 6,
        decoration: const InputDecoration(
          labelText: '源颜色 HEX',
          prefixText: '#',
          helperText: 'Fidelity · 忠于源色',
          counterText: '',
        ),
        onChanged: (value) {
          if (RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(value)) {
            update(
              () =>
                  sourceColor = Color(0xff000000 | int.parse(value, radix: 16)),
            );
          }
        },
      ),
      const SizedBox(height: 16),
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
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        title: const Text('增强对比'),
        value: highContrast,
        onChanged: (v) => update(() => highContrast = v!),
      ),
      CheckboxListTile(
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
        child: DropdownButton<T>(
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
        builder: (context, redraw) => Dialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(KRadius.dialog),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('显示预设', style: Theme.of(context).textTheme.titleLarge),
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

  Widget content() => switch (section) {
    0 => const TokenCatalog(),
    1 => const ComponentCatalog(),
    2 => const FeedbackCatalog(),
    3 => const SamplePages(),
    _ => const MobileGuidance(),
  };

  @override
  Widget build(BuildContext context) {
    final chrome = KDesign(
      profile: KProfile.desktop,
      brightness: brightness,
      colorway: colorway,
      sourceColor: sourceColor,
    );
    final design = KDesign(
      profile: profile,
      colorway: colorway,
      sourceColor: sourceColor,
      brightness: brightness,
      highContrast: highContrast,
      typographyPlatform: switch (profile) {
        KProfile.desktop => defaultTargetPlatform,
        KProfile.ios => TargetPlatform.iOS,
        KProfile.android => TargetPlatform.android,
      },
    );
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Keeplune Design',
      theme: chrome.theme(),
      themeAnimationDuration: Duration.zero,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Builder(
        builder: (context) => Scaffold(
          body: SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth >= 900;
                return Row(
                  children: [
                    if (wide) ...[
                      SizedBox(
                        width: 210,
                        child: ColoredBox(
                          color: chrome.navigation,
                          child: ListView(
                            padding: const EdgeInsets.all(16),
                            children: [
                              Row(
                                children: [
                                  Image.asset(
                                    'assets/keeplune-mark.png',
                                    width: 30,
                                    height: 30,
                                  ),
                                  const SizedBox(width: 10),
                                  Text(
                                    '设计工作台',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium,
                                  ),
                                ],
                              ),
                              const SizedBox(height: 24),
                              for (final item in sections.asMap().entries)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 4),
                                  child: KListRow(
                                    title: item.value,
                                    icon: [
                                      Icons.palette_outlined,
                                      Icons.widgets_outlined,
                                      Icons.chat_bubble_outline,
                                      Icons.web_asset_outlined,
                                      Icons.phone_iphone,
                                    ][item.key],
                                    selected: section == item.key,
                                    onTap: () =>
                                        setState(() => section = item.key),
                                  ),
                                ),
                              const SizedBox(height: 24),
                              const Divider(),
                              const SizedBox(height: 20),
                              controls(setState),
                              const SizedBox(height: 24),
                              Text(
                                '设计规范 0.7\n独立开发入口，无密码库连接。',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      ),
                      const VerticalDivider(width: 1),
                    ],
                    Expanded(
                      child: Column(
                        children: [
                          Container(
                            color: chrome.surface,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 10,
                            ),
                            child: Row(
                              children: [
                                if (!wide)
                                  PopupMenuButton<int>(
                                    tooltip: '演示章节',
                                    icon: const Icon(Icons.menu),
                                    onSelected: (v) =>
                                        setState(() => section = v),
                                    itemBuilder: (_) => [
                                      for (final item
                                          in sections.asMap().entries)
                                        PopupMenuItem(
                                          value: item.key,
                                          child: Text(item.value),
                                        ),
                                    ],
                                  ),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        sections[section],
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleMedium,
                                      ),
                                      Text(
                                        'Fidelity · 中性背景 · 拖动窗口查看响应式布局 · ${profile.label}字体与尺寸预设',
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall,
                                      ),
                                    ],
                                  ),
                                ),
                                if (!wide)
                                  KIconAction(
                                    icon: Icons.tune,
                                    label: '显示预设',
                                    onPressed: () => showControls(context),
                                  ),
                              ],
                            ),
                          ),
                          const Divider(),
                          Expanded(
                            child: Theme(
                              data: design.theme(),
                              child: Builder(
                                builder: (context) => MediaQuery(
                                  data: MediaQuery.of(context).copyWith(
                                    textScaler: TextScaler.linear(scale),
                                    highContrast: highContrast,
                                    disableAnimations:
                                        reduceMotion ||
                                        MediaQuery.disableAnimationsOf(context),
                                  ),
                                  child: Navigator(
                                    key: ValueKey(section),
                                    pages: [MaterialPage(child: content())],
                                    onDidRemovePage: (_) {},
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
        ),
      ),
    );
  }
}
