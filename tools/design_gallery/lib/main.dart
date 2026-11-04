import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'button_draft.dart';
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
  static const sections = ['按钮设计', '组件', '设计 Token', '交互状态', '界面示例'];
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
    0 => const ButtonDraft(),
    1 => const ComponentCatalog(),
    2 => const TokenCatalog(),
    3 => const FeedbackCatalog(),
    _ => const SamplePages(),
  };

  Widget navigation(KDesign chrome, {required bool vertical}) {
    final items = [
      for (final (index, label) in sections.indexed)
        if (vertical)
          KItem(
            title: Text(label),
            selected: index == section,
            selectedTileColor: chrome.navigationSelection,
            onTap: () => setState(() => section = index),
          )
        else
          KButton(
            label,
            kind: index == section ? KButtonKind.tonal : KButtonKind.quiet,
            onPressed: () => setState(() => section = index),
          ),
    ];
    return vertical
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: items,
          )
        : Wrap(spacing: 4, runSpacing: 4, children: items);
  }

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
      title: 'Keeplune 设计稿',
      theme: chrome.theme(),
      themeAnimationDuration: Duration.zero,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(
        backgroundColor: chrome.background,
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
                      Text('Keeplune 设计稿', style: chrome.typography.section),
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
                      final wide = constraints.maxWidth >= 720;
                      return Row(
                        children: [
                          if (wide) ...[
                            SizedBox(
                              width: 184,
                              child: ColoredBox(
                                color: chrome.navigation,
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
                                const Divider(height: 1),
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
