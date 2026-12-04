"""Exercise the UI gate through its normal command line using a synthetic app."""
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


class UiGateTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.script = self.root / 'tools/check_ui.py'
        self.script.parent.mkdir()
        shutil.copyfile(Path(__file__).with_name('check_ui.py'), self.script)
        for name in ('main.dart', 'pages/page.dart', 'ui/control.dart', 'theme/theme.dart'):
            self.source(name, '')

    def source(self, name, dart):
        path = self.root / 'app/lib' / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(dart, encoding='utf-8')

    def run_gate(self):
        return subprocess.run([sys.executable, self.script], cwd=self.root,
                              capture_output=True, text=True)

    def test_layout_expressions_and_local_aliases(self):
        for argument in ('box.maxWidth * .4', 'side ? unit : 2', 'math.min(upper, unit)'):
            with self.subTest(argument=argument):
                self.source('pages/page.dart', f'''Widget build() {{
                  const double gap = 17.0;
                  final unit = gap;
                  return SharedPanel(maxHeight:\n {argument});
                }}''')
                result = self.run_gate()
                self.assertEqual(result.returncode, 1)
                self.assertIn('app/lib/pages/page.dart:4:', result.stdout)

    def test_style_arguments_use_the_design_source(self):
        for usage in (
            'style.copyWith(fontWeight: FontWeight.w600)',
            'style.copyWith(fontWeight: const FontWeight(650))',
            'ink.withValues(\n alpha: selected ? mix : 0)',
            'Opacity(opacity: mix * factor)',
            'ink.withOpacity(mix)',
            'Color.lerp(ink, other,\n mix)',
            'KSurfaceGradient(factor * angle, colors: colors)',
            'AnimationController(duration: Duration(milliseconds: still ? 0 : delay))',
            'Fade(duration: hold)',
        ):
            with self.subTest(usage=usage):
                self.source('ui/control.dart', f'''void build() {{
                    const mix = .24;
                    const angle = 163;
                    const delay = 400;
                    const Duration hold = Duration(milliseconds: 400);
                    {usage};
                }}''')
                result = self.run_gate()
                self.assertEqual(result.returncode, 1)
                self.assertIn('app/lib/ui/control.dart:', result.stdout)

    def test_coordinate_and_unit_exceptions(self):
        self.source('ui/control.dart', '''
          void paint(Canvas canvas, Size size) {
            final center = Offset(.92, .83);
            final rect = Rect.fromCircle(center: center, radius: 24);
            ellipse(center, const Size(.55, .66));
          }
          Shader createShader(Rect rect) {
            final radians = degrees * math.pi / 180;
            return shader(Offset(math.sin(radians), 0));
          }
          const path = """M 5,20
FontWeight.bold; height: 42""";
          /* Padding(padding: EdgeInsets.all(45)) */
          enum Id { one, two, three }
          const protocolId = 222;
          void layout() {
            const gap = 17;
            { const gap = KSpace.xs; SizedBox(height: gap); }
            SizedBox(height: count > 5 ? KSpace.lg : KSpace.sm);
            SizedBox(height: max(KSpace.md, hasRows(12) ? KSpace.lg : KSpace.sm));
            SizedBox(width: 2, height: 1, child: Device(protocolId: 49));
            ink.withValues(alpha: active ? 1 : 0);
            Opacity(opacity: shown ? 1.0 : 0.0);
            final remaining = seconds * 1000;
            Timer(Duration(milliseconds: remaining), tick);
          }
        ''')
        result = self.run_gate()
        self.assertEqual(result.returncode, 0, result.stdout)

    def test_layout_constructors_check_named_insets(self):
        self.source('pages/page.dart', 'final inset = EdgeInsets.only(left: 8);')
        result = self.run_gate()
        self.assertEqual(result.returncode, 1)
        self.assertIn('app/lib/pages/page.dart:1:', result.stdout)

    def test_default_targets_include_entry_theme_and_nested_sources(self):
        names = ['main.dart', 'pages/sub/page.dart', 'ui/src/control.dart', 'theme/theme.dart']
        for name in [*names, 'theme/tokens.g.dart', 'ui/glyphs.g.dart', 'host/effects.dart']:
            self.source(name, 'const gap = SizedBox(height: 17);')
        result = self.run_gate()
        self.assertEqual(result.returncode, 1)
        paths = {line.split(':')[0] for line in result.stdout.splitlines()}
        self.assertEqual(paths, {'app/lib/' + name for name in names})

    def test_material_controls_only_in_shared_ui(self):
        for name in ('pages/page.dart', 'ui/control.dart'):
            self.source(name, 'Widget build() => FilledButton(onPressed: submit, child: label);')
        result = self.run_gate()
        self.assertEqual(result.returncode, 1)
        self.assertIn('app/lib/pages/page.dart:1:', result.stdout)
        self.assertNotIn('app/lib/ui/control.dart', result.stdout)


class H5TokenTest(unittest.TestCase):
    def test_settings_bindings_survive_regeneration(self):
        repo = Path(__file__).resolve().parents[1]
        files = ('tools/gen_tokens.py', 'design/tokens.json', 'design/keelune-review.html',
                 'app/lib/ui/glyphs.g.dart', 'app/lib/theme/tokens.g.dart',
                 'app/macos/Runner/SettingsWindowTokens.g.swift')
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for name in files:
                (root / name).parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(repo / name, root / name)
            preview = root / 'design/keelune-review.html'
            original = preview.read_text(encoding='utf-8')
            edited = original
            for selector, role, literal in [
                ('.vs-field > label', 'type-weight-semibold', '500'),
                ('.device', 'opacity-settingsCanvasSurface', '70%'),
                ('.mini', 'layout-settingsPaletteRailFraction', '25%'),
                ('.sheet > i', 'layout-settingsPaletteLineFraction', '50%'),
                ('.chips4', 'space-settingsPaletteSwatchGap', '4px'),
            ]:
                rule = rf'(?m)^({re.escape(selector)}\s*\{{[^{{}}]*?)' + re.escape(f'var(--k-{role})')
                edited, count = re.subn(rule, lambda match: match[1] + literal, edited)
                self.assertEqual(count, 1, selector)
            preview.write_text(edited, encoding='utf-8')
            generator = [sys.executable, root / 'tools/gen_tokens.py']
            check = subprocess.run([*generator, '--check'], capture_output=True, text=True)
            self.assertNotEqual(check.returncode, 0)
            self.assertIn('stale: design/keelune-review.html', check.stderr)
            subprocess.run(generator, check=True, capture_output=True, text=True)
            self.assertTrue(preview.read_text(encoding='utf-8') == original,
                            'Regeneration must restore the settings rules and preserve the other CSS')


if __name__ == '__main__':
    unittest.main()
