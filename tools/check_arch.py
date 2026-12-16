#!/usr/bin/env python3
"""Mechanical First Principle, test-hygiene, secret-tracking, and doc integrity checks.
Usage: python3 -B tools/check_arch.py [repo-relative files ...]
The Rust contract tests remain authoritative for cross-platform dispatch parity.
"""
import json
import re
import subprocess
import sys
import urllib.parse
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PAGE_PORTS = frozenset({
    'app_settings.dart',
    'app_shell.dart',
    'native_menu.dart',
    'workspace_attachment_preview.dart',
})
ANDROID_FILL_PORTS = frozenset({
    'app_settings.dart',
    'app_settings_sections.dart',
    'autofill_picker.dart',
    'autofill_settings.dart',
})
UI_CHANNEL_METHODS = frozenset({
    'openWindow',
    'closeWindow',
    'stateChanged',
    'windowInsets',
    'startWindowDrag',
    'performTitlebarDoubleClick',
    'performWindowControl',
    'setSecureInputActive',
    'setMenuItems',
    'setWindowPresentation',
    'promptWindowClose',
    'hideSecondaryWindow',
    'restoreSecondaryWindows',
    'closeSecondaryWindows',
    'completeTermination',
})
ANDROID_FILL_METHODS = frozenset({
    'getSystemFillStatus',
    'openSystemFillSettings',
    'getPendingFillRequest',
    'completeFill',
    'cancelFill',
})

DART_TEXT = (
    r"r'''[\s\S]*?'''|r\"\"\"[\s\S]*?\"\"\"|r'[^'\n]*'|r\"[^\"\n]*\"|"
    r"'''(?:\\.|(?!''').)*'''|\"\"\"(?:\\.|(?!\"\"\").)*\"\"\"|'(?:\\.|[^'\\])*'|\"(?:\\.|[^\"\\])*\""
)
RUST_TEXT = r'r(?P<hashes>\#*)".*?"(?P=hashes)|"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])\''
JS_TEXT = r"`(?:\\.|[^`\\])*`|'(?:\\.|[^'\\])*'|\"(?:\\.|[^\"\\])*\""
CPP_TEXT = (
    r'R"(?P<cpp_delim>[^ ()\\\t\r\n]{0,16})\([\s\S]*?\)(?P=cpp_delim)"'
    r'|"(?:\\.|[^"\\\n])*"'
    r"|(?<![0-9a-fA-F_])'(?:\\.|[^'\\\n])+'"
)
COMMENTS = r'//[^\n]*|/\*.*?\*/'
_MASK_DART = re.compile(DART_TEXT + '|' + COMMENTS, re.S)
_MASK_RUST = re.compile(RUST_TEXT + '|' + COMMENTS, re.S)
_MASK_JS = re.compile(JS_TEXT + '|' + COMMENTS, re.S)
_MASK_CPP = re.compile(CPP_TEXT + '|' + COMMENTS, re.S)
_TOML_COMMENT = re.compile(
    r"'''(?:\\.|(?!''').)*'''|\"\"\"(?:\\.|(?!\"\"\").)*\"\"\"|'[^'\n]*'|\"(?:\\.|[^\"\\\n])*\"|#[^\n]*",
    re.S,
)
IMPORT = re.compile(r'''\b(?:import|export)\s+['"]([^'"]+)['"]''')
CHANNEL_CALL = re.compile(
    r'''\binvoke(?:Map|List)?Method\s*(?:<[^;()]*>)?\s*\(\s*['"]([^'"]+)['"]''',
)
RUST_IGNORE = re.compile(r'#\s*\[\s*(?:ignore\b|cfg_attr\s*\([^\]]*\bignore\b)')
DART_SKIP = re.compile(r'\bskip\s*:')
DART_INTEGRATION_SKIP = re.compile(
    r'\bskip\s*:(?!\s*!Platform\.is(?:Android|MacOS|IOS|Windows|Linux)\b)',
)
SWIFT_SKIP = re.compile(r'\bXCTSkip(?:If|Unless)?\b')
KOTLIN_SKIP = re.compile(r'@\s*(?:org\.junit\.(?:jupiter\.api\.)?)?(?:Ignore|Disabled)\b')
JS_SKIP = re.compile(r'\b(?:test|it|describe)\s*\.\s*skip\b|[{(,]\s*skip\s*:\s*true\b')
CPP_SKIP = re.compile(r'\bGTEST_SKIP\b')
ARCH_PATHS = (
    'app/lib/main.dart',
    'app/lib/host/',
    'app/lib/pages/',
    'app/lib/ui/',
    'app/lib/platform/',
    'app/lib/theme/',
    'app/test/',
    'app/integration_test/',
    'crates/',
    'tests/interop/',
    'app/macos/',
    'app/android/app/src/main/kotlin/',
    'app/android/app/src/test/',
    'app/windows/runner/',
    'app/windows/tests/',
    'extensions/chrome/',
    'extensions/chrome/crypto/wasm/',
)
FORBIDDEN_SECRET_SUFFIXES = frozenset({
    '.p12', '.pfx', '.jks', '.keystore', '.pem', '.mobileprovision',
})
FORBIDDEN_VAULT_SUFFIXES = frozenset({'.kdbx', '.keyx', '.key'})
SENSITIVE_OUTSIDE_SUFFIXES = FORBIDDEN_SECRET_SUFFIXES | FORBIDDEN_VAULT_SUFFIXES
FORBIDDEN_SECRET_NAMES = frozenset({
    'key.properties',
    'LocalSigning.xcconfig',
})
_FORBIDDEN_SECRET_NAMES_LOWER = frozenset(name.lower() for name in FORBIDDEN_SECRET_NAMES)
LOCAL_SECRET_SAMPLES = (
    '.env',
    '.env.local',
    '.signing.env',
    '.signing.env.local',
    'key.properties',
    'LocalSigning.xcconfig',
)
FENCED_CODE = re.compile(
    r'^[ \t]*(`{3,}|~{3,})[^\n]*\n.*?(?:^[ \t]*\1[ \t]*(?=\n|$)|\Z)',
    re.M | re.S,
)
INLINE_CODE = re.compile(r'(`+)(?!`)(.*?)(?<!`)\1(?!`)', re.S)
HTML_COMMENT = re.compile(r'<!--.*?-->', re.S)
MD_LINK = re.compile(r'\[[^\[\]\n]*\]\(([^)\n]+)\)')
URI_SCHEME = re.compile(r'^[a-zA-Z][a-zA-Z0-9+.-]*:')
HTML_DOC_REF = re.compile(r'(?<![A-Za-z0-9_./:-])\.\./(?:[A-Za-z0-9_.-]+/)*[A-Za-z0-9_.-]+\.md(?![A-Za-z0-9_-])')


