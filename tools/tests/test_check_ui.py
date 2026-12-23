#!/usr/bin/env python3
"""Self-tests for tools/check_ui.py."""
import contextlib
import io
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
if str(ROOT / 'tools') not in sys.path:
    sys.path.insert(0, str(ROOT / 'tools'))

import check_ui


def _write(base: Path, rel: str, content: str) -> Path:
    target = base / rel
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(content, encoding='utf-8')
    return target


class CheckUiTest(unittest.TestCase):
    def _check_snippet(self, rel: str, content: str) -> list[str]:
        with tempfile.TemporaryDirectory() as td:
            tmp = Path(td).resolve()
            pages = tmp / 'app/lib/pages'
            ui = tmp / 'app/lib/ui'
            pages.mkdir(parents=True, exist_ok=True)
            (ui / 'src').mkdir(parents=True, exist_ok=True)
            path = _write(tmp, rel, content)
            return check_ui.check(path, pages_dir=pages, ui_dir=ui, root=tmp)

    def test_size_literals_allowed_endpoints_and_rejected_magic_numbers(self):
        ok = (
            'Widget buildBox() => SizedBox(\n'
            '  width: 0,\n'
            '  height: KSpace.md,\n'
            '  child: Padding(padding: EdgeInsets.all(0)),\n'
            ');\n'
        )
        self.assertEqual(self._check_snippet('app/lib/pages/box.dart', ok), [])

        bad = (
            'Widget buildBox() => Column(\n'
            '  children: [\n'
            '    SizedBox(width: 16, height: 2),\n'
            '    Padding(padding: EdgeInsets.symmetric(horizontal: 12)),\n'
            '    Text("x", style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),\n'
            '  ],\n'
            ');\n'
        )
        problems = self._check_snippet('app/lib/pages/box.dart', bad)
        self.assertTrue(any('width 使用数值 16' in p for p in problems), problems)
        self.assertTrue(any('EdgeInsets.symmetric 使用数值 12' in p for p in problems), problems)
        self.assertTrue(any('fontSize 使用数值 14' in p for p in problems), problems)
        self.assertTrue(any('FontWeight.w600 是固定字重' in p for p in problems), problems)

    def test_local_alias_tracking_and_ternary_condition_exemption(self):
        aliased = (
            'Widget buildAlias(int count) {\n'
            '  const badGap = 24.0;\n'
            '  final okWidth = count > 3 ? KLayout.entryList : 0.0;\n'
            '  return SizedBox(width: okWidth, height: badGap);\n'
            '}\n'
        )
        problems = self._check_snippet('app/lib/pages/alias.dart', aliased)
        self.assertEqual(
            problems,
            ['app/lib/pages/alias.dart:4: height 使用数值 24.0；改用 tokens.g.dart 的 token'],
        )

    def test_trailing_class_static_const_aliases_cycle_safety_and_hex_literals(self):
        trailing = (
            'class SampleView {\n'
            '  Widget build() {\n'
            '    const shadowed = KSpace.md;\n'
            '    return Column(children: [\n'
            '      SizedBox(width: _trailingWidth, height: _chainedHeight),\n'
            '      SizedBox(width: shadowed, height: _cyclicA),\n'
            '      SizedBox(width: 0x10, height: 0x0),\n'
            '    ]);\n'
            '  }\n'
            '  Widget other(double otherGap) => SizedBox(width: otherGap);\n'
            '  void sibling() {\n'
            '    const otherGap = 32.0;\n'
            '  }\n'
            '  static const double _trailingWidth = 24;\n'
            '  static const _chainedHeight = _innerHeight;\n'
            '  static const _innerHeight = 18.0;\n'
            '  static const shadowed = 99.0;\n'
            '  static const _cyclicA = _cyclicB;\n'
            '  static const _cyclicB = _cyclicA;\n'
            '}\n'
        )
        problems = self._check_snippet('app/lib/pages/trailing.dart', trailing)
        self.assertEqual(
            problems,
            [
                'app/lib/pages/trailing.dart:5: height 使用数值 18.0；改用 tokens.g.dart 的 token',
                'app/lib/pages/trailing.dart:5: width 使用数值 24；改用 tokens.g.dart 的 token',
                'app/lib/pages/trailing.dart:7: width 使用数值 0x10；改用 tokens.g.dart 的 token',
            ],
        )

        alpha_hex = (
            'Widget buildAlpha(KColors c) => Column(children: [\n'
            '  ColoredBox(color: c.primary.withAlpha(0xFF)),\n'
            '  ColoredBox(color: c.primary.withAlpha(0x80)),\n'
            ']);\n'
        )
        self.assertEqual(
            self._check_snippet('app/lib/pages/alpha_hex.dart', alpha_hex),
            ['app/lib/pages/alpha_hex.dart:3: withAlpha 使用数值 0x80；改用 tokens.g.dart 的 token'],
        )

    def test_raw_dart_strings_do_not_swallow_following_ui_violations(self):
        src = (
            "const slash = r'\\';\n"
            "const triple = r'''\\''';\n"
            "const ignored = r'Colors.red FontWeight.bold';\n"
            'Widget buildRaw() => SizedBox(width: 16);\n'
        )
        self.assertEqual(
            self._check_snippet('app/lib/pages/raw.dart', src),
            ['app/lib/pages/raw.dart:4: width 使用数值 16；改用 tokens.g.dart 的 token'],
        )

    def test_canvas_drawing_coordinates_and_layer_mask_exemptions(self):
        painter = (
            'class SamplePainter extends CustomPainter {\n'
            '  void drawFill(Canvas canvas, Rect bounds, double opacity) {\n'
            '    canvas.saveLayer(bounds, Paint()..color = Color.fromRGBO(0, 0, 0, opacity));\n'
            '  }\n'
            '  @override\n'
            '  void paint(Canvas canvas, Size size) {\n'
            '    final r = Rect.fromLTWH(0, 0, 24, 24);\n'
            '    final offset = Offset(12, 18);\n'
            '    final radius = Radius.circular(6);\n'
            '    canvas.saveLayer(r, Paint()..color = Color(0x80000000));\n'
            '  }\n'
            '}\n'
        )
        self.assertEqual(self._check_snippet('app/lib/ui/painter.dart', painter), [])

    def test_hardcoded_colors_rejected_and_transparent_allowed(self):
        src = (
            'Widget buildColored(KColors c) => Container(\n'
            '  color: Colors.transparent,\n'
            '  child: Column(\n'
            '    children: [\n'
            '      ColoredBox(color: Color(0xFF123456)),\n'
            '      ColoredBox(color: Color.fromARGB(255, 1, 2, 3)),\n'
            '      ColoredBox(color: Color.fromRGBO(1, 2, 3, 1)),\n'
            '      ColoredBox(color: Colors.red),\n'
            '      // Color(0xFF000000) Colors.blue\n'
            '      Text("Colors.green Color(0xFFFFFFFF)"),\n'
            '    ],\n'
            '  ),\n'
            ');\n'
        )
        problems = self._check_snippet('app/lib/pages/colors.dart', src)
        self.assertEqual(len(problems), 4, problems)
        for problem in problems:
            self.assertIn('改用 tokens.g.dart 的主题颜色 token（透明用 Colors.transparent）', problem)

    def test_material_and_cupertino_forbidden_in_pages_but_divider_and_ui_allowed(self):
        page_src = (
            'Widget buildPage() {\n'
            '  showDialog<void>(context: ctx, builder: (_) => Card(child: Tooltip(message: "a", child: Divider(height: KStroke.border))));\n'
            '  showModalBottomSheet(context: ctx, builder: (_) => LinearProgressIndicator());\n'
            '  return Column(children: [\n'
            '    AppBar(),\n'
            '    TabBar(tabs: const []),\n'
            '    FloatingActionButton(onPressed: () {}),\n'
            '    NavigationBar(destinations: const []),\n'
            '    NavigationRail(destinations: const [], selectedIndex: 0),\n'
            '    CircularProgressIndicator(),\n'
            '    CupertinoButton(onPressed: () {}, child: CupertinoSwitch(value: true, onChanged: (_) {})),\n'
            '  ]);\n'
            '}\n'
        )
        page_problems = self._check_snippet('app/lib/pages/widgets.dart', page_src)
        joined = '\n'.join(page_problems)
        for forbidden in (
            'Material 组件 showDialog',
            'Material 组件 Card',
            'Material 组件 Tooltip',
            'Material 组件 showModalBottomSheet',
            'Material 组件 LinearProgressIndicator',
            'Material 组件 AppBar',
            'Material 组件 TabBar',
            'Material 组件 FloatingActionButton',
            'Material 组件 NavigationBar',
            'Material 组件 NavigationRail',
            'Material 组件 CircularProgressIndicator',
            'Cupertino 组件 CupertinoButton',
            'Cupertino 组件 CupertinoSwitch',
        ):
            self.assertIn(forbidden, joined)
        self.assertNotIn('Divider', joined)

        ui_src = 'Widget buildShared() => Tooltip(message: "ok", child: CircularProgressIndicator());\n'
        self.assertEqual(self._check_snippet('app/lib/ui/shared.dart', ui_src), [])

    def test_shared_interactive_components_use_composition_not_inheritance(self):
        bad = (
            'class BadButton extends FilledButton {}\n'
            'class BadField<T> extends material.TextField {}\n'
            'class BadSwitch extends CupertinoSwitch {}\n'
        )
        problems = self._check_snippet('app/lib/ui/src/controls.dart', bad)
        self.assertEqual(len(problems), 3, problems)
        self.assertTrue(all('组合' in problem for problem in problems))
        good = (
            '// class Comment extends FilledButton {}\n'
            'const note = "class Text extends CupertinoSwitch {}";\n'
            'class Composed extends StatelessWidget {\n'
            '  Widget build() => FilledButton(onPressed: null, child: Text("action"));\n'
            '}\n'
        )
        self.assertEqual(self._check_snippet('app/lib/ui/src/controls.dart', good), [])

    def test_pages_cannot_import_ui_src_internals(self):
        bad_page = (
            "import '../ui/ui.dart';\n"
            "import '../ui/glyphs.dart';\n"
            "import '../ui/settings_section.dart';\n"
            "import '../ui/src/k_action.dart';\n"
            "import 'package:keeva/ui/src/k_field.dart';\n"
        )
        problems = self._check_snippet('app/lib/pages/imports.dart', bad_page)
        self.assertEqual(
            problems,
            [
                'app/lib/pages/imports.dart:4: 页面不得直接导入 ui/src/ 内部文件；改从 ui/ui.dart（或 ui/glyphs.dart、ui/settings_section.dart）导入',
                'app/lib/pages/imports.dart:5: 页面不得直接导入 ui/src/ 内部文件；改从 ui/ui.dart（或 ui/glyphs.dart、ui/settings_section.dart）导入',
            ],
        )

    def test_wave0_structural_rules(self):
        nested_dialog = (
            'Widget build() => KDialogShell(\n'
            '  compact: true,\n'
            '  child: KScrollUnderBar(header: SizedBox(), body: SizedBox()),\n'
            ');\n'
        )
        problems = self._check_snippet('app/lib/pages/dlg.dart', nested_dialog)
        self.assertTrue(any('嵌套 KScrollUnderBar' in p for p in problems), problems)
        self.assertTrue(any('compact: true' in p for p in problems), problems)

        ok_dialog = 'Widget build() => KDialogShell(compact: true, onClose: () {}, child: SizedBox());\n'
        self.assertEqual(self._check_snippet('app/lib/pages/dlg.dart', ok_dialog), [])

        scaffold_bad = 'Widget build() => Scaffold(resizeToAvoidBottomInset: true, body: KAmbientCanvas(child: SizedBox()));\n'
        self.assertTrue(any('resizeToAvoidBottomInset: false' in p for p in self._check_snippet('app/lib/pages/s.dart', scaffold_bad)))
        scaffold_ok = 'Widget build() => Scaffold(resizeToAvoidBottomInset: false, body: KAmbientCanvas(child: SizedBox()));\n'
        self.assertEqual(self._check_snippet('app/lib/pages/s.dart', scaffold_ok), [])

        drag_bad = 'Widget build(BuildContext context) => Stack(children: [SizedBox(), KWindowChrome.titlebarDragBand(context)]);\n'
        self.assertTrue(any('titlebarDragBand' in p for p in self._check_snippet('app/lib/pages/d.dart', drag_bad)))
        drag_ok = 'Widget build(BuildContext context) => Stack(children: [KWindowChrome.titlebarDragBand(context), SizedBox()]);\n'
        self.assertEqual(self._check_snippet('app/lib/pages/d.dart', drag_ok), [])

        confirm_bad = "Widget build(bool busy) => KConfirmation(title: 't', action: 'ok', onAction: () {}, cancel: '取消', onCancel: busy ? null : () {});\n"
        self.assertTrue(any('onCancel 不得为 null' in p for p in self._check_snippet('app/lib/pages/c.dart', confirm_bad)))
        confirm_ok = "Widget build(bool busy) => KConfirmation(title: 't', action: 'ok', onAction: () {}, cancel: busy ? null : '取消', onCancel: busy ? null : () {});\n"
        self.assertEqual(self._check_snippet('app/lib/pages/c.dart', confirm_ok), [])

        term_bad = "Widget build() => Text('窗口材质');\n"
        self.assertTrue(any('窗口材质' in p for p in self._check_snippet('app/lib/pages/app_settings_appearance.dart', term_bad)))
        draft_bad = "Widget build() => Text('暂无字段，点击右上角添加');\n"
        self.assertTrue(any('点击右上角' in p for p in self._check_snippet('app/lib/pages/workspace_draft_fields.dart', draft_bad)))

    def test_wave_a_notice_and_offline_banner_rules(self):
        raw_notice = (
            "Widget build(KColors c) => Container(\n"
            "  decoration: BoxDecoration(color: c.orangeC),\n"
            "  child: Text('警告'),\n"
            ");\n"
        )
        problems = self._check_snippet('app/lib/pages/warn.dart', raw_notice)
        self.assertTrue(any('KNotice' in p for p in problems), problems)

        raw_err = (
            "Widget build(KColors c) => DecoratedBox(\n"
            "  decoration: BoxDecoration(color: c.errorContainer),\n"
            "  child: Text('错误'),\n"
            ");\n"
        )
        self.assertTrue(any('KNotice' in p for p in self._check_snippet('app/lib/pages/err.dart', raw_err)))

        icon_badge = (
            "Widget build(KColors c) => DecoratedBox(\n"
            "  decoration: BoxDecoration(color: c.orangeC),\n"
            "  child: GlyphIcon(Glyph.star),\n"
            ");\n"
        )
        self.assertEqual(self._check_snippet('app/lib/pages/badge.dart', icon_badge), [])

        clean_notice = "Widget build() => KNotice(tone: KNoticeTone.warning, body: '警告');\n"
        self.assertEqual(self._check_snippet('app/lib/pages/ok.dart', clean_notice), [])

        dead_banner = "Widget build() => const KOfflineCacheBanner();\n"
        self.assertTrue(any('KOfflineCacheBanner' in p for p in self._check_snippet('app/lib/pages/old.dart', dead_banner)))

    def test_wave0_tokens_and_glyphs_checks(self):
        import json
        with tempfile.TemporaryDirectory() as td:
            tmp = Path(td).resolve()
            bad_tokens = {
                'control': {'segmentFace': 34, 'segmentTouchFace': 36, 'segmentInset': 4, 'segmentThumb': 30, 'switchTrackHeight': 26, 'switchPad': 2, 'switchThumb': 20},
                'curves': {'press': [0.2, 0.0, 0.0, 1.5]},
                'colors': {
                    'light': {'surface': '#ffffff', 'container': '#f3f4f6', 'container-high': '#e8eaf0', 'outline-strong': '#858585', 'error': '#b02a3c'},
                    'highContrastLight': {'surface': '#ffffff', 'container': '#f3f4f6'},
                },
                'styles': {},
            }
            tp = _write(tmp, 'design/tokens.json', json.dumps(bad_tokens))
            probs = check_ui.check_tokens_file(tp, root=tmp)
            self.assertTrue(any('segmentThumb' in p for p in probs), probs)
            self.assertTrue(any('标准开关不同心' in p for p in probs), probs)
            self.assertTrue(any('curves.press' in p for p in probs), probs)
            self.assertTrue(any('highContrastLight.error' in p for p in probs), probs)

            bad_glyphs = {'packs': {'p': {'key': [0, 0, 24, 24, '<path d="M0 0"/>'], 'key-file': [0, 0, 24, 24, '<path d="M0 0"/>']}}}
            gp = _write(tmp, 'design/glyphs.json', json.dumps(bad_glyphs))
            gprobs = check_ui.check_glyphs_file(gp, root=tmp)
            self.assertEqual(len(gprobs), 1, gprobs)

    def test_real_repository_passes_full_ui_scan(self):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            check_ui.main([])
        self.assertIn('ui check ok', out.getvalue())


if __name__ == '__main__':
    unittest.main()
