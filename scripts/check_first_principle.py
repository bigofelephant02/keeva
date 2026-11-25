#!/usr/bin/env python3
"""Check dependency boundaries that can be enforced from repository source."""
import argparse
import re
import tomllib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CORE_EDGES = {
    "vault_domain": set(),
    "vault_application": {"vault_domain"},
    "vault_host": {"vault_domain", "vault_application"},
}
ADAPTER_DEPENDENCIES = {
    "flutter_rust_bridge", "flutter_rust_bridge_codegen", "keepass", "keepass-ng",
    "jni", "libc", "nix", "objc", "objc2", "security-framework", "winapi",
    "windows", "windows-sys", "tempfile",
}
CHANNEL_TYPES = re.compile(
    r"\b(?:MethodChannel|OptionalMethodChannel|EventChannel|BasicMessageChannel)"
    r"(?:\s*<[^;]+?>)?\s*(?:\(|\.\s*new\b)"
    r"|\b(?:SystemChannels\s*\.|defaultBinaryMessenger\b)"
    r"|\.\s*(?:invokeMethod|invokeMapMethod|invokeListMethod|setMethodCallHandler|receiveBroadcastStream|setMessageHandler)\s*(?:<|\()"
)
DART_DIRECTIVE_COMMENT = r"/\*[\s\S]*?\*/|//[^\n]*"
DART_DIRECTIVE_STRING = r"""'(?:\\.|[^'\\])*'|["](?:\\.|[^"\\])*["]"""
DART_IMPORT_DIRECTIVE = re.compile(
    rf"""^[ \t]*(?:import|export)\b(?:{DART_DIRECTIVE_COMMENT}|{DART_DIRECTIVE_STRING}|[^;'"/]|/(?![/*]))*;""",
    re.MULTILINE,
)
DART_DIRECTIVE_TOKEN = re.compile(
    rf"(?P<comment>{DART_DIRECTIVE_COMMENT})|{DART_DIRECTIVE_STRING}"
)
PLATFORM_IMPORTS = re.compile(
    r"""(?:\b(?:import|export)\b\s*|\bif\s*\([^)]*\)\s*)"""
    r"""['"](?:dart:(?:io|ffi)['"]|package:(?:file_selector|path_provider|shared_preferences|sqflite|sqlite3)/)"""
)
CORE_PLATFORM = re.compile(
    r'\b(?:std\s*::\s*(?:fs|os|net|process)\b|tokio\s*::\s*fs\b|extern\s+"C")'
)
CORE_STD_GROUP = re.compile(r"\bstd\s*::\s*\{")
CORE_STD_GROUP_TOKEN = re.compile(r"//|/\*|\*/|[\n{},;]|[A-Za-z_]\w*")
CORE_OS_MODULES = {"fs", "os", "net", "process"}


def core_platform_positions(source):
    yield from (found.start() for found in CORE_PLATFORM.finditer(source))
    for group in CORE_STD_GROUP.finditer(source):
        depth = 1
        new_member = True
        block_comments = 0
        line_comment = False
        for token in CORE_STD_GROUP_TOKEN.finditer(source, group.end()):
            name = token.group()
            if line_comment:
                line_comment = name != "\n"
                continue
            if name == "/*":
                block_comments += 1
                continue
            if block_comments:
                if name == "*/":
                    block_comments -= 1
                continue
            if name == "//":
                line_comment = True
                continue
            if name == "\n":
                continue
            if name == ";":
                break
            if name == "{":
                depth += 1
            elif name == "}":
                depth -= 1
                if depth == 0:
                    break
            elif depth == 1:
                if name == ",":
                    new_member = True
                elif new_member:
                    if name in CORE_OS_MODULES:
                        yield token.start()
                        break
                    new_member = False


# These low-level calls can bypass shared document and mutation workflows.
# Tests and generated bindings may still need direct ABI coverage.
FLUTTER_WORKFLOW_BYPASS = re.compile(
    r"\b(?:createDocumentHost|closeDocumentHost|openDocumentSource|adoptVaultSource|"
    r"startCreationFlow|closeCreationFlow|prepareVaultCreation|"
    r"runVaultCreation|cancelVaultCreation|authorizeCleanSessionWrite|"
    r"claimUnlockAttempt|mutateEntries)\s*\("
    r"|\b\w+\s*\.\s*(?:safeSave|exportEntryAttachment)\s*\("
    r"|\bRustLib\s*\.\s*instance\s*\.\s*api\b"
)
FLUTTER_RAW_AUTHORIZATION = re.compile(
    r"\b(?:frb|core|rust)\s*\.\s*(?:authorizeVaultEditing|confirmEditingAuthorization|abandonEditingAuthorization)\s*\("
)
APPLE_WORKFLOW_BYPASS = re.compile(r"\bkl_host_lock_all\s*\(")
RETIRED_LOCK_ABI = re.compile(r"\b(?:kl_windows_lock_sessions|kl_scoped_close_source_grants)\s*\(")

