#!/usr/bin/env python3
"""Self-tests for tools/check_arch.py and .agents/hooks/*."""
import contextlib
import io
import json
import shlex
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
for _path in (ROOT / 'tools', ROOT / '.agents' / 'hooks'):
    _text = str(_path)
    if _text not in sys.path:
        sys.path.insert(0, _text)

import check_arch  # noqa: E402
import post_tool_use  # noqa: E402
import pre_tool_use  # noqa: E402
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


class CheckArchTest(unittest.TestCase):
    def test_page_dart_io_rejected_and_comment_allowed(self):
        raw = "import 'package:flutter/material.dart';\nimport 'dart:io';\n"
        problems = check_arch.check_source('app/lib/pages/sample.dart', raw)
        self.assertEqual(problems, ['app/lib/pages/sample.dart:2: 页面不得直接使用 dart:io'])

        commented = "// import 'dart:io';\n/*\nimport 'dart:io';\n*/\n"
        self.assertEqual(check_arch.check_source('app/lib/pages/sample.dart', commented), [])

    def test_page_platform_channel_import_rules(self):
        src = "import '../platform/platform_channel.dart';\n"
        self.assertEqual(check_arch.check_source('app/lib/pages/app_shell.dart', src), [])

        unregistered = check_arch.check_source('app/lib/pages/new_page.dart', src)
        self.assertEqual(
            unregistered,
            ['app/lib/pages/new_page.dart:1: 新增平台端口消费者须先审查归属层'],
        )

        nested = check_arch.check_source('app/lib/pages/sub/app_shell.dart', src)
        self.assertEqual(
            nested,
            ['app/lib/pages/sub/app_shell.dart:1: 平台端口导入仅允许已登记的顶层页面'],
        )

    def test_page_direct_channel_rejected_and_masked(self):
        raw = (
            "const a = 'MethodChannel';\n"
            'const b = """EventChannel""";\n'
            "// MethodChannel('ignored')\n"
            "/* EventChannel('ignored') */\n"
            "final ch = MethodChannel('keelune');\n"
            "final ev = EventChannel('keelune/events');\n"
        )
        problems = check_arch.check_source('app/lib/pages/sample.dart', raw)
        self.assertEqual(
            problems,
            [
                'app/lib/pages/sample.dart:5: 页面不得直接声明或使用原生通道',
                'app/lib/pages/sample.dart:6: 页面不得直接声明或使用原生通道',
            ],
        )

    def test_rust_core_unsafe_and_target_cfg(self):
        clean = (
            '// unsafe #[cfg(target_os = "macos")]\n'
            '/* unsafe #[cfg_attr(target_arch = "aarch64", allow(dead_code))] */\n'
            'const A: &str = "unsafe #[cfg(target_os = \\"macos\\")]";\n'
            'const B: &str = r#"unsafe #[cfg(target_arch = "x86_64")]"#;\n'
            '#[cfg(test)]\n'
            'mod tests {}\n'
        )
        self.assertEqual(check_arch.check_source('crates/keelune_core/src/lib.rs', clean), [])

        bad = (
            'pub fn f() {\n'
            '    unsafe {}\n'
            '}\n'
            '#[cfg(target_os = "macos")]\n'
            'fn mac() {}\n'
            '#[cfg_attr(target_arch = "aarch64", allow(dead_code))]\n'
            'fn arm() {}\n'
        )
        problems = check_arch.check_source('crates/keelune_core/src/lib.rs', bad)
        self.assertEqual(
            problems,
            [
                'crates/keelune_core/src/lib.rs:2: Rust Core 不得包含 unsafe',
                'crates/keelune_core/src/lib.rs:4: Rust Core 不得按平台或架构拆分业务',
                'crates/keelune_core/src/lib.rs:6: Rust Core 不得按平台或架构拆分业务',
            ],
        )

    def test_rust_core_cargo_toml_reverse_dep(self):
        ok_toml = '[dependencies]\nkeelune_platform = { path = "../keelune_platform" }\n'
        self.assertEqual(check_arch.check_source('crates/keelune_core/Cargo.toml', ok_toml), [])

        bad_toml = (
            '[dependencies]\n'
            'keelune_facade = { path = "../keelune_facade" }\n'
            'flutter_rust_bridge = "2"\n'
        )
        problems = check_arch.check_source('crates/keelune_core/Cargo.toml', bad_toml)
        self.assertEqual(
            problems,
            [
                'crates/keelune_core/Cargo.toml:2: Rust Core 不得反向依赖 UI 门面或 FRB',
                'crates/keelune_core/Cargo.toml:3: Rust Core 不得反向依赖 UI 门面或 FRB',
            ],
        )

    def test_check_inventory_synthetic_and_repo(self):
        with tempfile.TemporaryDirectory() as td:
            tmp = Path(td).resolve()
            _write(
                tmp,
                'crates/keelune_platform/src/lib.rs',
                'pub const CAPABILITIES: &[&str] = &["readFile", "openURL"];\n',
            )
            _write(tmp, 'crates/keelune_platform/tests/contract.rs', 'const EXTRA: &str = "extraCap";\n')
            _write(tmp, 'docs/architecture.md', 'Capabilities: readFile, openURL\n')
            _write(
                tmp,
                'app/lib/platform/platform_channel.dart',
                (
                    "// _methods.invokeMethod('ignoredMethod');\n"
                    "await _methods.invokeMethod<void>('readFile');\n"
                    "await _methods.invokeMapMethod<String, Object?>('openURL');\n"
                    "await _methods.invokeListMethod<String>('extraCap');\n"
                ),
            )
            self.assertEqual(check_arch.check_inventory(tmp), [])

            _write(tmp, 'docs/architecture.md', 'Capabilities: readFile\n')
            self.assertEqual(
                check_arch.check_inventory(tmp),
                ['docs/architecture.md:1: 原子能力 openURL 未登记'],
            )

            _write(tmp, 'docs/architecture.md', 'Capabilities: readFile, openURL\n')
            _write(
                tmp,
                'app/lib/platform/platform_channel.dart',
                (
                    "await _methods.invokeMethod<void>('readFile');\n"
                    "await _methods.invokeMapMethod<String, Object?>('missingMap');\n"
                    "await _methods.invokeListMethod<String>('missingList');\n"
                ),
            )
            self.assertEqual(
                check_arch.check_inventory(tmp),
                [
                    'app/lib/platform/platform_channel.dart:2: 通道方法 missingMap 未登记',
                    'app/lib/platform/platform_channel.dart:3: 通道方法 missingList 未登记',
                ],
            )

            _write(tmp, 'crates/keelune_platform/src/lib.rs', 'pub const OTHER: &[&str] = &[];\n')
            self.assertEqual(
                check_arch.check_inventory(tmp),
                ['crates/keelune_platform/src/lib.rs:1: 找不到 CAPABILITIES 清单'],
            )

        self.assertEqual(check_arch.check_inventory(ROOT), [])
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = check_arch.main([])
        self.assertEqual(code, 0)
        self.assertEqual(out.getvalue(), '')

    def test_main_rejects_missing_or_outside_file(self):
        for arg in ('nonexistent_arch_target.dart', '/tmp/outside_keelune_arch.dart'):
            out = io.StringIO()
            with contextlib.redirect_stdout(out):
                code = check_arch.main([arg])
            self.assertEqual(code, 1)
            self.assertIn('找不到仓库内待检查文件', out.getvalue())


