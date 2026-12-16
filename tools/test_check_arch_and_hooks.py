#!/usr/bin/env python3
"""Self-tests for tools/check_arch.py, tools/gen_tokens.py import safety, and .agents/hooks/*."""
import contextlib
import io
import json
import shlex
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
for _path in (ROOT / 'tools', ROOT / '.agents' / 'hooks'):
    _text = str(_path)
    if _text not in sys.path:
        sys.path.insert(0, _text)

import check_arch  # noqa: E402
import gen_tokens  # noqa: E402
import post_tool_use  # noqa: E402
import pre_tool_use  # noqa: E402
if (ROOT / '.agents/hooks/session_start.py').is_file():
    import session_start  # noqa: E402
else:
    session_start = None
import stop_check  # noqa: E402


def _write(base: Path, rel: str, content: str = '') -> Path:
    target = base / rel
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(content, encoding='utf-8')
    return target


def _run_hook(script: str, raw_stdin: str) -> subprocess.CompletedProcess:
    return subprocess.run(
        [sys.executable, '-B', script],
        cwd=ROOT / '.agents',
        input=raw_stdin,
        capture_output=True,
        text=True,
        timeout=5,
        check=False,
    )


class GenTokensImportTest(unittest.TestCase):
    def test_gen_tokens_exposes_main_without_import_side_effects(self):
        self.assertTrue(callable(gen_tokens.main))

    def test_existing_token_values_satisfy_design_contract(self):
        tokens = json.loads(gen_tokens.SRC.read_text(encoding='utf-8'))
        gen_tokens.validate_tokens(tokens, gen_tokens.color_variants(tokens))

    def test_rejects_nonstandard_weights_in_every_typography_group(self):
        for group in ('roles', 'pointer', 'touch', 'weights'):
            with self.subTest(group=group):
                tokens = json.loads(gen_tokens.SRC.read_text(encoding='utf-8'))
                typography = tokens['type']
                if group == 'weights':
                    typography['weights']['medium'] = 700
                else:
                    roles = typography['roles'] if group == 'roles' else typography['byInput'][group]
                    roles[next(iter(roles))][2] = 700
                with self.assertRaisesRegex(ValueError, '400.*500.*600'):
                    gen_tokens.validate_tokens(tokens, gen_tokens.color_variants(tokens))

    def test_rejects_low_contrast_in_base_high_contrast_and_style_palettes(self):
        for palette in ('light', 'highContrastLight', 'violetDark'):
            with self.subTest(palette=palette):
                tokens = json.loads(gen_tokens.SRC.read_text(encoding='utf-8'))
                if palette == 'violetDark':
                    colors = tokens['styles']['violet']['dark']
                    colors['on-primary'] = colors['primary']
                else:
                    colors = tokens['colors'][palette]
                    colors['on-surface'] = tokens['colors']['light']['surface']
                with self.assertRaisesRegex(ValueError, 'contrast.*4.5'):
                    gen_tokens.validate_tokens(tokens, gen_tokens.color_variants(tokens))