def _blank_preserving_newlines(value):
    if '\n' not in value:
        return ' ' * len(value)
    return '\n'.join(' ' * len(part) for part in value.split('\n'))


def mask(text, *, rust=False, js=False, cpp=False, strings=True):
    """Keep offsets/newlines; remove comments, optionally string/char literals."""
    pattern = _MASK_RUST if rust else (_MASK_JS if js else (_MASK_CPP if cpp else _MASK_DART))

    def replace(match):
        value = match[0]
        if not strings and not value.startswith(('//', '/*')):
            return value
        return _blank_preserving_newlines(value)

    return pattern.sub(replace, text)


def _mask_toml_comments(raw):
    return _TOML_COMMENT.sub(
        lambda m: _blank_preserving_newlines(m[0]) if m[0].startswith('#') else m[0],
        raw,
    )


def _platform_import_target(name):
    match = re.search(r'(?:^|/)platform/(.+)$', name)
    return match[1] if match else None


def _forbidden_toml_dep_pattern(crates):
    alt = '|'.join(map(re.escape, crates))
    return re.compile(
        rf'^\s*(?:'
        rf'(?:{alt})\s*[=.]'
        rf'|\[[^\]]*\b(?:{alt})\b[^\]]*\]'
        rf'|[^\n]*?(?:\bpackage\s*=\s*[\'"](?:{alt})[\'"]|\bpath\s*=\s*[\'"][^\'"\n]*\b(?:{alt})(?:/|[\'"]))'
        rf')',
        re.M,
    )


_CORE_FORBIDDEN_TOML = _forbidden_toml_dep_pattern(
    ('keeva_facade', 'flutter_rust_bridge', 'ureq', 'rustls'),
)
_PLATFORM_FORBIDDEN_TOML = _forbidden_toml_dep_pattern(
    ('keeva_core', 'keeva_facade', 'flutter_rust_bridge', 'ureq', 'rustls'),
)


def is_local_secret_name(name):
    lower = name.lower()
    if lower == '.env' or (lower.startswith('.env.') and lower != '.env.example'):
        return True
    if lower == '.signing.env' or (lower.startswith('.signing.env.') and lower != '.signing.env.example'):
        return True
    return lower in _FORBIDDEN_SECRET_NAMES_LOWER