# These operations belong behind the shared workflow even if all Dart callers
# currently use the coordinator. Check the source of the generated bridge.
INTERNAL_RUST_WORKFLOW_OPERATIONS = re.compile(
    r"\bpub\s+(?:async\s+)?fn\s+(?:"
    r"query_recovery_state|cleanup_saved_recovery|"
    r"query_structural_history|execute_structural_history|export_entry_attachment|"
    r"authorize_vault_editing|confirm_editing_authorization|abandon_editing_authorization|"
    r"query_vault_creation|cancel_vault_creation|"
    r"plan_recycle_trash|plan_recycle_restore|apply_recycle_action|empty_recycle_bin|mutate_metadata|"
    r"abandon_vault_unlock|abandon_recovery_unlock|plan_unlock_recovery|lock_vault_sessions|"
    r"consume_save_conflict_exit|query_save_state|editor_base_revision|mutation_retry_action|"
    r"begin_lock|begin_background_lock|finish_lock|"
    r"generate_password|generate_passphrase|check_draft_field)\s*\("
)

NATIVE_CHANNELS = re.compile(
    r'\bcase\s+"[a-zA-Z]\w*"|(?:\.|->)method_name\(\)\s*(?:==|!=)\s*"[^"]+"'
    r'|g_strcmp0\(method,\s*"[^"]+"\)|^\s*"\w+"\s*->'
    r'|(?:\.method|\bmethod)\s*(?:==|!=)\s*"[^"]+"'
    r'|(?:\.|->)[iI]nvokeMethod\s*\('
    r'|[sS]etMethodCallHandler|fl_method_channel_set_method_call_handler'
    r'|[sS]etStreamHandler|fl_event_channel_set_stream_handlers'
    r'|\bJNIEXPORT\b|\b(?:external\s+fun|RegisterNatives)\b'
)
RUST_BRIDGE_ENTRY = re.compile(r"^pub (?:async )?fn \w+\s*(?:<|\()")
RUST_NATIVE_ENTRY = re.compile(r'\bextern\s+"C"\s+fn\s+kl_\w+')



def dependency_tables(manifest):
    for key in ("dependencies", "build-dependencies", "dev-dependencies"):
        yield manifest.get(key, {})
    for target in manifest.get("target", {}).values():
        yield from dependency_tables(target)