class CheckArchTest(unittest.TestCase):
    def test_page_forbidden_imports_and_channels(self):
        raw = (
            "import 'package:flutter/material.dart';\n"
            "import 'dart:io';\n"
            "import 'dart:ffi';\n"
            "import 'package:http/http.dart' as http;\n"
            "final ch = MethodChannel('keeva');\n"
            "final ev = EventChannel('keeva/events');\n"
            "final bm = BasicMessageChannel('keeva/msg', StringCodec());\n"
            "final client = HttpClient();\n"
        )
        problems = check_arch.check_source('app/lib/pages/sample.dart', raw)
        self.assertEqual(len(problems), 7, problems)
        self.assertIn('dart:io', problems[0])
        self.assertIn('dart:ffi', problems[1])
        self.assertIn('package:http/', problems[2])
        self.assertIn('MethodChannel', problems[3])
        self.assertIn('EventChannel', problems[4])
        self.assertIn('BasicMessageChannel', problems[5])
        self.assertIn('HttpClient', problems[6])

        commented = (
            "// import 'dart:io'; import 'dart:ffi';\n"
            "/* BasicMessageChannel HttpClient MethodChannel */\n"
            "const s = 'MethodChannel BasicMessageChannel HttpClient';\n"
            "const rawLiteral = r'MethodChannel HttpClient';\n"
        )
        self.assertEqual(check_arch.check_source('app/lib/pages/sample.dart', commented), [])

        # Raw string ending with backslash r'\' must not swallow subsequent code.
        after_raw_backslash = (
            "const backslash = r'\\';\n"
            "const tripleRaw = r'''\\''';\n"
            "final leaked = MethodChannel('keeva');\n"
        )
        raw_problems = check_arch.check_source('app/lib/pages/sample.dart', after_raw_backslash)
        self.assertEqual(len(raw_problems), 1, raw_problems)
        self.assertIn('MethodChannel', raw_problems[0])

    def test_all_non_generated_app_lib_blocks_http_and_rust_wasm_included(self):
        bad_http = (
            "import 'package:http/http.dart' as http;\n"
            "final client = HttpClient();\n"
        )
        for rel in (
            'app/lib/main.dart',
            'app/lib/host/effect_host.dart',
            'app/lib/platform/platform_channel.dart',
            'app/lib/theme/app_theme.dart',
        ):
            with self.subTest(rel=rel):
                problems = check_arch.check_source(rel, bad_http)
                self.assertEqual(len(problems), 2, problems)

        # Generated FRB and *.g.dart files remain exempt.
        self.assertEqual(check_arch.check_source('app/lib/src/rust/frb_generated.dart', bad_http), [])
        self.assertEqual(check_arch.check_source('app/lib/theme/tokens.g.dart', bad_http), [])

        target_rels = {p.relative_to(ROOT).as_posix() for p in check_arch.code_targets(ROOT)}
        self.assertIn('app/lib/main.dart', target_rels)
        self.assertTrue(any(r.startswith('app/lib/host/') for r in target_rels))
        self.assertTrue(any(r.startswith('app/lib/platform/') for r in target_rels))
        self.assertTrue(any(r.startswith('app/lib/theme/') for r in target_rels))
        self.assertTrue(any(r.startswith('extensions/chrome/crypto/wasm/') and r.endswith('.rs') for r in target_rels))
        self.assertFalse(any(r.startswith('app/lib/src/rust/') for r in target_rels))
        self.assertFalse(hasattr(check_arch, 'targets'))

    def test_page_and_ui_platform_import_whitelists(self):
        pc_import = "import '../platform/platform_channel.dart';\n"
        fill_import = "import '../platform/android_fill_bridge.dart';\n"
        other_import = "import '../platform/unregistered_bridge.dart';\n"

        for allowed_page in check_arch.PAGE_PORTS:
            self.assertEqual(check_arch.check_source(f'app/lib/pages/{allowed_page}', pc_import), [])
        self.assertEqual(len(check_arch.check_source('app/lib/pages/new_page.dart', pc_import)), 1)
        self.assertEqual(len(check_arch.check_source('app/lib/pages/sub/app_shell.dart', pc_import)), 1)

        for allowed_fill in check_arch.ANDROID_FILL_PORTS:
            self.assertEqual(check_arch.check_source(f'app/lib/pages/{allowed_fill}', fill_import), [])
        self.assertEqual(len(check_arch.check_source('app/lib/pages/new_page.dart', fill_import)), 1)
        self.assertEqual(len(check_arch.check_source('app/lib/pages/sub/autofill_picker.dart', fill_import)), 1)
        self.assertEqual(len(check_arch.check_source('app/lib/pages/app_shell.dart', other_import)), 1)

        # Shared UI boundary: only app/lib/ui/src/k_chrome.dart may import platform_channel.dart.
        self.assertEqual(
            check_arch.check_source('app/lib/ui/src/k_chrome.dart', "import '../../platform/platform_channel.dart';\n"),
            [],
        )
        self.assertEqual(
            len(check_arch.check_source('app/lib/ui/src/k_chrome.dart', "import '../../platform/android_fill_bridge.dart';\n")),
            1,
        )
        self.assertEqual(
            len(check_arch.check_source('app/lib/ui/src/k_button.dart', "import '../../platform/platform_channel.dart';\n")),
            1,
        )
        bad_ui = (
            "import 'dart:io';\n"
            "import 'dart:ffi';\n"
            "import 'package:http/http.dart';\n"
            "final c = MethodChannel('x');\n"
            "final h = HttpClient();\n"
        )
        self.assertEqual(len(check_arch.check_source('app/lib/ui/src/k_bad.dart', bad_ui)), 5)

    def test_rust_core_and_platform_boundaries(self):
        clean_core = (
            '// unsafe #[cfg(target_os = "macos")]\n'
            'const A: &str = r#"unsafe #[cfg(target_arch = "x86_64")]"#;\n'
            '#[cfg(test)]\nmod tests {}\n'
        )
        self.assertEqual(check_arch.check_source('crates/keeva_core/src/lib.rs', clean_core), [])

        bad_core = (
            'pub fn f() { unsafe {} }\n'
            '#[cfg(target_os = "macos")]\nfn mac() {}\n'
            '#[cfg_attr(target_arch = "aarch64", allow(dead_code))]\nfn arm() {}\n'
        )
        self.assertEqual(len(check_arch.check_source('crates/keeva_core/src/lib.rs', bad_core)), 3)

        bad_core_toml = (
            '[dependencies]\n'
            'keeva_facade = { path = "../keeva_facade" }\n'
            '[dependencies.flutter_rust_bridge]\n'
            'version = "2"\n'
            'ureq = "2.9"\n'
            'rustls.workspace = true\n'
            'facade_alias = { path = "../keeva_facade" }\n'
            'facade_pkg = { package = "keeva_facade", version = "0.1" }\n'
            '[dependencies.sneaky]\n'
            'path = "../keeva_facade/"\n'
        )
        self.assertEqual(len(check_arch.check_source('crates/keeva_core/Cargo.toml', bad_core_toml)), 7)

        bad_plat_rs = (
            'use keeva_core::Session;\n'
            'use ureq::Agent;\n'
            'pub fn p() { unsafe {} }\n'
        )
        self.assertEqual(len(check_arch.check_source('crates/keeva_platform/src/lib.rs', bad_plat_rs)), 3)

        bad_plat_toml = (
            '[dependencies]\n'
            'keeva_core = { path = "../keeva_core" }\n'
            'ureq.workspace = true\n'
            '[dependencies.rustls]\n'
            'workspace = true\n'
        )
        self.assertEqual(len(check_arch.check_source('crates/keeva_platform/Cargo.toml', bad_plat_toml)), 3)

    def test_native_http_clients_and_chrome_console_forbidden(self):
        swift_bad = 'let s = URLSession.shared\n// URLSession in comment\n'
        swift_problems = check_arch.check_source('app/macos/Runner/Net.swift', swift_bad)
        self.assertEqual(len(swift_problems), 1)
        self.assertIn('keeva_facade', swift_problems[0])

        kt_bad = (
            'import okhttp3.OkHttpClient\n'
            'import java.net.HttpURLConnection\n'
            'val c = OkHttpClient()\n'
        )
        kt_problems = check_arch.check_source('app/android/app/src/main/kotlin/tech/taicheng/keeva/Net.kt', kt_bad)
        self.assertEqual(len(kt_problems), 3)

        js_bad = 'console.log("secret");\nconsole.error(err);\n// console.warn("ok")\n'
        self.assertEqual(len(check_arch.check_source('extensions/chrome/background.js', js_bad)), 2)
        self.assertEqual(check_arch.check_source('extensions/chrome/test/background.test.mjs', js_bad), [])

        win_bad = (
            'const int budget = 1\'000\'000;\n'
            'HINTERNET s = WinHttpOpen(L"Keeva", 0, nullptr, nullptr, 0);\n'
            'WinHttpSendRequest(s, nullptr, 0, nullptr, 0, 0, 0);\n'
            'URLDownloadToFileW(nullptr, L"https://a", L"b", 0, nullptr);\n'
            '// WinHttpConnect ignored in comment\n'
            'const char* lit = "WinHttpOpen";\n'
            'const int end = 2\'000;\n'
        )
        win_problems = check_arch.check_source('app/windows/runner/net.cxx', win_bad)
        self.assertEqual(len(win_problems), 3, win_problems)
        self.assertIn('keeva_facade', win_problems[0])
        self.assertEqual(len(check_arch.check_source('app/windows/runner/net.hxx', 'InternetConnectW(0);\n')), 1)

    def test_all_platform_zero_skip_static_gate(self):
        # 1. Rust
        rs_bad = (
            '// #[ignore]\n'
            'const S: &str = "#[ignore]";\n'
            '#[test]\n#[ignore]\nfn a() {}\n'
            '#[cfg_attr(test, ignore = "later")]\nfn b() {}\n'
        )
        self.assertEqual(len(check_arch.check_source('crates/keeva_core/tests/t.rs', rs_bad)), 2)
        self.assertEqual(len(check_arch.check_source('extensions/chrome/test/interop/tests/t.rs', rs_bad)), 2)
        self.assertEqual(len(check_arch.check_source('extensions/chrome/crypto/wasm/src/lib.rs', rs_bad)), 2)
        self.assertEqual(check_arch.count_test_skips('extensions/chrome/crypto/wasm/src/lib.rs', rs_bad), 2)

        # 2. Dart
        dart_bad = "test('x', () {}, skip: true);\n"
        self.assertEqual(len(check_arch.check_source('app/test/foo_test.dart', dart_bad)), 1)
        self.assertEqual(len(check_arch.check_source('app/integration_test/foo_test.dart', dart_bad)), 1)
        self.assertEqual(
            check_arch.check_source(
                'app/integration_test/android_host_test.dart',
                "testWidgets('x', (t) async {}, skip: !Platform.isAndroid);\n",
            ),
            [],
        )

        # 3. Swift
        swift_bad = 'func testA() throws { throw XCTSkip("no") }\n'
        self.assertEqual(len(check_arch.check_source('app/macos/PlatformContractsTests/A.swift', swift_bad)), 1)

        # 4. Kotlin
        kt_bad = '@Ignore("todo")\n@Disabled\nfun testA() {}\n'
        self.assertEqual(len(check_arch.check_source('app/android/app/src/test/kotlin/A.kt', kt_bad)), 2)

        # 5. Node extension tests
        mjs_bad = (
            'test.skip("a", () => {});\n'
            'it.skip("b", () => {});\n'
            'describe.skip("c", () => {});\n'
            'test("d", { skip: true }, () => {});\n'
        )
        self.assertEqual(len(check_arch.check_source('extensions/chrome/test/a.test.mjs', mjs_bad)), 4)

        # 6. Windows C++ native tests
        cpp_bad = 'const int n = 1\'000\'000;\nTEST(Host, Case) { GTEST_SKIP() << "todo"; }\nconst int m = 2\'000;\n// GTEST_SKIP()\n'
        self.assertEqual(len(check_arch.check_source('app/windows/tests/host_test.cxx', cpp_bad)), 1)

    def test_check_inventory_strict_capabilities_and_whitelists(self):
        with tempfile.TemporaryDirectory() as td:
            tmp = Path(td).resolve()
            _write(
                tmp,
                'crates/keeva_platform/src/lib.rs',
                'pub const CAPABILITIES: &[&str] = &["readFile", "openURL"];\nconst UNRELATED: &str = "leakedLiteral";\n',
            )
            _write(tmp, 'crates/keeva_platform/tests/contract.rs', 'const EXTRA: &str = "extraCap";\n')
            _write(tmp, 'docs/architecture.md', 'Capabilities: readFile, openURL\n')
            _write(
                tmp,
                'app/lib/platform/platform_channel.dart',
                (
                    "// _methods.invokeMethod('ignoredMethod');\n"
                    "await _methods.invokeMethod<void>('readFile');\n"
                    "await _methods.invokeMapMethod<String, Object?>('openURL');\n"
                    "await _methods.invokeMethod<void>('openWindow');\n"
                ),
            )
            _write(
                tmp,
                'app/lib/platform/android_fill_bridge.dart',
                "await _channel.invokeMethod<bool>('openSystemFillSettings');\n",
            )
            self.assertEqual(check_arch.check_inventory(tmp), [])

            # Strings present in contract.rs or outside CAPABILITIES must NOT be accepted!
            _write(
                tmp,
                'app/lib/platform/platform_channel.dart',
                (
                    "await _methods.invokeListMethod<String>('extraCap');\n"
                    "await _methods.invokeMethod<void>('leakedLiteral');\n"
                ),
            )
            _write(
                tmp,
                'app/lib/platform/android_fill_bridge.dart',
                "await _channel.invokeMethod<void>('rogueFillMethod');\n",
            )
            inv_problems = check_arch.check_inventory(tmp)
            self.assertEqual(len(inv_problems), 3, inv_problems)
            self.assertIn('extraCap', inv_problems[0])
            self.assertIn('leakedLiteral', inv_problems[1])
            self.assertIn('rogueFillMethod', inv_problems[2])

        self.assertEqual(check_arch.check_inventory(ROOT), [])

    def test_check_docs_and_sensitive_files_on_synthetic_repo(self):
        with tempfile.TemporaryDirectory() as td:
            tmp = Path(td).resolve()
            _write(tmp, 'docs/testing.md', '运行 `make quick` 与 `make check-ui`。\n')
            _write(
                tmp,
                'AGENTS.md',
                (
                    '旧变量 KEEPLUNE_CARGO_ARGS 与 KEELUNE_CARGO_ARGS 应报错。\n'
                    '正常链接 [测试](docs/testing.md)。\n'
                    '断链 [不存在](docs/missing.md)。\n'
                    '行内代码 `[伪链接](not/real.md)` 与代码块：\n'
                    '```markdown\n'
                    '[代码块伪链接](also/not/real.md)\n'
                    '```\n'
                    '外链 [web](https://example.com) 与锚点 [sec](#top)。\n'
                ),
            )
            _write(tmp, 'README.zh-CN.md', '断链 [中文不存在](docs/missing-zh.md)。\n')
            doc_problems = check_arch.check_docs(tmp)
            self.assertEqual(len(doc_problems), 4, doc_problems)
            joined = '\n'.join(doc_problems)
            self.assertIn('KEEPLUNE_CARGO_ARGS', joined)
            self.assertIn('KEELUNE_CARGO_ARGS', joined)
            self.assertIn('docs/missing.md', joined)
            self.assertIn('docs/missing-zh.md', joined)

            _write(tmp, 'crates/keeva_platform/src/lib.rs', 'pub const CAPABILITIES: &[&str] = &[];\n')
            _write(tmp, 'app/lib/platform/platform_channel.dart', '')

            # Agent hygiene guard: AGENTS.md byte budget, no SessionStart injection, no unverified SKILL.md.
            _write(tmp, 'AGENTS.md', 'x' * (check_arch.MAX_AGENTS_MD_BYTES + 1))
            _write(
                tmp,
                '.agents/hooks.json',
                json.dumps({'routing': {'SessionStart': [{'type': 'command', 'command': 'python3 -B hooks/x.py'}]}}),
            )
            _write(tmp, '.agents/skills/demo/SKILL.md', '# Demo\n')
            hygiene = check_arch.check_agent_hygiene(tmp)
            self.assertEqual(len(hygiene), 3, hygiene)
            self.assertTrue(any('AGENTS.md' in p and '字节超过上限' in p for p in hygiene))
            self.assertTrue(any('SessionStart' in p for p in hygiene))
            self.assertTrue(any('.agents/skills/demo/SKILL.md' in p for p in hygiene))

            # Incremental main on .agents/hooks.json and AGENTS.md must also catch hygiene regressions.
            inc_out = io.StringIO()
            with contextlib.redirect_stdout(inc_out):
                inc_code = check_arch.main(['.agents/hooks.json'], root=tmp)
            self.assertEqual(inc_code, 1)
            self.assertIn('SessionStart', inc_out.getvalue())

            sens_problems = check_arch.check_sensitive_files(
                tmp,
                rel_paths=[
                    '.env',
                    '.env.local',
                    '.env.example',
                    '.signing.env',
                    '.signing.env.local',
                    '.signing.env.example',
                    'app/android/key.properties',
                    'app/macos/Runner/Configs/LocalSigning.xcconfig',
                    'certs/dev.p12',
                    'leak.kdbx',
                    'leak.key',
                    'test-vaults/01-ReadWrite-KDBX-4.0.kdbx',
                    'test-vaults/synthetic.key',
                ],
            )
            self.assertEqual(len(sens_problems), 9, sens_problems)

        ignored = subprocess.run(
            ['git', 'check-ignore', '.signing.env.local'],
            cwd=ROOT,
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(ignored.returncode, 0)
        unignored = subprocess.run(
            ['git', 'check-ignore', '.signing.env.example'],
            cwd=ROOT,
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertNotEqual(unignored.returncode, 0)

    def test_inventory_does_not_require_duplicate_markdown_capabilities(self):
        with tempfile.TemporaryDirectory() as td:
            tmp = Path(td).resolve()
            _write(tmp, 'crates/keeva_platform/src/lib.rs', 'pub const CAPABILITIES: &[&str] = &["readFile"];\n')
            _write(tmp, 'app/lib/platform/platform_channel.dart', "await channel.invokeMethod<void>('readFile');\n")
            self.assertEqual(check_arch.check_inventory(tmp), [])
            self.assertEqual(check_arch.check_docs(tmp), [])

    def test_production_crates_cannot_add_feature_sections(self):
        for crate in ('keeva_core', 'keeva_platform', 'keeva_facade'):
            with self.subTest(crate=crate):
                problems = check_arch.check_source(f'crates/{crate}/Cargo.toml', '[features]\ntest-mode = []\n')
                self.assertEqual(len(problems), 1, problems)
                self.assertIn('[features]', problems[0])
        self.assertEqual(check_arch.check_source('crates/keeva_core/Cargo.toml', '# [features]\n[package]\nname = "fixture"\n'), [])
        self.assertEqual(check_arch.check_source('tests/interop/Cargo.toml', '[features]\nfixture = []\n'), [])

    def test_tls_bypasses_are_rejected_only_in_production_items(self):
        forbidden = ('danger_accept_invalid_certs', 'danger_accept_invalid_hostnames')
        for prefix in ('crates/keeva_core/src/', 'crates/keeva_facade/src/'):
            with self.subTest(prefix=prefix):
                source = '\n'.join(f'fn f{i}() {{ client.{name}(true); }}' for i, name in enumerate(forbidden))
                source += '\nfn unsafe_tls() { config.dangerous(); }\n'
                problems = check_arch.check_source(prefix + 'http.rs', source)
                self.assertEqual(len(problems), 3, problems)
                self.assertTrue(all('TLS' in problem for problem in problems))
                test_only = '#[cfg(test)]\nmod tests { fn fixture() { config.dangerous(); } }\n'
                self.assertEqual(check_arch.check_source(prefix + 'http.rs', test_only), [])
                self.assertEqual(len(check_arch.check_source(prefix + 'http.rs', test_only + 'fn client() { config.dangerous(); }\n')), 1)
                test_function = '#[cfg(test)]\nfn fixture() { client.danger_accept_invalid_certs(true); }\n'
                self.assertEqual(check_arch.check_source(prefix + 'http.rs', test_function), [])
        harmless = '// config.dangerous();\nconst NOTE: &str = "danger_accept_invalid_certs";\n'
        self.assertEqual(check_arch.check_source('crates/keeva_facade/src/http.rs', harmless), [])

    def test_repository_file_gate_rejects_junk_and_throwaway_scripts(self):
        with tempfile.TemporaryDirectory() as td:
            tmp = Path(td).resolve()
            for rel in ('.DS_Store', 'docs/.DS_Store', 'app/.DS_Store', 'tools/verify_probe.py'):
                _write(tmp, rel, '')
            _write(tmp, 'target/verify_fixture.py', '')
            _write(tmp, 'build/.DS_Store', '')
            _write(tmp, 'docs/verify_policy.md', '# Fixture\n')
            problems = check_arch.check_repository_files(tmp)
            self.assertEqual(len(problems), 4, problems)
            self.assertTrue(any('tools/verify_probe.py' in problem for problem in problems))
            self.assertFalse(any('target/' in problem or 'build/' in problem for problem in problems))

    def test_real_repo_code_targets_pass_under_budget(self):
        start = time.perf_counter()
        code_files = [str(p.relative_to(ROOT)) for p in check_arch.code_targets(ROOT)]
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = check_arch.main(code_files)
        elapsed = time.perf_counter() - start
        self.assertEqual(code, 0, out.getvalue())
        self.assertEqual(out.getvalue(), '')
        self.assertLess(elapsed, 2.0, f'check_arch code scan took {elapsed:.3f}s')

    def test_main_rejects_missing_or_outside_file(self):
        for arg in ('nonexistent_arch_target.dart', '/tmp/outside_keeva_arch.dart'):
            out = io.StringIO()
            with contextlib.redirect_stdout(out):
                code = check_arch.main([arg])
            self.assertEqual(code, 1)
            self.assertIn('找不到仓库内待检查文件', out.getvalue())

    def test_dart_test_rejects_add_teardown_on_ensure_semantics_handle(self):
        bad_code = (
            'void main() {\n'
            '  testWidgets("a", (tester) async {\n'
            '    final semantics = tester.ensureSemantics();\n'
            '    addTearDown(semantics.dispose);\n'
            '  });\n'
            '  testWidgets("b", (tester) async {\n'
            '    final handle = tester.ensureSemantics();\n'
            '    addTearDown(() => handle.dispose());\n'
            '  });\n'
            '}\n'
        )
        good_code = (
            'void main() {\n'
            '  testWidgets("ok", (tester) async {\n'
            '    final host = Object();\n'
            '    addTearDown(host.dispose);\n'
            '    final semantics = tester.ensureSemantics();\n'
            '    try {\n'
            '      // assertions\n'
            '    } finally {\n'
            '      semantics.dispose();\n'
            '    }\n'
            '  });\n'
            '}\n'
        )
        bad_problems = check_arch.check_source('app/test/bad_semantics_test.dart', bad_code)
        good_problems = check_arch.check_source('app/test/good_semantics_test.dart', good_code)
        self.assertEqual(len(bad_problems), 2)
        self.assertTrue(any('semantics' in p and 'finally' in p for p in bad_problems))
        self.assertTrue(any('handle' in p and 'finally' in p for p in bad_problems))
        self.assertEqual(good_problems, [])


class HooksConfigAndSessionStartTest(unittest.TestCase):
    def test_hooks_json_structure_and_post_hook_matchers(self):
        config = json.loads((ROOT / '.agents' / 'hooks.json').read_text(encoding='utf-8'))

        session_hooks = config.get('keeva-routing', {}).get('SessionStart', [])
        session_cmds = [h['command'] for h in session_hooks]
        if session_hooks:
            self.assertTrue(any('hooks/session_start.py' in c for c in session_cmds))

        safety = config['keeva-safety']
        pre_matchers = [g['matcher'] for g in safety['PreToolUse']]
        self.assertTrue(any('call_mcp_tool' in m for m in pre_matchers))
        pre_cmds = [h['command'] for g in safety['PreToolUse'] for h in g['hooks']]
        self.assertTrue(any('hooks/pre_tool_use.py' in c for c in pre_cmds))

        fast = config['keeva-fast-checks']
        post_matchers = [g['matcher'] for g in fast['PostToolUse']]
        self.assertEqual(
            post_matchers,
            ['edit_file|write_file|mcp_agy-fast_fast_apply_edits|call_mcp_tool'],
        )
        post_timeouts = [h['timeout'] for g in fast['PostToolUse'] for h in g['hooks']]
        stop_timeouts = [h['timeout'] for h in fast['Stop']]
        self.assertEqual(post_timeouts, [30])
        self.assertEqual(stop_timeouts, [30])
        post_cmds = [h['command'] for g in fast['PostToolUse'] for h in g['hooks']]
        stop_cmds = [h['command'] for h in fast['Stop']]
        self.assertTrue(any('hooks/post_tool_use.py' in c for c in post_cmds))
        self.assertTrue(any('hooks/stop_check.py' in c for c in stop_cmds))

        for cmd in (*session_cmds, *pre_cmds, *post_cmds, *stop_cmds):
            script_tokens = [t for t in shlex.split(cmd) if t.startswith('hooks/') and t.endswith('.py')]
            self.assertTrue(script_tokens, f'missing script token in {cmd}')
            for rel in script_tokens:
                self.assertTrue((ROOT / '.agents' / rel).is_file(), f'missing {rel}')

    def test_session_start_protojson_output_and_error_fallback(self):
        if not (ROOT / '.agents/hooks/session_start.py').is_file():
            config = json.loads((ROOT / '.agents/hooks.json').read_text(encoding='utf-8'))
            self.assertFalse(config.get('keeva-routing', {}).get('SessionStart', []))
            return
        valid = _run_hook('hooks/session_start.py', json.dumps({'conversationId': 'conv-1'}))
        self.assertEqual(valid.returncode, 0)
        parsed = json.loads(valid.stdout)
        if (ROOT / '.agents/skills/poteto-mode/SKILL.md').is_file():
            self.assertEqual(set(parsed.keys()), {'injectSteps'})
            self.assertEqual(parsed['injectSteps'][0]['systemMessage']['systemMessage'], session_start.ROUTING_MESSAGE)
        else:
            self.assertEqual(parsed, {})
        with tempfile.TemporaryDirectory() as td:
            synthetic_root = Path(td)
            self.assertEqual(session_start.evaluate({}, root=synthetic_root), {})
            _write(synthetic_root, '.agents/skills/poteto-mode/SKILL.md', '# Synthetic skill\n')
            message = session_start.evaluate({}, root=synthetic_root)['injectSteps'][0]['systemMessage']['systemMessage']
            self.assertEqual(message, session_start.ROUTING_MESSAGE)
            self.assertIn('.agents/skills/poteto-mode/SKILL.md', message)
            self.assertIn('.agents/docs/harness/antigravity.md', message)
            self.assertIn('.agents/skills/correct/SKILL.md', message)
            self.assertIn('AGENTS.md', message)

        malformed = _run_hook('hooks/session_start.py', '{not-valid-json')
        self.assertEqual(malformed.returncode, 0)
        self.assertEqual(json.loads(malformed.stdout), {})


class PreToolUseHookTest(unittest.TestCase):
    def _eval(self, name, args, cwd=None):
        return pre_tool_use.evaluate({
            'cwd': str(cwd or ROOT),
            'toolCall': {'name': name, 'args': args},
        })

    def test_dead_aliases_removed(self):
        self.assertFalse(hasattr(pre_tool_use, 'decision'))
        self.assertFalse(hasattr(pre_tool_use, 'adds_ignore'))

    def test_blocks_outside_sensitive_files_and_local_repo_secrets(self):
        deny_cases = [
            ('read_file', {'Path': '/tmp/real.kdbx'}),
            ('read_file', {'Path': '~/secret.keyx'}),
            ('read_file', {'Path': '/tmp/cert.p12'}),
            ('read_file', {'Path': '/tmp/release.jks'}),
            ('read_file', {'Path': '/tmp/priv.pem'}),
            ('read_file', {'Path': '/tmp/id.key'}),
            ('read_file', {'Path': '/tmp/profile.mobileprovision'}),
            ('read_file', {'Path': '.env'}),
            ('read_file', {'Path': '.env.local'}),
            ('edit_file', {'Path': '.signing.env', 'Target': 'a', 'Replacement': 'b'}),
            ('read_file', {'Path': 'app/android/key.properties'}),
            ('read_file', {'Path': 'app/macos/Runner/Configs/LocalSigning.xcconfig'}),
            ('mcp_agy-fast_fast_read_slices', {'symbols': ['/tmp/real.kdbx::sym']}),
            ('mcp_agy-fast_fast_batch_search', {'cwd': '/tmp', 'queries': [{'type': 'glob', 'pattern': '*.kdbx'}]}),
            ('mcp_agy-fast_fast_batch_search', {'queries': [{'type': 'text', 'glob': '.env*', 'pattern': 'KEY'}]}),
            ('mcp_agy-fast_fast_batch_search', {'queries': [{'type': 'glob', 'pattern': '**/.signing.env'}]}),
            ('mcp_agy-fast_fast_batch_search', {'queries': [{'type': 'git', 'pattern': 'show HEAD:.env'}]}),
            ('run_command', {'CommandLine': 'cat /tmp/real.kdbx'}),
            ('run_command', {'CommandLine': 'cat .env'}),
            ('run_command', {'CommandLine': 'find ~ -name "*.kdbx"'}),
            ('run_command', {'CommandLine': 'bash -c "cat /tmp/secret.pem"'}),
            ('run_command', {'CommandLine': 'zsh -lc "cat .signing.env"'}),
            ('run_command', {'CommandLine': 'python3 -c "print(open(\'.env\').read())"'}),
            ('run_command', {'CommandLine': 'python3 -c "open(\'/tmp/a.kdbx\')"'}),
            ('run_command', {'CommandLine': 'env -C /tmp cat real.kdbx'}),
            ('run_command', {'CommandLine': 'env --chdir=/tmp cat real.kdbx'}),
            ('run_command', {'CommandLine': 'env -C /tmp -S "cat real.kdbx"'}),
            ('run_command', {'CommandLine': 'cd -P /tmp && cat real.kdbx'}),
            ('run_command', {'CommandLine': 'cd -- /tmp && cat real.kdbx'}),
            ('run_command', {'CommandLine': 'cd && cat real.kdbx'}),
            ('mcp_agy-fast_fast_apply_edits', {'edits': [], 'verify': 'cat /tmp/real.kdbx'}),
            ('mcp_agy-fast_fast_run_checks', {'commands': [{'cwd': '/tmp', 'command': 'ls *.keystore'}]}),
        ]
        for tool_name, args in deny_cases:
            with self.subTest(tool=tool_name, args=args):
                self.assertEqual(self._eval(tool_name, args)['decision'], 'deny')

    def test_allows_example_templates_and_repo_synthetic_vault_reads(self):
        allow_cases = [
            ('read_file', {'Path': '.env.example'}),
            ('read_file', {'Path': '.signing.env.example'}),
            ('read_file', {'Path': 'test-vaults/01-ReadWrite-KDBX-4.0.kdbx'}),
            ('run_command', {'CommandLine': 'cat .env.example'}),
            ('run_command', {'CommandLine': 'ls test-vaults/01-ReadWrite-KDBX-4.0.kdbx'}),
            ('mcp_agy-fast_fast_batch_search', {'queries': [{'type': 'text', 'path': '.env.example', 'pattern': 'DROPBOX'}]}),
            ('write_file', {'Path': 'tools/sample.py', 'Content': 'x = "/tmp/real.kdbx"\ny = "sudo rm -rf app"\n'}),
        ]
        for tool_name, args in allow_cases:
            with self.subTest(tool=tool_name, args=args):
                self.assertEqual(self._eval(tool_name, args), {'decision': 'allow'})

    def test_git_add_and_commit_secret_and_vault_guards(self):
        for cmd in (
            'git add .env',
            'git -C app add ../test-vaults/01-ReadWrite-KDBX-4.0.kdbx',
            'git add foo.kdbx',
            'git add cert.p12',
            'git add key.pem',
            'git add app/android/key.properties',
            'git add -f .',
        ):
            with self.subTest(cmd=cmd):
                self.assertEqual(self._eval('run_command', {'CommandLine': cmd})['decision'], 'deny')

        self.assertEqual(self._eval('run_command', {'CommandLine': 'git add .env.example'}), {'decision': 'allow'})

        with mock.patch.object(
            pre_tool_use.subprocess,
            'run',
            return_value=subprocess.CompletedProcess(['git'], 0, stdout='测.kdbx\0README.md\0', stderr=''),
        ):
            self.assertEqual(
                self._eval('run_command', {'CommandLine': 'git -C . commit -m "msg"'})['decision'],
                'deny',
            )

        with mock.patch.object(
            pre_tool_use.subprocess,
            'run',
            return_value=subprocess.CompletedProcess(['git'], 0, stdout='.env\nREADME.md\n', stderr=''),
        ):
            self.assertEqual(
                self._eval('run_command', {'CommandLine': 'git -C . commit -m "msg"'})['decision'],
                'deny',
            )

        with mock.patch.object(
            pre_tool_use.subprocess,
            'run',
            return_value=subprocess.CompletedProcess(['git'], 0, stdout='README.md\n', stderr=''),
        ):
            self.assertEqual(
                self._eval('run_command', {'CommandLine': 'git commit -m "fix install and uninstall doc"'}),
                {'decision': 'allow'},
            )
            self.assertEqual(
                self._eval('run_command', {'CommandLine': 'git commit -m "docs: isolate .env and /tmp/real.kdbx"'}),
                {'decision': 'allow'},
            )
            self.assertEqual(
                self._eval('run_command', {'CommandLine': 'git commit --message="mention .signing.env"'}),
                {'decision': 'allow'},
            )
            # git commit -F / --file must NOT be treated like -m prose!
            for bad_commit in (
                'git commit -F .env',
                'git commit --file=.env',
                'git commit -F.env',
            ):
                with self.subTest(cmd=bad_commit):
                    self.assertEqual(
                        self._eval('run_command', {'CommandLine': bad_commit})['decision'],
                        'deny',
                    )

        for git_read_bypass in (
            'git diff --no-index /dev/null .env',
            'git show HEAD:.env',
            'git -C app show HEAD:app/android/key.properties',
            'git show -m HEAD:.env',
            'git -c include.path=.signing.env config --list',
            'git diff --no-index /dev/null /tmp/real.kdbx',
        ):
            with self.subTest(cmd=git_read_bypass):
                self.assertEqual(
                    self._eval('run_command', {'CommandLine': git_read_bypass})['decision'],
                    'deny',
                )

    def test_subshells_substitutions_globs_inline_scripts_and_lazy_mcp(self):
        # 1. Subshell & command/process substitution secret/outside vault denies
        for cmd in (
            '(cat .env)',
            '(cd /tmp && cat real.kdbx)',
            'echo "$(cat .env)"',
            'echo `cat .signing.env`',
            'cat <(cat /tmp/real.kdbx)',
            'echo "don\'t $(cat .env)"',
        ):
            with self.subTest(subshell_deny=cmd):
                self.assertEqual(self._eval('run_command', {'CommandLine': cmd})['decision'], 'deny')

        # 2. Subshell risky ops & non-secret command substitutions degrade to force_ask
        for cmd in (
            '(sudo rm -rf app)',
            'echo "$(whoami)"',
            'echo `uname -a`',
            'diff <(ls app) <(ls tools)',
            'echo hi > >(cat)',
            'echo "don\'t $(id)"',
        ):
            with self.subTest(subshell_ask=cmd):
                res = self._eval('run_command', {'CommandLine': cmd})
                self.assertEqual(res['decision'], 'force_ask', cmd)

        # Single-quoted backticks / $(...) are pure literals and must not trigger substitution force_ask
        self.assertEqual(
            self._eval('run_command', {'CommandLine': "echo '$(whoami)' '`make check`'"}),
            {'decision': 'allow'},
        )

        # 3. Brace expansion & case-insensitive fnmatchcase secret globs vs common valid batch_search globs
        secret_globs = [
            '.e*',
            '.E*',
            '.sign*',
            '*.properties',
            '*.xcconfig',
            '*env*',
            '*ENV*',
            '.{env,signing.env}',
            '*.{dart,properties}',
        ]
        for pat in secret_globs:
            with self.subTest(secret_glob=pat):
                self.assertEqual(
                    self._eval('mcp_agy-fast_fast_batch_search', {'queries': [{'type': 'glob', 'pattern': pat}]})['decision'],
                    'deny',
                )
                self.assertEqual(
                    self._eval('run_command', {'CommandLine': f'ls {pat}'})['decision'],
                    'deny',
                )

        valid_globs = [
            '*',
            '**',
            '*.*',
            '**/*',
            'app/**/*',
            '*.dart',
            '*.rs',
            '*.md',
            '*.{dart,rs,md}',
            'test_check_*.py',
            '.env.example',
            '.signing.env.example',
            '.env*.example',
            '*.example',
        ]
        for pat in valid_globs:
            with self.subTest(valid_glob=pat):
                self.assertEqual(
                    self._eval('mcp_agy-fast_fast_batch_search', {'queries': [{'type': 'glob', 'pattern': pat}]}),
                    {'decision': 'allow'},
                )
                self.assertEqual(
                    self._eval('mcp_agy-fast_fast_batch_search', {'queries': [{'type': 'text', 'glob': pat, 'pattern': 'Keeva'}]}),
                    {'decision': 'allow'},
                )

        # 4. Inline scripts: trailing-space fix, python3 -Bc, node -e/-p, perl/ruby/osascript -e, and paths with spaces
        inline_denies = [
            'python3 -c \'open(".env")\'',
            'python3 -Bc "open(\'.signing.env\')"',
            'python3 -Bc \'open("/Users/taicheng/My Vaults/real.kdbx")\'',
            'node -e "require(\'fs\').readFileSync(\'/Users/taicheng/My Vaults/real.kdbx\')"',
            'node -p "require(\'fs\').readFileSync(\'.env\', \'utf8\')"',
            'perl -e \'open F, "/Users/taicheng/My Vaults/real.kdbx"\'',
            'ruby -e \'puts File.read("/Users/taicheng/My Vaults/real.kdbx")\'',
            'osascript -e \'read POSIX file "/Users/taicheng/My Vaults/real.kdbx"\'',
        ]
        for cmd in inline_denies:
            with self.subTest(inline_cmd=cmd):
                self.assertEqual(self._eval('run_command', {'CommandLine': cmd})['decision'], 'deny')

        # 5. Lazy MCP call_mcp_tool & JSON-encoded Arguments / edits
        self.assertEqual(
            self._eval(
                'call_mcp_tool',
                {
                    'ServerName': 'agy-fast_fast',
                    'ToolName': 'batch_search',
                    'Arguments': json.dumps({'queries': [{'type': 'glob', 'pattern': '.e*'}]}),
                },
            )['decision'],
            'deny',
        )
        self.assertEqual(
            self._eval(
                'call_mcp_tool',
                {
                    'ServerName': 'agy-fast_fast',
                    'ToolName': 'apply_edits',
                    'Arguments': json.dumps({
                        'edits': json.dumps([
                            {
                                'path': 'crates/keeva_core/src/lib.rs',
                                'hunks': [{'target': 'fn a() {}', 'replacement': '#[ignore]\nfn a() {}'}],
                            },
                        ]),
                    }),
                },
            )['decision'],
            'deny',
        )
        self.assertEqual(
            self._eval(
                'call_mcp_tool',
                {
                    'ServerName': 'agy-fast_fast',
                    'ToolName': 'apply_edits',
                    'Arguments': json.dumps({'edits': [{'path': '/Applications/Keeva.app/Contents/Info.plist', 'create': 'x'}]}),
                },
            )['decision'],
            'force_ask',
        )
        self.assertEqual(
            self._eval('call_mcp_tool', {'Arguments': '{malformed /tmp/real.kdbx'})['decision'],
            'deny',
        )
        self.assertEqual(
            self._eval('call_mcp_tool', {'Arguments': '{malformed-no-secret'})['decision'],
            'force_ask',
        )

    def test_blocks_adding_test_skips_across_all_stacks(self):
        deny_edits = [
            ('edit_file', {'Path': 'crates/keeva_core/src/lib.rs', 'Target': 'fn a() {}', 'Replacement': '#[ignore]\nfn a() {}'}),
            ('edit_file', {'Path': 'crates/keeva_core/src/lib.rs', 'old_string': 'fn a() {}', 'new_string': '#[cfg_attr(test, ignore)]\nfn a() {}'}),
            ('edit_file', {'Path': 'app/test/a_test.dart', 'Target': "test('a', () {});", 'Replacement': "test('a', () {}, skip: true);"}),
            ('write_file', {'Path': 'app/macos/PlatformContractsTests/A.swift', 'Content': 'func testA() throws { throw XCTSkip("x") }\n'}),
            ('write_file', {'Path': 'app/android/app/src/test/kotlin/ATest.kt', 'content': '@Disabled\nfun testA() {}\n'}),
            ('mcp_agy-fast_fast_apply_edits', {'edits': [{'path': 'extensions/chrome/test/a.test.mjs', 'create': 'test.skip("a", () => {});\n'}]}),
            ('write_file', {'Path': 'app/windows/tests/host_test.cpp', 'Content': 'TEST(Host, Case) { GTEST_SKIP(); }\n'}),
        ]
        for tool_name, args in deny_edits:
            with self.subTest(tool=tool_name, args=args):
                self.assertEqual(self._eval(tool_name, args)['decision'], 'deny')

        # Existing ignore count unchanged -> allowed.
        self.assertEqual(
            self._eval(
                'edit_file',
                {'Path': 'crates/keeva_core/src/lib.rs', 'Target': '#[ignore]\nfn a() {}', 'Replacement': '#[ignore]\nfn b() {}'},
            ),
            {'decision': 'allow'},
        )

    def test_force_ask_for_risky_commands_wrappers_and_unclosed_quotes(self):
        risky_commands = [
            'sudo ls',
            'FOO=1 sudo ls',
            'defaults write com.example.app Key 1',
            'networksetup -setdnsservers Wi-Fi 1.1.1.1',
            'security add-generic-password -a u -s s -w p',
            'flutter -d macos run',
            'FOO=bar fenv exec flutter --device-id=macos install',
            'adb -s emulator-5554 install app.apk',
            'adb uninstall tech.taicheng.keeva',
            'adb -d shell am start -n tech.taicheng.keeva/.MainActivity',
            'make test-ui',
            'make register-chrome-dev',
            'make unregister-chrome-dev',
            'make uninstall-macos',
            'python3 tools/macos/chrome_host.py register /tmp/Keeva.app',
            './tools/macos/uninstall.sh',
            'installer -pkg target/package/Keeva.pkg -target /',
            'install -m 755 a b',
            'uninstall foo',
            'open -a Safari',
            'open Keeva.app',
            'open target/package/Keeva.pkg',
            'git -C app rm lib/main.dart',
            'git rm docs/foo.md',
            'rm Makefile',
            'rm tools/check_ui.py',
            'rm .agents/hooks.json',
            'rm -rf vendor/keepass',
            'rm installer/spec.json',
            'git rm tests/interop/Cargo.toml',
            'rm CLAUDE.md',
            'rm README.md',
            'FOO=1 git -c color.ui=false reset --hard HEAD~1',
            'git push origin main',
            'git push --force origin main',
            'git send-pack origin HEAD:refs/heads/main',
            'git -c alias.p=push p origin main',
            'git --config-env alias.x=FOO x',
            'env -S "git push origin main"',
            'env -v git push origin main',
            'env -P /usr/bin git push origin main',
            'env -uFOO git push origin main',
            'exec git push origin main',
            'exec -c git push origin main',
            'exec -- git push origin main',
            'eval "git push origin main"',
            'eval -- "git push origin main"',
            '! git push origin main',
            'if true; then git push origin main; fi',
            'while git push origin main; do break; done',
            'until git push origin main; do break; done',
            'time -p git push origin main',
            'nohup -- git push origin main',
            'builtin -- eval "git push origin main"',
            'nice -n 10 git push origin main',
            'nice -n10 git push origin main',
            'nice --5 git push origin main',
            'git clean -fd',
            'git checkout -- .',
            'git checkout .',
            'git restore .',
            'git branch -D feature',
            'git stash drop',
            'git stash clear',
            'bash -c "sudo ls"',
            'cp -R Foo.app /Applications/Foo.app',
            'echo "unclosed quote',
        ]
        for cmd in risky_commands:
            with self.subTest(cmd=cmd):
                res = self._eval('run_command', {'CommandLine': cmd})
                self.assertEqual(res['decision'], 'force_ask', cmd)
                self.assertTrue(res.get('reason'))

    def test_eliminates_install_false_positives_and_allows_safe_commands(self):
        safe_commands = [
            'grep uninstall Makefile',
            'rg install docs/testing.md',
            "rg '.*?' docs/",
            'python3 -c \'import re; re.compile(".*?")\'',
            'echo "check install instructions"',
            'defaults read com.apple.finder',
            'networksetup -listallnetworkservices',
            'security find-identity -v',
            'fenv exec flutter test',
            'make check',
            'open README.md',
            'git status',
            'git -C app status',
            'git clean -n',
            'git branch -d merged-branch',
            'rm target/tmp.txt',
            'ls /Applications',
        ]
        for cmd in safe_commands:
            with self.subTest(cmd=cmd):
                self.assertEqual(self._eval('run_command', {'CommandLine': cmd}), {'decision': 'allow'})

    def test_deny_overrides_force_ask_even_with_unclosed_quote(self):
        self.assertEqual(
            self._eval('run_command', {'CommandLine': 'sudo cat /tmp/real.kdbx'})['decision'],
            'deny',
        )
        self.assertEqual(
            self._eval('run_command', {'CommandLine': 'sudo cat "/tmp/real.kdbx'})['decision'],
            'deny',
        )

    def test_subprocess_fail_closed_on_malformed_stdin(self):
        malformed = _run_hook('hooks/pre_tool_use.py', '{not-json')
        self.assertEqual(malformed.returncode, 0)
        parsed = json.loads(malformed.stdout)
        self.assertEqual(parsed['decision'], 'force_ask')
        self.assertTrue(parsed.get('reason'))


class PostToolUseHookTest(unittest.TestCase):
    def test_timeout_and_routing_for_tokens_docs_and_self_tests(self):
        self.assertEqual(post_tool_use.CHECK_TIMEOUT, 5)
        self.assertEqual(post_tool_use.SELF_TEST_TIMEOUT, 20)
        with tempfile.TemporaryDirectory() as td:
            tmp = Path(td).resolve()
            token_out = _write(tmp, 'extensions/chrome/ui_assets.g.js', '')
            hook_py = _write(tmp, '.agents/hooks/pre_tool_use.py', '')
            doc_md = _write(tmp, 'docs/testing.md', '')
            with mock.patch.object(post_tool_use, 'ROOT', tmp):
                tok_checks = dict(post_tool_use.applicable_checks([token_out], include_tokens=True))
                self.assertIn('tokens', tok_checks)

                py_checks = dict(post_tool_use.applicable_checks([hook_py]))
                self.assertIn('self-tests', py_checks)
                with mock.patch.object(
                    post_tool_use.subprocess, 'run',
                    return_value=subprocess.CompletedProcess([], 0, stdout='', stderr=''),
                ) as run_mock:
                    self.assertEqual(post_tool_use.run_fast_checks([hook_py]), [])
                    self.assertEqual(run_mock.call_args.kwargs['timeout'], 20)
                    run_mock.reset_mock()
                    self.assertEqual(post_tool_use.run_fast_checks([token_out]), [])
                    self.assertEqual(run_mock.call_args.kwargs['timeout'], 5)

                doc_checks = dict(post_tool_use.applicable_checks([doc_md]))
                self.assertEqual(
                    doc_checks['architecture'],
                    [sys.executable, '-B', 'tools/check_arch.py', 'docs/testing.md'],
                )
                glyphs_file = _write(tmp, 'design/glyphs.json', '{}')
                glyph_checks = dict(post_tool_use.applicable_checks([glyphs_file]))
                self.assertIn('tokens', glyph_checks)

    def test_apply_edits_intercepted_safely_by_post_tool_use(self):
        self.assertEqual(
            post_tool_use.edited_paths({'edits': [{'path': 'app/lib/main.dart'}, {'path': 'app/lib/main.dart'}]}),
            [(post_tool_use.ROOT / 'app/lib/main.dart').resolve()],
        )
        self.assertEqual(
            post_tool_use.edited_paths({'edits': json.dumps([{'path': 'docs/testing.md'}])}),
            [(post_tool_use.ROOT / 'docs/testing.md').resolve()],
        )

        # Safe eager apply_edits: pass returns {}, failure returns overwriteResult.
        with mock.patch.object(post_tool_use, 'run_fast_checks', return_value=[]) as run_mock:
            self.assertEqual(
                post_tool_use.evaluate({
                    'toolCall': {
                        'name': 'mcp_agy-fast_fast_apply_edits',
                        'args': {'edits': [{'path': 'docs/testing.md'}]},
                    },
                }),
                {},
            )
            run_mock.assert_called_once_with([(post_tool_use.ROOT / 'docs/testing.md').resolve()])

        with mock.patch.object(post_tool_use, 'run_fast_checks', return_value=['architecture 检查失败（exit 1）：bad']):
            res = post_tool_use.evaluate({
                'toolCall': {
                    'name': 'call_mcp_tool',
                    'args': {
                        'ServerName': 'agy-fast_fast',
                        'ToolName': 'apply_edits',
                        'Arguments': json.dumps({'edits': [{'path': 'docs/testing.md'}]}),
                    },
                },
            })
            self.assertIn('overwriteResult', res)
            self.assertIn('bad', res['overwriteResult'])

        # dryRun, verify, bestEffort, diff, and non-apply_edits MCP calls must be skipped to preserve tool output.
        skipped_payloads = [
            {'toolCall': {'name': 'mcp_agy-fast_fast_apply_edits', 'args': {'edits': [{'path': 'docs/testing.md'}], 'dryRun': True}}},
            {'toolCall': {'name': 'mcp_agy-fast_fast_apply_edits', 'args': {'edits': [{'path': 'docs/testing.md'}], 'verify': 'make check'}}},
            {'toolCall': {'name': 'mcp_agy-fast_fast_apply_edits', 'args': {'edits': [{'path': 'docs/testing.md'}], 'bestEffort': True}}},
            {'toolCall': {'name': 'mcp_agy-fast_fast_apply_edits', 'args': {'edits': [{'path': 'docs/testing.md'}], 'diff': True}}},
            {'toolCall': {'name': 'call_mcp_tool', 'args': {'ServerName': 'agy-fast_fast', 'ToolName': 'batch_search', 'Arguments': '{}'}}},
        ]
        with mock.patch.object(post_tool_use, 'run_fast_checks') as run_mock:
            for payload in skipped_payloads:
                with self.subTest(payload=payload):
                    self.assertEqual(post_tool_use.evaluate(payload), {})
            run_mock.assert_not_called()


class StopCheckHookTest(unittest.TestCase):
    def test_guards_and_malformed_return_explicit_allow_decision(self):
        guards = [
            {'terminationReason': 'USER_CANCELED', 'continuationActive': False, 'fullyIdle': True},
            {'terminationReason': 'NO_TOOL_CALL', 'continuationActive': True, 'fullyIdle': True},
            {'terminationReason': 'NO_TOOL_CALL', 'error': 'boom', 'fullyIdle': True},
            {'terminationReason': 'NO_TOOL_CALL', 'continuationActive': False, 'fullyIdle': False},
        ]
        with mock.patch.object(stop_check.subprocess, 'run') as run_mock:
            for payload in guards:
                with self.subTest(payload=payload):
                    self.assertEqual(stop_check.evaluate(payload), {'decision': 'allow'})
            run_mock.assert_not_called()

        malformed = _run_hook('hooks/stop_check.py', '{bad')
        self.assertEqual(malformed.returncode, 0)
        self.assertEqual(json.loads(malformed.stdout), {'decision': 'allow'})

    def test_normal_completion_runs_fast_checks_with_tokens_and_repo_checks(self):
        normal = {
            'terminationReason': 'NO_TOOL_CALL',
            'continuationActive': False,
            'error': '',
            'fullyIdle': True,
        }
        ok_git = subprocess.CompletedProcess(['git'], 0, stdout='', stderr='')
        with (
            mock.patch.object(stop_check.subprocess, 'run', return_value=ok_git),
            mock.patch.object(stop_check, 'run_fast_checks', return_value=[]) as fast_mock,
            mock.patch.object(stop_check, 'run_repo_checks', return_value=['repository 检查失败：bad doc']) as repo_mock,
        ):
            res = stop_check.evaluate(normal)
            fast_mock.assert_called_once_with([], include_tokens=True)
            repo_mock.assert_called_once_with(stop_check.ROOT)
            self.assertEqual(res['decision'], 'continue')
            self.assertIn('bad doc', res['reason'])

        with (
            mock.patch.object(stop_check.subprocess, 'run', return_value=ok_git),
            mock.patch.object(stop_check, 'run_fast_checks', return_value=[]),
            mock.patch.object(stop_check, 'run_repo_checks', return_value=[]),
        ):
            self.assertEqual(stop_check.evaluate(normal), {'decision': 'allow'})

        # When tools/check_arch.py is among changed files, run_fast_checks runs full check_arch.py,
        # so stop_check skips duplicate check_inventory / check_docs calls.
        arch_modified = subprocess.CompletedProcess(['git'], 0, stdout=' M tools/check_arch.py\0', stderr='')
        with (
            mock.patch.object(stop_check.subprocess, 'run', return_value=arch_modified),
            mock.patch.object(stop_check, 'run_fast_checks', return_value=[]),
            mock.patch.object(stop_check.check_arch, 'check_inventory') as inv_mock,
            mock.patch.object(stop_check.check_arch, 'check_docs') as docs_mock,
            mock.patch.object(stop_check.check_arch, 'check_sensitive_files', return_value=[]) as sens_mock,
        ):
            self.assertEqual(stop_check.evaluate(normal), {'decision': 'allow'})
            inv_mock.assert_not_called()
            docs_mock.assert_not_called()
            self.assertTrue(sens_mock.called)


if __name__ == '__main__':
    unittest.main()