class HooksConfigTest(unittest.TestCase):
    def test_hooks_json_enabled_and_scripts_exist(self):
        config = json.loads((ROOT / '.agents' / 'hooks.json').read_text(encoding='utf-8'))

        safety = config['keelune-safety']
        self.assertTrue(safety.get('enabled', True))
        pre_cmds = [h['command'] for g in safety['PreToolUse'] for h in g['hooks']]
        self.assertTrue(any('hooks/pre_tool_use.py' in c for c in pre_cmds))

        fast = config['keelune-fast-checks']
        self.assertTrue(fast.get('enabled', True))
        post_cmds = [h['command'] for g in fast['PostToolUse'] for h in g['hooks']]
        stop_cmds = [h['command'] for h in fast['Stop']]
        self.assertTrue(any('hooks/post_tool_use.py' in c for c in post_cmds))
        self.assertTrue(any('hooks/stop_check.py' in c for c in stop_cmds))

        for cmd in (*pre_cmds, *post_cmds, *stop_cmds):
            script_tokens = [t for t in shlex.split(cmd) if t.startswith('hooks/') and t.endswith('.py')]
            self.assertTrue(script_tokens, f'missing script token in {cmd}')
            for rel in script_tokens:
                self.assertTrue((ROOT / '.agents' / rel).is_file(), f'missing {rel}')