def is_forbidden_tracked_secret(rel_posix):
    """Return diagnostic message if rel_posix is a secret or unauthorized vault."""
    name = Path(rel_posix).name
    lower = name.lower()
    suffix = Path(rel_posix).suffix.lower()
    if lower == '.env' or (lower.startswith('.env.') and lower != '.env.example'):
        return '仓库禁止追踪 .env 本机环境变量文件；请移出暂存区并仅保留 .env.example 模板'
    if lower == '.signing.env' or (lower.startswith('.signing.env.') and lower != '.signing.env.example'):
        return '仓库禁止追踪 .signing.env 签名配置文件；请移出暂存区并仅保留 .signing.env.example 模板'
    if lower in _FORBIDDEN_SECRET_NAMES_LOWER:
        return f'仓库禁止追踪本机签名配置 {name}；请将其保存在 gitignore 忽略项或仓库外'
    if suffix in FORBIDDEN_SECRET_SUFFIXES:
        return f'仓库禁止追踪证书或私钥文件（*{suffix}）；请移至仓库外 ~/.signing/ 并从 Git 移除'
    if suffix in FORBIDDEN_VAULT_SUFFIXES and not rel_posix.startswith('test-vaults/'):
        return f'test-vaults/ 外禁止存放或追踪密码库/密钥文件（*{suffix}）；合成测试样本仅限 test-vaults/'
    return None


def test_skip_rule(rel_posix):
    """Return (pattern, mask_kwargs, keywords, message) if rel_posix is subject to zero-skip checks."""
    posix = Path(rel_posix).as_posix()
    suffix = Path(posix).suffix.lower()
    if suffix == '.rs':
        return (
            RUST_IGNORE,
            {'rust': True},
            ('ignore',),
            '禁止使用 #[ignore] 或 #[cfg_attr(..., ignore)] 挂起 Rust 测试；请直接修复或删除失效测试（AGENTS.md）',
        )
    if suffix == '.dart' and (
        posix.startswith(('app/test/', 'test/', 'app/integration_test/', 'integration_test/'))
        or '/test/' in posix
        or '/integration_test/' in posix
    ):
        is_integration = posix.startswith(('app/integration_test/', 'integration_test/')) or '/integration_test/' in posix
        return (
            DART_INTEGRATION_SKIP if is_integration else DART_SKIP,
            {},
            ('skip',),
            '禁止在 Dart 测试中使用 skip: 跳过用例；请直接修复测试或删除退役功能测试',
        )
    if suffix == '.swift':
        return (
            SWIFT_SKIP,
            {},
            ('XCTSkip',),
            '禁止在 Swift 测试中使用 XCTSkip 跳过用例；请使用隔离合成 fixture 直接修复测试',
        )
    if suffix == '.kt' and (
        posix.startswith('app/android/app/src/test/')
        or '/test/' in posix
        or posix.endswith('Test.kt')
    ):
        return (
            KOTLIN_SKIP,
            {},
            ('Ignore', 'Disabled'),
            '禁止在 Kotlin 测试中使用 @Ignore 或 @Disabled 跳过用例；请直接修复合约测试',
        )
    if posix.endswith(('.test.mjs', '.test.js')) or (
        'extensions/chrome/test/' in posix and suffix in {'.mjs', '.js'}
    ):
        return (
            JS_SKIP,
            {'js': True},
            ('skip',),
            '禁止在扩展测试中使用 test.skip / it.skip / describe.skip / { skip: true }；请直接修复或删除失效测试',
        )
    if suffix in {'.cpp', '.cc', '.cxx'} and posix.startswith('app/windows/tests/'):
        return (
            CPP_SKIP,
            {'cpp': True},
            ('GTEST_SKIP',),
            '禁止在 Windows C++ 测试中使用 GTEST_SKIP 跳过用例；请直接修复或删除失效测试',
        )
    return None


def count_test_skips(rel_posix, raw):
    """Count active (uncommented, unquoted) test skip/ignore markers in raw source."""
    rule = test_skip_rule(rel_posix)
    if rule is None:
        return 0
    pattern, mask_kwargs, keywords, _ = rule
    if not any(kw in raw for kw in keywords):
        return 0
    return len(pattern.findall(mask(raw, **mask_kwargs)))