def check(root: Path):
    workspace = tomllib.loads((root / "Cargo.toml").read_text())["workspace"]
    inherited = workspace.get("dependencies", {})
    for name, allowed in CORE_EDGES.items():
        file = root / "crates" / name / "Cargo.toml"
        manifest = tomllib.loads(file.read_text())
        for table in dependency_tables(manifest):
            for alias, dependency in table.items():
                if isinstance(dependency, dict) and dependency.get("workspace"):
                    dependency = inherited[alias]
                if not isinstance(dependency, dict):
                    dependency = {}
                package = dependency.get("package", alias)
                if package in allowed:
                    continue
                if package.startswith("vault_") or package in ADAPTER_DEPENDENCIES or "path" in dependency:
                    yield f"{file.relative_to(root).as_posix()}: {name} depends on {package}"

        for source in (file.parent / "src").rglob("*.rs"):
            contents = source.read_text(encoding="utf-8")
            for position in sorted(core_platform_positions(contents)):
                line = contents.count("\n", 0, position) + 1
                yield f"{source.relative_to(root).as_posix()}:{line}: use a Rust port for OS operations"

    for directory in ("apps/desktop/lib", "packages/keeplune_ui/lib"):
        flutter = root / directory
        for file in sorted(flutter.rglob("*.dart")):
            relative = file.relative_to(flutter).parts
            is_app = directory.startswith("apps/")
            if is_app and relative[:2] == ("src", "rust"):
                continue
            source = file.read_text(encoding="utf-8")
            platform = is_app and relative[0] == "platform"
            positions = [] if platform else [found.start() for found in CHANNEL_TYPES.finditer(source)]
            for directive in DART_IMPORT_DIRECTIVE.finditer(source):
                if platform and not directive.group().lstrip().startswith("export"):
                    continue
                imports = DART_DIRECTIVE_TOKEN.sub(
                    lambda token: re.sub(r"[^\n]", " ", token.group())
                    if token.group("comment") else token.group(),
                    directive.group(),
                )
                positions.extend(
                    directive.start() + found.start()
                    for found in PLATFORM_IMPORTS.finditer(imports)
                )
            for position in positions:
                line = source.count("\n", 0, position) + 1
                reason = ("export platform capability interfaces instead of raw OS libraries"
                          if platform else "route OS operations through lib/platform")
                yield f"{file.relative_to(root).as_posix()}:{line}: {reason}"
            for pattern in (FLUTTER_WORKFLOW_BYPASS, FLUTTER_RAW_AUTHORIZATION):
                for found in pattern.finditer(source):
                    line = source.count("\n", 0, found.start()) + 1
                    yield f"{file.relative_to(root).as_posix()}:{line}: use the shared Rust lifecycle or authorization entry"

    bridge = root / "crates/vault_native/src/api.rs"
    if bridge.is_file():
        source = bridge.read_text(encoding="utf-8")
        for found in INTERNAL_RUST_WORKFLOW_OPERATIONS.finditer(source):
            line = source.count("\n", 0, found.start()) + 1
            yield f"{bridge.relative_to(root).as_posix()}:{line}: keep low-level operations inside the shared Rust workflow"

    for name in ("backup_destination.rs", "backup_location.rs", "windows_backup_port.rs"):
        file = root / "crates/vault_native/src" / name
        if not file.is_file():
            continue
        # A test executor may use the bridge's futures re-export. Product
        # coordination and OS capabilities must use standard Rust types.
        source = re.sub(
            r"(?ms)^#\[cfg\(test\)\]\nmod \w+ \{.*?^\}",
            lambda found: "\n" * found.group().count("\n"),
            file.read_text(encoding="utf-8"),
        )
        for line, contents in enumerate(source.splitlines(), 1):
            if re.search(r"\b(?:DartFnFuture|BridgeBackupLocation|flutter_rust_bridge)\b|\b(?:crate|super)::api\b", contents):
                yield f"{file.relative_to(root).as_posix()}:{line}: keep backup coordination and capabilities independent of UI transport types"

    for directory in ("apps/desktop/macos/Runner", "native/apple"):
        for file in sorted((root / directory).rglob("*.swift")):
            source = file.read_text(encoding="utf-8")
            for found in APPLE_WORKFLOW_BYPASS.finditer(source):
                line = source.count("\n", 0, found.start()) + 1
                yield f"{file.relative_to(root).as_posix()}:{line}: use scoped source retirement with its Rust receipt"

    native = root / "crates/vault_native"
    for file in sorted((*native.joinpath("src").rglob("*.rs"), *native.joinpath("include").rglob("*.h"))):
        if file.name == "frb_generated.rs":
            continue
        source = file.read_text(encoding="utf-8")
        for found in RETIRED_LOCK_ABI.finditer(source):
            line = source.count("\n", 0, found.start()) + 1
            yield f"{file.relative_to(root).as_posix()}:{line}: use shared Rust source withdrawal or system lock"


NATIVE_SOURCE_SUFFIXES = {".swift", ".cpp", ".cc", ".c", ".h", ".hpp", ".kt"}


def inventory(root: Path):
    for directory in (directory for roots in PLATFORM_SOURCE_ROOTS.values() for directory in roots):
        for file in sorted((root / directory).rglob("*")):
            if file.suffix not in NATIVE_SOURCE_SUFFIXES:
                continue
            for number, line in enumerate(file.read_text(encoding="utf-8").splitlines(), 1):
                if NATIVE_CHANNELS.search(line):
                    yield f"{file.relative_to(root).as_posix()}:{number}: {line.strip()}"


PLATFORM_SOURCE_ROOTS = {
    "macos": ("apps/desktop/macos/Runner", "native/apple"),
    "windows": ("apps/desktop/windows/runner",),
    "linux": ("apps/desktop/linux/runner",),
    "android": ("apps/desktop/android/app/src/main",),
}
NATIVE_METHOD = re.compile(
    r'(?:(?:call\.method|(?:\.|->)method_name\(\))\s*(?:==|!=)\s*'
    r'|g_strcmp0\(method,\s*|(?:\.|->)[iI]nvokeMethod\s*\(\s*)'
    r'"([a-zA-Z][a-zA-Z0-9_:]*)"'
    r'|^[ \t]*"([a-zA-Z][a-zA-Z0-9_]*)"\s*->'
    r'|\b(Java_[a-zA-Z0-9_]+)\s*\(',
    re.MULTILINE,
)
SWIFT_CASE = re.compile(r'\bcase\s+((?:"[a-zA-Z][a-zA-Z0-9_:]*"\s*,\s*)*"[a-zA-Z][a-zA-Z0-9_:]*")\s*:')
SWIFT_CASE_NAME = re.compile(r'"([a-zA-Z][a-zA-Z0-9_:]*)"')
SWIFT_DYNAMIC_EVENT = re.compile(r'"(\w+Requested|locked|lockRevocationFailed)"')


