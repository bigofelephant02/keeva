#!/usr/bin/env python3
"""Check dependency boundaries that can be enforced from repository source."""
import argparse
import re
import tomllib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CORE_EDGES = {"vault_domain": set(), "vault_application": {"vault_domain"}}
CHANNEL_TYPES = re.compile(
    r"\b(?:MethodChannel|EventChannel|BasicMessageChannel)(?:\s*<[^;]+?>)?\s*\("
    r"|\.\s*(?:invokeMethod|invokeMapMethod|invokeListMethod|setMethodCallHandler)\s*(?:<|\()"
)
PLATFORM_IMPORTS = re.compile(
    r"""^\s*(?:import|export)\s+['"](?:dart:(?:io|ffi)|package:(?:file_selector|path_provider|shared_preferences|sqflite|sqlite3)/)""",
    re.MULTILINE,
)
CORE_PLATFORM = re.compile(
    r'\b(?:std::(?:fs|os|net|process)\b|std::\{[^{};]*\b(?:fs|os|net|process)\b'
    r'|tokio::fs\b|extern\s+"C")'
)
# These low-level calls can bypass published source and creation coordinators.
# Tests and generated bindings may still need direct ABI coverage.
FLUTTER_WORKFLOW_BYPASS = re.compile(
    r"\b(?:createDocumentHost|closeDocumentHost|adoptVaultSource|"
    r"startCreationFlow|closeCreationFlow|prepareVaultCreation|"
    r"runVaultCreation|cancelVaultCreation)\s*\("
)
APPLE_WORKFLOW_BYPASS = re.compile(r"\bkl_host_lock_all\s*\(")

NATIVE_CHANNELS = re.compile(
    r'\bcase\s+"[a-zA-Z]\w*"|\.method_name\(\)\s*==\s*"[^"]+"'
    r'|g_strcmp0\(method,\s*"[^"]+"\)|^\s*"\w+"\s*->'
    r'|setMethodCallHandler'
)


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
                if package.startswith("vault_") or package in {
                    "flutter_rust_bridge", "flutter_rust_bridge_codegen", "keepass", "keepass-ng",
                } or "path" in dependency:
                    yield f"{file.relative_to(root)}: {name} depends on {package}"

        for source in (file.parent / "src").rglob("*.rs"):
            contents = source.read_text(encoding="utf-8")
            for found in CORE_PLATFORM.finditer(contents):
                line = contents.count("\n", 0, found.start()) + 1
                yield f"{source.relative_to(root)}:{line}: use a Rust port for OS operations"

    for directory in ("apps/desktop/lib", "packages/keeplune_ui/lib"):
        flutter = root / directory
        for file in sorted(flutter.rglob("*.dart")):
            relative = file.relative_to(flutter).parts
            is_app = directory.startswith("apps/")
            if is_app and relative[:2] == ("src", "rust"):
                continue
            source = file.read_text(encoding="utf-8")
            if not is_app or relative[0] != "platform":
                for pattern in (CHANNEL_TYPES, PLATFORM_IMPORTS):
                    for found in pattern.finditer(source):
                        line = source.count("\n", 0, found.start()) + 1
                        yield f"{file.relative_to(root)}:{line}: route OS operations through lib/platform"
            for found in FLUTTER_WORKFLOW_BYPASS.finditer(source):
                line = source.count("\n", 0, found.start()) + 1
                yield f"{file.relative_to(root)}:{line}: use the Rust source or creation coordinator"

    for directory in ("apps/desktop/macos/Runner", "native/apple"):
        for file in sorted((root / directory).rglob("*.swift")):
            source = file.read_text(encoding="utf-8")
            for found in APPLE_WORKFLOW_BYPASS.finditer(source):
                line = source.count("\n", 0, found.start()) + 1
                yield f"{file.relative_to(root)}:{line}: use scoped source retirement with its Rust receipt"


def inventory(root: Path):
    for directory in (
        "apps/desktop/macos/Runner", "apps/desktop/windows/runner",
        "apps/desktop/linux/runner", "apps/desktop/android/app/src/main", "native/apple",
    ):
        for file in sorted((root / directory).rglob("*")):
            if file.suffix not in {".swift", ".cpp", ".cc", ".kt"}:
                continue
            for number, line in enumerate(file.read_text(encoding="utf-8").splitlines(), 1):
                if NATIVE_CHANNELS.search(line):
                    yield f"{file.relative_to(root)}:{number}: {line.strip()}"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--inventory", action="store_true",
                        help="list native channel entry candidates to check in an architecture review")
    if parser.parse_args().inventory:
        print("\n".join(inventory(ROOT)))
        return
    failures = list(check(ROOT))
    if failures:
        raise SystemExit("\n".join(failures))
    print("First-principle dependency boundaries passed")


if __name__ == "__main__":
    main()