class PreToolUseHookTest(unittest.TestCase):
    def _eval(self, name, args, cwd=None):
        return pre_tool_use.evaluate({
            'cwd': str(cwd or ROOT),
            'toolCall': {'name': name, 'args': args},
        })

    def test_public_decision_alias(self):
        self.assertIs(pre_tool_use.decision, pre_tool_use.evaluate)

    def test_blocks_sensitive_vault_or_key_outside_repo(self):
        cases = [
            ('read_file', {'Path': '/tmp/real.kdbx'}),
            ('read_file', {'Path': '~/secret.keyx'}),
            ('read_file', {'Path': '../outside.KDBX'}),
            ('mcp_agy-fast_fast_read_slices', {'symbols': ['/tmp/real.kdbx::sym']}),
            ('mcp_agy-fast_fast_read_slices', {'lineRanges': ['/tmp/real.kdbx:1-5']}),
            ('mcp_agy-fast_fast_read_slices', {'outlines': ['/tmp/real.kdbx']}),
            (
                'mcp_agy-fast_fast_batch_search',
                {'cwd': '/tmp', 'queries': [{'type': 'text', 'path': 'vault.kdbx', 'pattern': 'x'}]},
            ),
            ('run_command', {'CommandLine': 'cat /tmp/real.kdbx'}),
            ('run_command', {'CommandLine': 'tool --input=/tmp/real.kdbx'}),
            ('run_command', {'CommandLine': 'cd /tmp && ls real.kdbx'}),
            ('mcp_agy-fast_fast_apply_edits', {'edits': [], 'verify': 'cat /tmp/real.kdbx'}),
            (
                'mcp_agy-fast_fast_run_checks',
                {'commands': [{'cwd': '/tmp', 'command': 'cat secret.keyx'}]},
            ),
        ]
        for tool_name, args in cases:
            with self.subTest(tool=tool_name, args=args):
                res = self._eval(tool_name, args)
                self.assertEqual(res['decision'], 'deny')

    def test_allows_repo_vault_and_code_payload_mentions(self):
        self.assertEqual(
            self._eval('read_file', {'Path': 'test-vaults/01-ReadWrite-KDBX-4.0.kdbx'}),
            {'decision': 'allow'},
        )
        self.assertEqual(
            self._eval('run_command', {'CommandLine': 'ls test-vaults/01-ReadWrite-KDBX-4.0.kdbx'}),
            {'decision': 'allow'},
        )
        self.assertEqual(
            self._eval(
                'write_file',
                {'Path': 'tools/sample.py', 'Content': 'x = "/tmp/real.kdbx"\ny = "sudo rm -rf app"\n'},
            ),
            {'decision': 'allow'},
        )
        self.assertEqual(
            self._eval(
                'edit_file',
                {
                    'Path': 'tools/sample.py',
                    'Target': 'old',
                    'Replacement': 'path = "/tmp/real.kdbx"; cmd = "sudo rm"',
                },
            ),
            {'decision': 'allow'},
        )
        self.assertEqual(
            self._eval(
                'mcp_agy-fast_fast_apply_edits',
                {'edits': [{'path': 'tools/sample.py', 'create': '/tmp/real.kdbx sudo rm'}]},
            ),
            {'decision': 'allow'},
        )

    def test_blocks_adding_rust_ignore_and_allows_non_increase(self):
        self.assertEqual(
            self._eval(
                'edit_file',
                {
                    'Path': 'crates/keelune_core/src/lib.rs',
                    'Target': '#[test]\nfn a() {}',
                    'Replacement': '#[test]\n#[ignore]\nfn a() {}',
                },
            )['decision'],
            'deny',
        )
        self.assertEqual(
            self._eval(
                'edit_file',
                {
                    'Path': 'crates/keelune_core/src/lib.rs',
                    'Edits': [{'Target': 'fn a() {}', 'Replacement': '#[ignore = "flaky"]\nfn a() {}'}],
                },
            )['decision'],
            'deny',
        )
        self.assertEqual(
            self._eval(
                'edit_file',
                {
                    'Path': 'crates/keelune_core/src/lib.rs',
                    'Target': '#[ignore]\nfn a() {}',
                    'Replacement': '#[ignore]\nfn b() {}',
                },
            ),
            {'decision': 'allow'},
        )
        self.assertEqual(
            self._eval(
                'edit_file',
                {
                    'Path': 'crates/keelune_core/src/lib.rs',
                    'Target': '#[ignore]\nfn a() {}',
                    'Replacement': 'fn a() {}',
                },
            ),
            {'decision': 'allow'},
        )
        self.assertEqual(
            self._eval(
                'mcp_agy-fast_fast_apply_edits',
                {
                    'edits': [
                        {
                            'path': 'crates/keelune_core/src/lib.rs',
                            'hunks': [{'target': 'fn a() {}', 'replacement': '#[ignore]\nfn a() {}'}],
                        }
                    ]
                },
            )['decision'],
            'deny',
        )
        self.assertEqual(
            self._eval(
                'mcp_agy-fast_fast_apply_edits',
                {'edits': [{'path': 'crates/keelune_core/src/new.rs', 'create': '#[ignore]\nfn a() {}'}]},
            )['decision'],
            'deny',
        )
        for non_rs in ('tools/test_example.py', 'docs/notes.md'):
            self.assertEqual(
                self._eval('write_file', {'Path': non_rs, 'Content': '#[ignore]\n'}),
                {'decision': 'allow'},
            )

        with tempfile.TemporaryDirectory() as td:
            tmp = Path(td).resolve()
            _write(tmp, 'crates/keelune_core/src/existing.rs', '#[test]\n#[ignore]\nfn old() {}\n')
            with mock.patch.object(pre_tool_use, 'ROOT', tmp):
                self.assertEqual(
                    self._eval(
                        'write_file',
                        {'Path': 'crates/keelune_core/src/brand_new.rs', 'Content': '#[ignore]\nfn a() {}\n'},
                        cwd=tmp,
                    )['decision'],
                    'deny',
                )
                self.assertEqual(
                    self._eval(
                        'write_file',
                        {'Path': 'crates/keelune_core/src/existing.rs', 'Content': '#[test]\n#[ignore]\nfn kept() {}\n'},
                        cwd=tmp,
                    ),
                    {'decision': 'allow'},
                )
                self.assertEqual(
                    self._eval(
                        'write_file',
                        {
                            'Path': 'crates/keelune_core/src/existing.rs',
                            'Content': '#[ignore]\nfn a() {}\n#[ignore]\nfn b() {}\n',
                        },
                        cwd=tmp,
                    )['decision'],
                    'deny',
                )
                self.assertEqual(
                    self._eval(
                        'write_file',
                        {
                            'Path': 'crates/keelune_core/src/existing.rs',
                            'Content': '#[ignore]\nfn appended() {}\n',
                            'Append': True,
                        },
                        cwd=tmp,
                    )['decision'],
                    'deny',
                )

    def test_force_ask_for_risky_commands_and_applications_writes(self):
        risky_commands = [
            'sudo ls',
            'defaults write com.example.app Key 1',
            'defaults delete com.example.app Key',
            'defaults import com.example.app /tmp/a.plist',
            'networksetup -setdnsservers Wi-Fi 1.1.1.1',
            'security add-generic-password -a u -s s -w p',
            'security authorizationdb write system.privilege.admin allow',
            'security list-keychains -s login.keychain',
            'flutter run -d macos',
            'fenv exec flutter install',
            'make test-ui',
            'make uninstall-macos',
            'install -m 755 a b',
            'uninstall foo',
            'open -a Safari',
            'open Keelune.app',
            'git rm app/lib/main.dart',
            'rm crates/keelune_core/src/lib.rs',
            'cd app && rm lib/main.dart',
            'git reset --hard HEAD~1',
            'git push --force origin main',
            'git push -f origin main',
            'git push --force-with-lease origin main',
            'git clean -fd',
            'git clean --force',
            'git checkout -- .',
            'cp -R Foo.app /Applications/Foo.app',
            'echo hi > /Applications/test.txt',
        ]
        for cmd in risky_commands:
            with self.subTest(cmd=cmd):
                res = self._eval('run_command', {'CommandLine': cmd})
                self.assertEqual(res['decision'], 'force_ask')
                self.assertTrue(res.get('reason'))

        for tool_name, args in (
            ('write_file', {'Path': '/Applications/Test.txt', 'Content': 'hi'}),
            ('edit_file', {'Path': '/Applications/Test.txt', 'Target': 'a', 'Replacement': 'b'}),
        ):
            with self.subTest(tool=tool_name):
                res = self._eval(tool_name, args)
                self.assertEqual(res['decision'], 'force_ask')

    def test_allows_safe_commands_and_unclosed_quotes(self):
        safe_commands = [
            'defaults read com.apple.finder',
            'networksetup -listallnetworkservices',
            'security find-identity -v',
            'fenv exec flutter test',
            'make check',
            'open README.md',
            'git status',
            'git push origin main',
            'git clean -n',
            'git rm docs/foo.md',
            'rm target/tmp.txt',
            'ls /Applications',
            'echo "unclosed quote',
        ]
        for cmd in safe_commands:
            with self.subTest(cmd=cmd):
                self.assertEqual(self._eval('run_command', {'CommandLine': cmd}), {'decision': 'allow'})

        self.assertEqual(
            self._eval('read_file', {'Path': '/Applications/Test.txt'}),
            {'decision': 'allow'},
        )

    def test_deny_overrides_force_ask(self):
        self.assertEqual(
            self._eval('run_command', {'CommandLine': 'sudo cat /tmp/real.kdbx'})['decision'],
            'deny',
        )
        self.assertEqual(
            self._eval(
                'write_file',
                {'Path': '/Applications/foo.rs', 'Content': '#[ignore]\nfn x() {}\n'},
            )['decision'],
            'deny',
        )

    def test_subprocess_protocol_valid_and_malformed(self):
        valid = _run_hook(
            'hooks/pre_tool_use.py',
            json.dumps({
                'cwd': str(ROOT),
                'toolCall': {'name': 'run_command', 'args': {'CommandLine': 'sudo ls'}},
            }),
        )
        self.assertEqual(valid.returncode, 0)
        self.assertEqual(json.loads(valid.stdout)['decision'], 'force_ask')

        malformed = _run_hook('hooks/pre_tool_use.py', '{not-json')
        self.assertEqual(malformed.returncode, 0)
        self.assertEqual(json.loads(malformed.stdout), {'decision': 'allow'})


