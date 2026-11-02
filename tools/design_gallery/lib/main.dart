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
  static const sections = ['体验', '组件', '反馈', '规范'];
  KProfile profile = KProfile.desktop;
  Brightness brightness = Brightness.light;
  bool highContrast = false, reduceMotion = false;
  double scale = 1;
  int section = 0;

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
          shape: RoundedSuperellipseBorder(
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
    0 => const SamplePages(),
    1 => const ComponentCatalog(),
    2 => const FeedbackCatalog(),
    _ => const TokenCatalog(),
  };

  @override
  Widget build(BuildContext context) {
    final chrome = KDesign(profile: KProfile.desktop, brightness: brightness);
    final design = KDesign(
      profile: profile,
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
          backgroundColor: chrome.background,
          body: SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  child: Wrap(
                    spacing: 16,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Image.asset(
                        'assets/keeplune-mark.png',
                        width: 24,
                        height: 24,
                      ),
                      for (final item in sections.asMap().entries)
                        KButton(
                          item.value,
                          kind: section == item.key
                              ? KButtonKind.tonal
                              : KButtonKind.quiet,
                          onPressed: () => setState(() => section = item.key),
                        ),
                      PopupMenuButton<KProfile>(
                        tooltip: '预览设备',
                        initialValue: profile,
                        onSelected: (p) => setState(() => profile = p),
                        itemBuilder: (_) => [
                          for (final p in KProfile.values)
                            CheckedPopupMenuItem(
                              value: p,
                              checked: p == profile,
                              child: Text(p.label),
                            ),
                        ],
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                profile == KProfile.desktop
                                    ? Icons.desktop_mac_outlined
                                    : Icons.smartphone_outlined,
                                size: 18,
                              ),
                              const SizedBox(width: 6),
                              Text(profile.label),
                              const Icon(Icons.expand_more, size: 16),
                            ],
                          ),
                        ),
                      ),
                      KIconAction(
                        icon: brightness == Brightness.light
                            ? Icons.dark_mode_outlined
                            : Icons.light_mode_outlined,
                        label: '切换明暗',
                        onPressed: () => setState(
                          () => brightness = brightness == Brightness.light
                              ? Brightness.dark
                              : Brightness.light,
                        ),
                      ),
                      KIconAction(
                        icon: Icons.tune,
                        label: '预览设置',
                        onPressed: () => showControls(context),
                      ),
                    ],
                  ),
                ),
                const Divider(),
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.all(
                      profile == KProfile.desktop ? 16 : 12,
                    ),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: profile == KProfile.desktop
                              ? double.infinity
                              : 390,
                        ),
                        child: ClipPath(
                          clipper: ShapeBorderClipper(
                            shape: RoundedSuperellipseBorder(
                              borderRadius: BorderRadius.circular(
                                profile == KProfile.desktop ? 0 : 24,
                              ),
                            ),
                          ),
                          child: Theme(
                            data: design.theme(),
                            child: LayoutBuilder(
                              builder: (context, constraints) => MediaQuery(
                                data: MediaQuery.of(context).copyWith(
                                  size: Size(
                                    constraints.maxWidth,
                                    constraints.maxHeight,
                                  ),
                                  textScaler: TextScaler.linear(scale),
                                  highContrast: highContrast,
                                  disableAnimations:
                                      reduceMotion ||
                                      MediaQuery.disableAnimationsOf(context),
                                ),
                                child: IndexedStack(
                                  index: section,
                                  children: [
                                    for (var i = 0; i < sections.length; i++)
                                      Navigator(
                                        key: ValueKey('specimen-$i'),
                                        pages: [
                                          MaterialPage(child: specimen(i)),
                                        ],
                                        onDidRemovePage: (_) {},
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    '设计工厂 · 内存样板',
                    style: chrome.typography.caption.copyWith(
                      color: chrome.secondary,
                    ),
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