def check_source(relative, raw):
    """Check one source without accessing vaults or parsing decrypted data."""
    problems = []

    def report(pos, message):
        problems.append(f'{relative}:{raw.count(chr(10), 0, pos) + 1}: {message}')

    # 1. Flutter pages boundary
    if relative.startswith('app/lib/pages/') and relative.endswith('.dart'):
        is_top_page = relative == 'app/lib/pages/' + Path(relative).name
        page_name = Path(relative).name
        for match in IMPORT.finditer(mask(raw, strings=False)):
            name = match[1]
            if name == 'dart:io':
                report(match.start(), '页面不得直接使用 dart:io；文件与系统交互统一走 keeva_facade 或已登记的 platform 端口')
            elif name == 'dart:ffi':
                report(match.start(), '页面不得直接使用 dart:ffi；统一通过 app/lib/src/rust/ 的 FRB 门面接口调用 Rust')
            elif name.startswith('package:http/'):
                report(match.start(), '页面不得使用 package:http/；网络传输统一走 keeva_facade 共享 Rust HTTPS 传输层')
            plat = _platform_import_target(name)
            if plat == 'platform_channel.dart':
                if not is_top_page:
                    report(match.start(), '平台端口 platform_channel.dart 仅允许已登记的 app/lib/pages/ 顶层页面导入；请由顶层协调页转发或下沉到 keeva_facade')
                elif page_name not in PAGE_PORTS:
                    report(match.start(), '新增 platform_channel.dart 页面消费者须先审查归属层并登记到 check_arch.py PAGE_PORTS（优先下沉到 keeva_facade）')
            elif plat == 'android_fill_bridge.dart':
                if not is_top_page:
                    report(match.start(), '系统填充端口 android_fill_bridge.dart 仅允许已登记的 app/lib/pages/ 顶层页面导入；请由顶层页面注入控制器或状态')
                elif page_name not in ANDROID_FILL_PORTS:
                    report(match.start(), '新增 android_fill_bridge.dart 页面消费者须先审查归属层并登记到 check_arch.py ANDROID_FILL_PORTS')
            elif plat is not None:
                report(match.start(), '页面禁止导入未登记的 platform/ 文件；仅允许白名单顶层页面导入 platform_channel.dart 或 android_fill_bridge.dart')
        if any(k in raw for k in ('MethodChannel', 'EventChannel', 'BasicMessageChannel', 'HttpClient')):
            masked_dart = mask(raw)
            for match in re.finditer(r'\b(?:MethodChannel|EventChannel|BasicMessageChannel)\b', masked_dart):
                report(match.start(), '页面不得直接声明或使用原生通道（MethodChannel/EventChannel/BasicMessageChannel）；统一通过 app/lib/platform/ 薄代理转发')
            for match in re.finditer(r'\bHttpClient\b', masked_dart):
                report(match.start(), '页面不得直接使用 HttpClient；网络传输统一走 keeva_facade 共享 Rust HTTPS 传输层')

    # 2. Flutter shared UI & remaining non-generated app/lib/ HTTP boundaries
    if relative.startswith('app/lib/ui/') and relative.endswith('.dart'):
        for match in IMPORT.finditer(mask(raw, strings=False)):
            name = match[1]
            if name == 'dart:io':
                report(match.start(), '共享 UI 组件不得使用 dart:io；平台与窗口状态由调用方或 KUi 传入')
            elif name == 'dart:ffi':
                report(match.start(), '共享 UI 组件不得使用 dart:ffi；业务逻辑与 FFI 统一归属 keeva_facade')
            elif name.startswith('package:http/'):
                report(match.start(), '共享 UI 组件不得使用 package:http/；网络传输统一走 keeva_facade 共享 Rust HTTPS 传输层')
            plat = _platform_import_target(name)
            if plat is not None and not (relative == 'app/lib/ui/src/k_chrome.dart' and plat == 'platform_channel.dart'):
                report(match.start(), '共享 UI 组件禁止导入 platform/（仅允许 app/lib/ui/src/k_chrome.dart 导入 platform_channel.dart）；请由外层页面传入回调或状态')
        if any(k in raw for k in ('MethodChannel', 'EventChannel', 'BasicMessageChannel', 'HttpClient')):
            masked_ui = mask(raw)
            for match in re.finditer(r'\b(?:MethodChannel|EventChannel|BasicMessageChannel)\b', masked_ui):
                report(match.start(), '共享 UI 组件不得直接声明或使用原生通道；统一通过外层宿主或 k_chrome.dart 已登记端口交互')
            for match in re.finditer(r'\bHttpClient\b', masked_ui):
                report(match.start(), '共享 UI 组件不得使用 HttpClient；网络传输统一走 keeva_facade 共享 Rust HTTPS 传输层')

    if (
        relative.startswith('app/lib/')
        and relative.endswith('.dart')
        and not relative.startswith(('app/lib/pages/', 'app/lib/ui/', 'app/lib/src/rust/'))
        and not relative.endswith('.g.dart')
    ):
        if 'package:http/' in raw:
            for match in IMPORT.finditer(mask(raw, strings=False)):
                if match[1].startswith('package:http/'):
                    report(match.start(), 'app/lib/ 不得使用 package:http/；网络传输统一走 keeva_facade 共享 Rust HTTPS 传输层')
        if 'HttpClient' in raw:
            for match in re.finditer(r'\bHttpClient\b', mask(raw)):
                report(match.start(), 'app/lib/ 不得直接使用 HttpClient；网络传输统一走 keeva_facade 共享 Rust HTTPS 传输层')

    # 3. Rust Core & Platform boundaries
    rust_masked = None
    if relative.startswith('crates/keeva_core/src/') and relative.endswith('.rs'):
        if any(k in raw for k in ('unsafe', 'target_os', 'target_arch')):
            rust_masked = mask(raw, rust=True)
            for match in re.finditer(r'\bunsafe\b', rust_masked):
                report(match.start(), 'Rust Core 不得包含 unsafe；请改用安全抽象，FFI 边界仅限 keeva_facade')
            for match in re.finditer(r'#\s*\[\s*cfg(?:_attr)?\s*\([^\]]*\btarget_(?:os|arch)\b', rust_masked):
                report(match.start(), 'Rust Core 不得按平台或架构（target_os/target_arch）拆分业务；平台差异通过 keeva_platform 原子能力抽象')

    if relative == 'crates/keeva_core/Cargo.toml':
        toml_code = _mask_toml_comments(raw)
        for match in _CORE_FORBIDDEN_TOML.finditer(toml_code):
            report(match.start(), 'Rust Core 不得反向依赖 UI 门面（keeva_facade）、FRB 或网络库（ureq/rustls）；保持单向依赖 keeva_facade -> keeva_core')

    if relative.startswith('crates/keeva_platform/src/') and relative.endswith('.rs'):
        if any(k in raw for k in ('unsafe', 'keeva_core', 'keeva_facade', 'flutter_rust_bridge', 'ureq', 'rustls')):
            rust_masked = rust_masked if rust_masked is not None else mask(raw, rust=True)
            for match in re.finditer(r'\bunsafe\b', rust_masked):
                report(match.start(), 'keeva_platform 不得包含 unsafe；它只声明安全类型的平台原子能力与契约')
            for match in re.finditer(r'\b(?:keeva_core|keeva_facade|flutter_rust_bridge|ureq|rustls)\b', rust_masked):
                report(match.start(), 'keeva_platform 不得反向依赖 keeva_core、keeva_facade、flutter_rust_bridge 或网络库（ureq/rustls）；保持底层纯契约零业务依赖')

    if relative == 'crates/keeva_platform/Cargo.toml':
        toml_code = _mask_toml_comments(raw)
        for match in _PLATFORM_FORBIDDEN_TOML.finditer(toml_code):
            report(match.start(), 'keeva_platform Cargo.toml 不得依赖 keeva_core、keeva_facade、flutter_rust_bridge、ureq 或 rustls；业务与网络传输统一放上层 crate')

    # 4. Native hosts & Chrome extension boundaries
    if relative.startswith('app/macos/Runner/') and relative.endswith('.swift') and 'URLSession' in raw:
        for match in re.finditer(r'\bURLSession\b', mask(raw)):
            report(match.start(), 'macOS 原生层禁止使用 URLSession；网络传输统一走 keeva_facade 共享 Rust HTTPS 传输层')

    if (
        relative.startswith('app/android/app/src/main/kotlin/')
        and relative.endswith('.kt')
        and any(k in raw for k in ('HttpURLConnection', 'OkHttpClient', 'okhttp3'))
    ):
        for match in re.finditer(r'\b(?:okhttp3(?:\.OkHttpClient)?|HttpURLConnection|OkHttpClient)\b', mask(raw)):
            report(match.start(), 'Android 原生层禁止使用 HttpURLConnection / OkHttpClient / okhttp3；网络传输统一走 keeva_facade 共享 Rust HTTPS 传输层')

    if (
        relative.startswith(('app/windows/runner/', 'app/windows/tests/'))
        and relative.endswith(('.h', '.hpp', '.hxx', '.cpp', '.cc', '.cxx'))
        and any(
            k in raw
            for k in (
                'WinHttp',
                'InternetOpen',
                'InternetConnect',
                'HttpOpenRequest',
                'HttpSendRequest',
                'URLDownloadTo',
                'IXMLHTTPRequest',
                'Windows::Web::Http',
            )
        )
    ):
        for match in re.finditer(
            r'\b(?:WinHttp(?:Open|Connect|OpenRequest|SendRequest|ReceiveResponse|GetProxyForUrl)'
            r'|InternetOpen(?:Url)?[AW]?|InternetConnect[AW]?'
            r'|HttpOpenRequest[AW]?|HttpSendRequest[AW]?'
            r'|URLDownloadTo(?:File|CacheFile)[AW]?|IXMLHTTPRequest[23]?|Windows::Web::Http)\b',
            mask(raw, cpp=True),
        ):
            report(match.start(), 'Windows 原生层禁止私接 WinHTTP / WinINet / URLDownloadToFile 等网络请求；网络传输统一走 keeva_facade 共享 Rust HTTPS 传输层')

    if (
        relative.startswith('extensions/chrome/')
        and not relative.startswith('extensions/chrome/test/')
        and relative.endswith(('.js', '.mjs'))
        and 'console' in raw
    ):
        for match in re.finditer(r'\bconsole\s*\.\s*(?:log|debug|info|warn|error)\b', mask(raw, js=True)):
            report(match.start(), 'Chrome 扩展源码禁止调用 console.log/debug/info/warn/error，防止控制台泄露字段或配对数据；请移除调试日志或返回结构化错误')

    # 5. All-platform zero-skipped-tests static gate
    skip_rule = test_skip_rule(relative)
    if skip_rule is not None:
        pattern, mask_kwargs, keywords, message = skip_rule
        if any(kw in raw for kw in keywords):
            code = rust_masked if (mask_kwargs.get('rust') and rust_masked is not None) else mask(raw, **mask_kwargs)
            for match in pattern.finditer(code):
                report(match.start(), message)

    return problems