class PostToolUseHookTest(unittest.TestCase):
    def test_edited_paths_extracts_only_destinations(self):
        with tempfile.TemporaryDirectory() as td:
            tmp = Path(td).resolve()
            with mock.patch.object(post_tool_use, 'ROOT', tmp):
                self.assertEqual(post_tool_use.edited_paths('not-a-dict', tmp), [])
                single = post_tool_use.edited_paths(
                    {
                        'Path': 'app/lib/pages/a.dart',
                        'Content': 'crates/keelune_core/src/lib.rs',
                        'Replacement': 'design/tokens.json',
                    },
                    tmp,
                )
                self.assertEqual(single, [tmp / 'app/lib/pages/a.dart'])

                batch = post_tool_use.edited_paths(
                    {
                        'cwd': 'app',
                        'edits': [
                            {'path': 'lib/pages/a.dart', 'create': 'design/tokens.json'},
                            {'path': '../crates/keelune_core/src/lib.rs', 'hunks': []},
                        ],
                    },
                    tmp,
                )
                self.assertEqual(
                    batch,
                    [tmp / 'app/lib/pages/a.dart', tmp / 'crates/keelune_core/src/lib.rs'],
                )

    def test_applicable_checks_routing_and_filtering(self):
        with tempfile.TemporaryDirectory() as td:
            tmp = Path(td).resolve()
            tokens = _write(tmp, 'design/tokens.json', '{}')
            page = _write(tmp, 'app/lib/pages/foo.dart', '')
            ui = _write(tmp, 'app/lib/ui/btn.dart', '')
            gen_g = _write(tmp, 'app/lib/theme/tokens.g.dart', '')
            gen_freezed = _write(tmp, 'app/lib/ui/a.freezed.dart', '')
            gen_rust = _write(tmp, 'app/lib/src/rust/api.dart', '')
            gen_frb = _write(tmp, 'app/lib/src/frb_generated.dart', '')
            arch_tool = _write(tmp, 'tools/check_arch.py', '')
            arch_doc = _write(tmp, 'docs/architecture.md', '')
            contract = _write(tmp, 'crates/keelune_platform/tests/contract.rs', '')
            readme = _write(tmp, 'README.md', '')
            outside = _write(tmp.parent, f'{tmp.name}_outside.dart', '')
            try:
                with mock.patch.object(post_tool_use, 'ROOT', tmp):
                    self.assertEqual(
                        [label for label, _ in post_tool_use.applicable_checks([tokens], include_tokens=True)],
                        ['tokens'],
                    )
                    self.assertEqual(post_tool_use.applicable_checks([tokens], include_tokens=False), [])

                    page_checks = dict(post_tool_use.applicable_checks([page]))
                    self.assertEqual(set(page_checks), {'ui', 'architecture'})
                    self.assertIn('app/lib/pages/foo.dart', page_checks['ui'])
                    self.assertIn('app/lib/pages/foo.dart', page_checks['architecture'])

                    ui_checks = dict(post_tool_use.applicable_checks([ui]))
                    self.assertEqual(set(ui_checks), {'ui'})

                    self.assertEqual(
                        post_tool_use.applicable_checks([gen_g, gen_freezed, gen_rust, gen_frb, readme, outside]),
                        [],
                    )

                    tool_checks = dict(post_tool_use.applicable_checks([arch_tool]))
                    self.assertEqual(
                        tool_checks,
                        {'architecture': [sys.executable, '-B', 'tools/check_arch.py']},
                    )

                    doc_checks = dict(post_tool_use.applicable_checks([arch_doc, contract]))
                    self.assertEqual(
                        doc_checks['architecture'],
                        [
                            sys.executable,
                            '-B',
                            'tools/check_arch.py',
                            'crates/keelune_platform/tests/contract.rs',
                            'docs/architecture.md',
                        ],
                    )
            finally:
                outside.unlink(missing_ok=True)

    def test_run_fast_checks_handles_exit_timeout_and_oserror(self):
        fake_checks = [('ui', ['cmd'])]
        with mock.patch.object(post_tool_use, 'applicable_checks', return_value=fake_checks):
            with mock.patch.object(
                post_tool_use.subprocess,
                'run',
                return_value=subprocess.CompletedProcess(['cmd'], 1, stdout='bad ui\n', stderr=''),
            ):
                failures = post_tool_use.run_fast_checks([])
                self.assertEqual(len(failures), 1)
                self.assertIn('exit 1', failures[0])
                self.assertIn('bad ui', failures[0])

            with mock.patch.object(
                post_tool_use.subprocess,
                'run',
                side_effect=subprocess.TimeoutExpired(['cmd'], 3),
            ):
                failures = post_tool_use.run_fast_checks([])
                self.assertEqual(len(failures), 1)
                self.assertIn('超过', failures[0])

            with mock.patch.object(
                post_tool_use.subprocess,
                'run',
                side_effect=OSError('missing'),
            ):
                failures = post_tool_use.run_fast_checks([])
                self.assertEqual(len(failures), 1)
                self.assertIn('OSError', failures[0])

    def test_evaluate_skip_pass_and_failure_truncation(self):
        self.assertEqual(
            post_tool_use.evaluate({'error': 'failed', 'toolCall': {'name': 'edit_file', 'args': {}}}),
            {},
        )
        for non_edit in ('read_file', 'run_command'):
            self.assertEqual(
                post_tool_use.evaluate({'toolCall': {'name': non_edit, 'args': {}}}),
                {},
            )

        with mock.patch.object(post_tool_use, 'run_fast_checks', return_value=[]):
            self.assertEqual(
                post_tool_use.evaluate({'toolCall': {'name': 'edit_file', 'args': {'Path': 'a.dart'}}}),
                {},
            )

        long_msg = 'x' * 2500
        with mock.patch.object(post_tool_use, 'run_fast_checks', return_value=[long_msg]):
            res = post_tool_use.evaluate({'toolCall': {'name': 'edit_file', 'args': {'Path': 'a.dart'}}})
            prefix = '工具已执行。后置检查失败。原工具结果未由 Hook 输入提供。\n'
            self.assertTrue(res['overwriteResult'].startswith(prefix))
            self.assertEqual(len(res['overwriteResult']), len(prefix) + 1900)

    def test_subprocess_protocol_malformed_and_non_edit(self):
        malformed = _run_hook('hooks/post_tool_use.py', '{bad')
        self.assertEqual(malformed.returncode, 0)
        self.assertEqual(json.loads(malformed.stdout), {})

        non_edit = _run_hook(
            'hooks/post_tool_use.py',
            json.dumps({'toolCall': {'name': 'read_file', 'args': {'Path': 'README.md'}}}),
        )
        self.assertEqual(non_edit.returncode, 0)
        self.assertEqual(json.loads(non_edit.stdout), {})


