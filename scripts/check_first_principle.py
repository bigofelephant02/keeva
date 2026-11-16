#!/usr/bin/env python3
"""Check dependency boundaries that can be enforced from repository source."""
import re
import tomllib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CORE_EDGES = {"vault_domain": set(), "vault_application": {"vault_domain"}}
CHANNEL_TYPES = re.compile(r"\b(?:MethodChannel|EventChannel|BasicMessageChannel)(?:\s*<[^;]+?>)?\s*\(")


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

    flutter = root / "apps" / "desktop" / "lib"
    for file in sorted(flutter.rglob("*.dart")):
        relative = file.relative_to(flutter).parts
        if relative[0] == "platform" or relative[:2] == ("src", "rust"):
            continue
        source = file.read_text(encoding="utf-8")
        for channel in CHANNEL_TYPES.finditer(source):
            line = source.count("\n", 0, channel.start()) + 1
            yield f"{file.relative_to(root)}:{line}: construct platform channels in lib/platform"


def main():
    failures = list(check(ROOT))
    if failures:
        raise SystemExit("\n".join(failures))
    print("First-principle dependency boundaries passed")


if __name__ == "__main__":
    main()