def check_inventory(root=ROOT):
    """Exact registration check against CAPABILITIES + explicit UI/fill channel whitelists."""
    lib_path = root / 'crates/keeva_platform/src/lib.rs'
    docs_path = root / 'docs/architecture.md'
    dart_path = root / 'app/lib/platform/platform_channel.dart'
    if not lib_path.is_file():
        return ['crates/keeva_platform/src/lib.rs:1: 找不到 CAPABILITIES 清单；请在 crates/keeva_platform/src/lib.rs 声明 pub const CAPABILITIES']
    source = lib_path.read_text(encoding='utf-8')
    docs = docs_path.read_text(encoding='utf-8') if docs_path.is_file() else ''
    dart = dart_path.read_text(encoding='utf-8') if dart_path.is_file() else ''
    declaration = re.search(r'\bCAPABILITIES\s*:[^=]+?=\s*&\[(.*?)\];', source, re.S)
    if declaration is None:
        return ['crates/keeva_platform/src/lib.rs:1: 找不到 CAPABILITIES 清单；请在 crates/keeva_platform/src/lib.rs 声明 pub const CAPABILITIES']
    problems = []
    capabilities = re.findall(r'"([^"\n]+)"', declaration[1])
    for method in capabilities:
        if not re.search(r'\b' + re.escape(method) + r'\b', docs):
            problems.append(f'docs/architecture.md:1: 原子能力 {method} 未登记；请先在 docs/architecture.md 能力清单登记后再改代码')
    registered = set(capabilities) | UI_CHANNEL_METHODS
    for match in CHANNEL_CALL.finditer(mask(dart, strings=False)):
        if match[1] not in registered:
            line = dart.count('\n', 0, match.start()) + 1
            problems.append(
                f'app/lib/platform/platform_channel.dart:{line}: 通道方法 {match[1]} 未登记；请先在 docs/architecture.md 与 CAPABILITIES（或 UI_CHANNEL_METHODS）登记并更新 contract.rs',
            )
    fill_path = root / 'app/lib/platform/android_fill_bridge.dart'
    if fill_path.is_file():
        fill_dart = fill_path.read_text(encoding='utf-8')
        for match in CHANNEL_CALL.finditer(mask(fill_dart, strings=False)):
            if match[1] not in ANDROID_FILL_METHODS:
                line = fill_dart.count('\n', 0, match.start()) + 1
                problems.append(
                    f'app/lib/platform/android_fill_bridge.dart:{line}: 系统填充通道方法 {match[1]} 未登记；请在 docs/architecture.md、contract.rs 与 check_arch.py ANDROID_FILL_METHODS 同步登记',
                )
    return problems