class StopCheckHookTest(unittest.TestCase):
    def test_changed_paths_parses_porcelain_z_including_renames_and_copies(self):
        with tempfile.TemporaryDirectory() as td:
            tmp = Path(td).resolve()
            mod = _write(tmp, 'app/lib/pages/a.dart', '')
            untracked = _write(tmp, 'crates/keelune_core/src/b.rs', '')
            ren_dst = _write(tmp, 'app/lib/pages/new_name.dart', '')
            _write(tmp, 'app/lib/pages/old_name.dart', '')
            copy_dst = _write(tmp, 'app/lib/pages/copied.dart', '')
            _write(tmp, 'app/lib/pages/orig.dart', '')

            status = (
                ' M app/lib/pages/a.dart\0'
                '?? crates/keelune_core/src/b.rs\0'
                ' D app/lib/pages/deleted.dart\0'
                'R  app/lib/pages/new_name.dart\0app/lib/pages/old_name.dart\0'
                'C  app/lib/pages/copied.dart\0app/lib/pages/orig.dart\0'
            )
            with mock.patch.object(stop_check, 'ROOT', tmp):
                paths = stop_check.changed_paths(status)
            self.assertEqual(paths, [mod, untracked, ren_dst, copy_dst])

    def test_evaluate_anti_loop_and_skip_guards(self):
        guards = [
            {'terminationReason': 'USER_CANCELED', 'continuationActive': False, 'fullyIdle': True},
            {'terminationReason': 'NO_TOOL_CALL', 'continuationActive': True, 'fullyIdle': True},
            {'terminationReason': 'NO_TOOL_CALL', 'error': 'boom', 'fullyIdle': True},
            {'terminationReason': 'NO_TOOL_CALL', 'continuationActive': False, 'fullyIdle': False},
        ]
        with mock.patch.object(stop_check.subprocess, 'run') as run_mock:
            for payload in guards:
                with self.subTest(payload=payload):
                    self.assertEqual(stop_check.evaluate(payload), {})
            run_mock.assert_not_called()

    def test_evaluate_normal_completion_paths(self):
        normal = {
            'terminationReason': 'NO_TOOL_CALL',
            'continuationActive': False,
            'error': '',
            'fullyIdle': True,
        }
        for side_effect, ret in (
            (None, subprocess.CompletedProcess(['git'], 1, stdout='', stderr='err')),
            (subprocess.TimeoutExpired(['git'], 2), None),
            (OSError('no git'), None),
        ):
            with mock.patch.object(
                stop_check.subprocess, 'run', side_effect=side_effect, return_value=ret
            ):
                res = stop_check.evaluate(normal)
                self.assertEqual(res['decision'], 'continue')
                self.assertIn('无法获取改动文件', res['reason'])

        ok_git = subprocess.CompletedProcess(['git'], 0, stdout='', stderr='')
        with (
            mock.patch.object(stop_check.subprocess, 'run', return_value=ok_git),
            mock.patch.object(stop_check, 'run_fast_checks', return_value=['ui failed']) as checks_mock,
        ):
            res = stop_check.evaluate(normal)
            checks_mock.assert_called_once_with([], include_tokens=False)
            self.assertEqual(res['decision'], 'continue')
            self.assertIn('ui failed', res['reason'])

        with (
            mock.patch.object(stop_check.subprocess, 'run', return_value=ok_git),
            mock.patch.object(stop_check, 'run_fast_checks', return_value=[]) as checks_mock,
        ):
            self.assertEqual(stop_check.evaluate(normal), {})
            checks_mock.assert_called_once_with([], include_tokens=False)

    def test_subprocess_protocol_malformed_and_continuation_active(self):
        malformed = _run_hook('hooks/stop_check.py', '{bad')
        self.assertEqual(malformed.returncode, 0)
        self.assertEqual(json.loads(malformed.stdout), {})

        continued = _run_hook(
            'hooks/stop_check.py',
            json.dumps({
                'terminationReason': 'NO_TOOL_CALL',
                'continuationActive': True,
                'fullyIdle': True,
            }),
        )
        self.assertEqual(continued.returncode, 0)
        self.assertEqual(json.loads(continued.stdout), {})


if __name__ == '__main__':
    unittest.main()