def macos_event_ports(root):
    runner = root / "apps/desktop/macos/Runner"
    for name in ("CommandAvailability.swift", "CoreBridge.swift", "AppDelegate.swift", "MainFlutterWindow.swift"):
        file = runner / name
        if not file.is_file():
            continue
        for number, line in enumerate(file.read_text(encoding="utf-8").splitlines(), 1):
            if file.name != "CommandAvailability.swift" and not (
                "invokeMethod(" in line or "requestAction(" in line
                or "#selector(" in line or re.search(r"\bcase \w+ = ", line)
            ):
                continue
            for name in SWIFT_DYNAMIC_EVENT.findall(line):
                yield "macos", name, file.relative_to(root), number


def platform_ports(root: Path):
    yield from macos_event_ports(root)
    for platform, directories in PLATFORM_SOURCE_ROOTS.items():
        for directory in directories:
            for file in sorted((root / directory).rglob("*")):
                if file.suffix not in NATIVE_SOURCE_SUFFIXES:
                    continue
                source = file.read_text(encoding="utf-8")
                entries = [
                    (match.start(), next(value for value in match.groups() if value))
                    for match in NATIVE_METHOD.finditer(source)
                ]
                if file.suffix == ".swift":
                    for match in SWIFT_CASE.finditer(source):
                        entries.extend(
                            (match.start(1) + name.start(), name.group(1))
                            for name in SWIFT_CASE_NAME.finditer(match.group(1))
                        )
                for offset, name in sorted(entries):
                    number = source.count("\n", 0, offset) + 1
                    yield platform, name, file.relative_to(root), number


def check_platform_ports(root: Path, manifest):
    seen = set()
    for platform, name, file, line in platform_ports(root):
        key = (platform, name)
        seen.add(key)
        if not any(name in ports for ports in manifest.get(platform, {}).values()):
            yield f"{file.as_posix()}:{line}: native entry {name} has no reviewed capability in config/first-principle-platform-ports.toml"
    for platform, groups in manifest.items():
        for purpose, ports in groups.items():
            for name in ports:
                if (platform, name) not in seen:
                    yield f"config/first-principle-platform-ports.toml: retired native entry {platform}.{purpose}.{name}"
    events = manifest.get("macos", {}).get("dynamic_window_events", [])
    if events:
        receiver = root / "apps/desktop/lib/platform/macos_services.dart"
        source = receiver.read_text(encoding="utf-8") if receiver.is_file() else ""
        for event in events:
            if f"'{event}'" not in source:
                yield f"{receiver.relative_to(root).as_posix()}: missing consumer for macOS event {event}"


# Platform atomicity (architecture-boundaries.md "平台原子能力"). Existing violations are
# frozen in config/first-principle-platform-exemptions.toml and may only shrink.
ATOMIC_ROOTS = ("apps/desktop/macos/Runner", "native/apple", "apps/desktop/lib/platform")
ATOMIC_SUFFIXES = {".swift", ".dart", ".h", ".c", ".cpp", ".cc", ".hpp", ".kt"}
ATOMIC_EXEMPTIONS = "config/first-principle-platform-exemptions.toml"
FORBIDDEN_TERM = re.compile(
    r"vault|unlock|entry|recycle|attachment|creation|recovery|cleanup|backup|preference"
    r"|quickUnlock|editing|epoch|generation|selection|session", re.IGNORECASE)
ATOMIC_NAME = re.compile(
    r"\b(?:func|var|let|case|class|struct|enum|protocol|typealias)\s+(\w+)"
    r"|['\"]([a-zA-Z]\w*)['\"]")
# System text-edit commands are OS vocabulary, not product concepts.
SYSTEM_EDIT_NAMES = re.compile(r"(?:copy|cut|paste|delete|select(?:All)?)Selection|selectAll", re.IGNORECASE)
SCOPED_CALL = re.compile(r"\bkl_scoped_\w+")
TOKEN_COMPARE = re.compile(
    r"\w*(?:epoch|generation)\w*\s*(?:==|!=)|(?:==|!=)\s*\w*(?:epoch|generation)", re.IGNORECASE)