def _strip_markdown_code(raw):
    def blank(match):
        return re.sub(r'[^\n]', ' ', match[0])

    stripped = FENCED_CODE.sub(blank, raw)
    stripped = INLINE_CODE.sub(blank, stripped)
    return HTML_COMMENT.sub(blank, stripped)


def check_markdown(relative, raw, root=ROOT):
    problems = []
    root_resolved = root.resolve()
    for match in re.finditer(r'\b(KEEPLUNE|KEELUNE)_CARGO_ARGS\b', raw):
        line = raw.count('\n', 0, match.start()) + 1
        problems.append(f'{relative}:{line}: 文档含旧拼写 {match[0]}；请统一改为 KEEVA_CARGO_ARGS')

    prose = _strip_markdown_code(raw)
    base_dir = (root_resolved / relative).parent
    for match in MD_LINK.finditer(prose):
        raw_target = match[1].strip()
        if not raw_target:
            continue
        if raw_target.startswith('<') and '>' in raw_target:
            target = raw_target[1:raw_target.index('>')].strip()
        else:
            target = raw_target.split()[0]
        if (
            not target
            or target.startswith('#')
            or target.startswith(('http://', 'https://', 'mailto:', 'file://', 'conversation://'))
            or URI_SCHEME.match(target)
        ):
            continue
        clean = urllib.parse.unquote(target.split('#', 1)[0].split('?', 1)[0]).strip()
        if not clean:
            continue
        resolved = (base_dir / clean).resolve()
        if not resolved.is_relative_to(root_resolved) or not resolved.exists():
            line = raw.count('\n', 0, match.start()) + 1
            problems.append(
                f'{relative}:{line}: Markdown 相对链接目标不存在（{target}）；请修正为仓库内真实存在的文件或目录路径',
            )
    return problems


def _upstream_pstack_skills(root=ROOT):
    manifest = root / '.agents/skills/.pstack-upstream.json'
    if not manifest.is_file():
        return frozenset()
    try:
        data = json.loads(manifest.read_text(encoding='utf-8'))
    except (OSError, ValueError):
        return frozenset()
    skills = data.get('skills') if isinstance(data, dict) else None
    if not isinstance(skills, list):
        return frozenset()
    return frozenset(name for name in skills if isinstance(name, str) and name)


def _is_upstream_pstack_md(rel_posix, upstream):
    if not upstream or not rel_posix.startswith('.agents/skills/'):
        return False
    tail = rel_posix[len('.agents/skills/'):]
    top = tail.split('/', 1)[0]
    return top in upstream


def doc_targets(root=ROOT):
    found = []
    for rel in ('AGENTS.md', 'CLAUDE.md', 'README.md', 'README.zh-CN.md'):
        candidate = root / rel
        if candidate.is_file():
            found.append(candidate)
    docs_dir = root / 'docs'
    if docs_dir.is_dir():
        found.extend(sorted(docs_dir.rglob('*.md')))
    skills_dir = root / '.agents/skills'
    if skills_dir.is_dir():
        upstream = _upstream_pstack_skills(root)
        for path in sorted(skills_dir.rglob('*.md')):
            rel = path.relative_to(root).as_posix()
            if _is_upstream_pstack_md(rel, upstream):
                continue
            found.append(path)
    return found


def check_makefile_phony(root=ROOT):
    makefile = root / 'Makefile'
    testing_doc = root / 'docs/testing.md'
    if not (makefile.is_file() and testing_doc.is_file()):
        return []
    mk_raw = makefile.read_text(encoding='utf-8')
    testing_raw = testing_doc.read_text(encoding='utf-8')
    problems = []
    seen = set()
    # Join backslash line continuations while preserving starting line numbers.
    lines = mk_raw.splitlines()
    idx = 0
    while idx < len(lines):
        start_line = idx + 1
        logical = lines[idx]
        while logical.endswith('\\') and idx + 1 < len(lines):
            idx += 1
            logical = logical[:-1] + ' ' + lines[idx]
        logical = logical.split('#', 1)[0].strip()
        if logical.startswith('.PHONY:'):
            for target in logical[len('.PHONY:'):].split():
                if target in seen:
                    continue
                seen.add(target)
                if not re.search(r'(?<![\w-])' + re.escape(target) + r'(?![\w-])', testing_raw):
                    problems.append(
                        f'Makefile:{start_line}: .PHONY 目标 {target} 未在 docs/testing.md 登记；请在 docs/testing.md「4. 门禁」补充说明',
                    )
        idx += 1
    return problems


def check_html_doc_refs(root=ROOT):
    html_path = root / 'design/keeva-review.html'
    if not html_path.is_file():
        return []
    root_resolved = root.resolve()
    raw = html_path.read_text(encoding='utf-8')
    problems = []
    for match in HTML_DOC_REF.finditer(raw):
        target = match[0]
        resolved = (html_path.parent / target).resolve()
        if not resolved.is_relative_to(root_resolved) or not resolved.exists():
            line = raw.count('\n', 0, match.start()) + 1
            problems.append(
                f'design/keeva-review.html:{line}: H5 文档引用目标不存在（{target}）；请修正为仓库内真实存在的文档路径',
            )
    return problems


def check_docs(root=ROOT, *, md_paths=None, check_phony=True, check_html=None):
    problems = []
    root_resolved = root.resolve()
    upstream = _upstream_pstack_skills(root_resolved)
    targets_to_scan = doc_targets(root_resolved) if md_paths is None else md_paths
    for path in targets_to_scan:
        resolved = path.resolve() if isinstance(path, Path) else (root_resolved / path).resolve()
        if resolved.is_relative_to(root_resolved) and resolved.is_file():
            rel = resolved.relative_to(root_resolved).as_posix()
            if _is_upstream_pstack_md(rel, upstream):
                continue
            problems.extend(check_markdown(rel, resolved.read_text(encoding='utf-8'), root_resolved))
    if (md_paths is None) if check_html is None else check_html:
        problems.extend(check_html_doc_refs(root_resolved))
    if check_phony:
        problems.extend(check_makefile_phony(root_resolved))
    return problems