def platform_atomicity(root: Path):
    """Return {file: {"names": [...], "kl_scoped": n, "token_compare": n}}."""
    found = {}
    for directory in ATOMIC_ROOTS:
        base = root / directory
        if not base.is_dir():
            continue
        for file in sorted(base.rglob("*")):
            if file.suffix not in ATOMIC_SUFFIXES or not file.is_file():
                continue
            source = file.read_text(encoding="utf-8", errors="ignore")
            names = sorted({
                name for match in ATOMIC_NAME.finditer(source)
                if (name := match.group(1) or match.group(2))
                and FORBIDDEN_TERM.search(SYSTEM_EDIT_NAMES.sub("", name))
            })
            scoped = len(SCOPED_CALL.findall(source))
            compare = len(TOKEN_COMPARE.findall(source))
            if names or scoped or compare:
                found[file.relative_to(root).as_posix()] = {
                    "names": names, "kl_scoped": scoped, "token_compare": compare}
    return found


def check_platform_atomicity(root: Path, exemptions):
    frozen = exemptions.get("files", {})
    for file, current in platform_atomicity(root).items():
        allowed = frozen.get(file, {})
        for name in current["names"]:
            if name not in allowed.get("names", []):
                yield f"{file}: platform name {name} uses a product concept; name it by OS capability"
        for key, label in (("kl_scoped", "calls Rust flow primitive kl_scoped_*"),
                           ("token_compare", "compares epoch/generation; Rust decides validity")):
            if current[key] > allowed.get(key, 0):
                yield f"{file}: {label} ({current[key]} > exempt {allowed.get(key, 0)})"


def format_exemptions(found):
    lines = [
        "# Frozen platform-atomicity violations; see the task design.md for the phase that removes each.",
        "# Only shrink this file. Regenerate: python3 scripts/check_first_principle.py --freeze-platform",
        "",
    ]
    for file, item in found.items():
        lines.append(f'[files."{file}"]')
        lines.append("names = [" + ", ".join(f'"{n}"' for n in item["names"]) + "]")
        lines.append(f'kl_scoped = {item["kl_scoped"]}')
        lines.append(f'token_compare = {item["token_compare"]}')
        lines.append("")
    return "\n".join(lines)


def rust_inventory(root: Path):
    native = root / "crates/vault_native/src"
    for file in sorted(native.rglob("*.rs")):
        if file.name == "frb_generated.rs":
            continue
        for number, line in enumerate(file.read_text(encoding="utf-8").splitlines(), 1):
            if RUST_NATIVE_ENTRY.search(line) or (
                file == native / "api.rs" and RUST_BRIDGE_ENTRY.match(line.strip())
            ):
                yield f"{file.relative_to(root).as_posix()}:{number}: {line.strip()}"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--inventory", action="store_true",
                        help="list native channel entry candidates to check in an architecture review")
    parser.add_argument("--rust-inventory", action="store_true",
                        help="list Rust bridge and native ABI entry candidates")
    parser.add_argument("--freeze-platform", action="store_true",
                        help="rewrite the platform-atomicity exemption baseline from current source")
    parser.add_argument("--platform-report", action="store_true",
                        help="print platform-atomicity violation totals")
    args = parser.parse_args()
    if args.freeze_platform:
        (ROOT / ATOMIC_EXEMPTIONS).write_text(format_exemptions(platform_atomicity(ROOT)), encoding="utf-8")
        return
    if args.platform_report:
        found = platform_atomicity(ROOT)
        print(f"files={len(found)} names={sum(len(v['names']) for v in found.values())} "
              f"kl_scoped={sum(v['kl_scoped'] for v in found.values())} "
              f"token_compare={sum(v['token_compare'] for v in found.values())}")
        return
    if args.inventory or args.rust_inventory:
        if args.inventory:
            print("\n".join(inventory(ROOT)))
        if args.rust_inventory:
            print("\n".join(rust_inventory(ROOT)))
        return
    ports = ROOT / "config/first-principle-platform-ports.toml"
    manifest = tomllib.loads(ports.read_text(encoding="utf-8"))
    exemption_file = ROOT / ATOMIC_EXEMPTIONS
    exemptions = tomllib.loads(exemption_file.read_text(encoding="utf-8")) if exemption_file.is_file() else {}
    failures = [*check(ROOT), *check_platform_ports(ROOT, manifest),
                *check_platform_atomicity(ROOT, exemptions)]
    if failures:
        raise SystemExit("\n".join(failures))
    print("First-principle dependency boundaries passed")


if __name__ == "__main__":
    main()