def check_sensitive_files(root=ROOT, *, rel_paths=None):
    problems = []
    candidates = list(rel_paths) if rel_paths is not None else []
    if rel_paths is None and (root / '.git').exists():
        try:
            proc = subprocess.run(
                ['git', 'ls-files', '-z'],
                cwd=root,
                capture_output=True,
                text=True,
                timeout=2,
                check=False,
            )
            if proc.returncode == 0:
                candidates = [p for p in proc.stdout.split('\0') if p]
        except (OSError, subprocess.TimeoutExpired):
            candidates = []
    for rel in sorted(set(candidates)):
        reason = is_forbidden_tracked_secret(rel)
        if reason:
            problems.append(f'{rel}:1: {reason}')
    return problems


def code_targets(root=ROOT):
    excluded_parts = {'target', 'build', 'Pods', 'ephemeral', '.symlinks', 'node_modules', 'pkg'}
    collected = []
    rglob_specs = (
        ('app/lib', ('*.dart',)),
        ('app/test', ('*.dart',)),
        ('app/integration_test', ('*.dart',)),
        ('crates', ('*.rs',)),
        ('tests/interop', ('*.rs',)),
        ('app/macos', ('*.swift',)),
        ('app/android/app/src/main/kotlin', ('*.kt',)),
        ('app/android/app/src/test', ('*.kt',)),
        ('app/windows/runner', ('*.h', '*.hpp', '*.hxx', '*.cpp', '*.cc', '*.cxx')),
        ('app/windows/native_messaging_host', ('*.h', '*.hpp', '*.hxx', '*.cpp', '*.cc', '*.cxx')),
        ('app/windows/tests', ('*.h', '*.hpp', '*.hxx', '*.cpp', '*.cc', '*.cxx')),
        ('extensions/chrome', ('*.js', '*.mjs')),
        ('extensions/chrome/crypto/wasm', ('*.rs',)),
        ('extensions/chrome/test/interop', ('*.rs',)),
    )
    for folder, patterns in rglob_specs:
        directory = root / folder
        if directory.is_dir():
            for pattern in patterns:
                for path in directory.rglob(pattern):
                    rel = path.relative_to(root)
                    if any(part in excluded_parts for part in rel.parts):
                        continue
                    if rel.as_posix().startswith('app/lib/src/rust/'):
                        continue
                    if path.name.endswith(('.g.dart', '.freezed.dart', '.g.js', '.g.swift')):
                        continue
                    collected.append(path)
    for manifest in ('crates/keeva_core/Cargo.toml', 'crates/keeva_platform/Cargo.toml'):
        candidate = root / manifest
        if candidate.is_file():
            collected.append(candidate)
    return sorted(set(collected))


def main(argv=None, *, root=ROOT):
    root = root.resolve()
    args = sys.argv[1:] if argv is None else list(argv)
    problems = []
    if args:
        md_paths = []
        check_phony = False
        check_html = False
        explicit_rels = []
        for arg in args:
            raw_path = Path(arg)
            path = (raw_path if raw_path.is_absolute() else root / raw_path).resolve()
            if not path.is_relative_to(root) or not path.is_file():
                problems.append(f'{path}: 找不到仓库内待检查文件；请传入仓库内真实存在的文件路径')
                continue
            rel = path.relative_to(root).as_posix()
            explicit_rels.append(rel)
            if rel.endswith('.md'):
                md_paths.append(path)
            if rel in {'Makefile', 'docs/testing.md'}:
                check_phony = True
            if rel == 'design/keeva-review.html':
                check_html = True
            problems.extend(check_source(rel, path.read_text(encoding='utf-8')))
        problems.extend(check_sensitive_files(root, rel_paths=explicit_rels))
        problems.extend(check_inventory(root))
        if md_paths or check_phony or check_html:
            problems.extend(
                check_docs(root, md_paths=md_paths, check_phony=check_phony, check_html=check_html),
            )
    else:
        for path in code_targets(root):
            rel = path.relative_to(root).as_posix()
            problems.extend(check_source(rel, path.read_text(encoding='utf-8')))
        problems.extend(check_inventory(root))
        problems.extend(check_sensitive_files(root))
        problems.extend(check_docs(root))
    if problems:
        print('\n'.join(problems))
    return int(bool(problems))


if __name__ == '__main__':
    sys.exit(main())
