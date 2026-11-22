#!/usr/bin/env python3
"""Run the named regressions that guard the V1 business workflows."""
import argparse
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import tomllib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MANIFEST = ROOT / "config/first-principle-regressions.toml"
BASELINE = (
    "open_recent", "create", "unlock_editing", "quick_unlock", "lock_exit",
    "workspace_queries", "detail_actions", "entry_draft", "attachments",
    "history_undo", "recycle_organization", "save_reopen", "backup_recovery",
    "generator_totp", "preferences_metadata", "vault_credentials", "native_window",
)
PHASES = ("failure", "cancel", "late", "retirement_retry")
# Preserved phases whose existing failure-injection harness uses Unix file descriptors.
UNIX_BASELINE_PHASES = {
    ("unlock_editing", "retirement_retry"),
    ("attachments", "failure"),
    ("history_undo", "late"),
    ("history_undo", "retirement_retry"),
    ("save_reopen", "failure"),
    ("backup_recovery", "failure"),
    ("backup_recovery", "cancel"),
    ("backup_recovery", "late"),
    ("backup_recovery", "retirement_retry"),
    ("vault_credentials", "retirement_retry"),
}
RUST_PASS = re.compile(r"^test (\S+) \.\.\. ok$", re.MULTILINE)


def validate(matrix, root):
    missing = set(BASELINE) - matrix.keys()
    if missing:
        yield f"Missing V1 groups: {', '.join(sorted(missing))}"
    rust_tests = set()
    for path in (root / "crates").rglob("*.rs"):
        rust_tests.update(re.findall(
            r"#\[test\]\s*(?:#\[[^\n]*\]\s*)*fn (\w+)\b",
            path.read_text(encoding="utf-8"),
        ))
    flutter_root = root / "apps/desktop/test"
    for group, row in matrix.items():
        if not isinstance(row, dict) or not isinstance(row.get("label"), str):
            yield f"{group}: missing label"
            continue
        phases = {phase: row.get(phase) for phase in PHASES}
        shared = row.get("shared", [])
        if not isinstance(shared, list):
            yield f"{group}.shared: expected a list of shared regressions"
            shared = []
        for index, case in enumerate(shared):
            if not isinstance(case, str) or not case.startswith(("R:", "F:")):
                yield f"{group}.shared: expected a shared Rust or Flutter case"
            phases[f"shared[{index}]"] = case
        windows = row.get("windows", [])
        if not isinstance(windows, list):
            yield f"{group}.windows: expected a list of regressions"
            windows = []
        for index, case in enumerate(windows):
            if not isinstance(case, str) or not case.startswith("W:"):
                yield f"{group}.windows: expected a Windows Rust case"
            phases[f"windows[{index}]"] = case
        macos = row.get("macos", [])
        if not isinstance(macos, list):
            yield f"{group}.macos: expected a list of regressions"
            macos = []
        for index, case in enumerate(macos):
            if not isinstance(case, str) or not case.startswith("M:"):
                yield f"{group}.macos: expected a macOS Rust case"
            phases[f"macos[{index}]"] = case
        if group in ("open_recent", "save_reopen") and not windows:
            yield f"{group}: Windows fault regressions are required"
        if group == "quick_unlock" and not macos:
            yield f"{group}: macOS quick unlock backend regressions are required"
        for phase, case in phases.items():
            if not isinstance(case, str):
                yield f"{group}.{phase}: missing regression"
                continue
            if phase == "retirement_retry" and case.startswith("-") and case[1:].strip():
                continue
            kind, _, selector = case.partition(":")
            if phase in PHASES and kind in ("W", "M"):
                yield f"{group}.{phase}: place host-only cases in the windows or macos list"
                continue
            if kind == "U" and (group, phase) not in UNIX_BASELINE_PHASES:
                yield f"{group}.{phase}: this baseline phase requires a shared regression"
                continue
            if kind == "F":
                file, separator, label = selector.partition("#")
                source = flutter_root / file
                if (
                    not separator or not label or not file.endswith("_test.dart")
                    or not source.resolve().is_relative_to(flutter_root.resolve())
                    or not source.is_file() or label not in source.read_text(encoding="utf-8")
                ):
                    yield f"{group}.{phase}: unknown Flutter regression {selector}"
            elif kind in ("R", "U", "W", "M"):
                if selector.rsplit("::", 1)[-1] not in rust_tests:
                    yield f"{group}.{phase}: unknown Rust regression {selector}"
            else:
                yield f"{group}.{phase}: expected a named regression"


def collect(matrix):
    runnable = set()
    for row in matrix.values():
        for case in [*(row[phase] for phase in PHASES), *row.get("windows", []), *row.get("macos", []), *row.get("shared", [])]:
            if case.startswith(("R:", "F:")):
                runnable.add(case)
            elif case.startswith("U:") and os.name == "posix":
                runnable.add(case)
            elif case.startswith("W:") and os.name == "nt":
                runnable.add(case)
            elif case.startswith("M:") and sys.platform == "darwin":
                runnable.add(case)
    return runnable


def flutter_passes(output, cases, root):
    def suite_key(path):
        # Dart's machine reporter can use forward slashes on Windows while
        # pathlib renders the same absolute suite path with backslashes.
        return os.path.normcase(os.path.abspath(path))

    selected = {}
    for case in cases:
        file, name = case[2:].split("#", 1)
        selected[(suite_key(root / "test" / file), name)] = case
    suites = {}
    tests = {}
    passed = set()
    for line in output.splitlines():
        if not line.startswith("{"):
            continue
        event = json.loads(line)
        match event.get("type"):
            case "suite":
                suite = event["suite"]
                suites[suite["id"]] = suite_key(suite["path"])
            case "testStart":
                test = event["test"]
                tests[test["id"]] = selected.get((suites.get(test["suiteID"]), test["name"]))
            case "testDone":
                if event["result"] == "success" and not event["skipped"] and not event["hidden"]:
                    case = tests.get(event["testID"])
                    if case:
                        passed.add(case)
    return passed


def run_cases(cases):
    rust = {case for case in cases if not case.startswith("F:")}
    flutter = cases - rust
    passed = set()
    failures = []
    if rust:
        env = os.environ.copy()
        extra = shlex.split(env.get("KEEPLUNE_CARGO_ARGS", ""))
        features = "vault_native/local-product,vault_application/autofill"
        if os.name == "nt":
            features += ",vault_native/windows-local-write"
        result = subprocess.run([
            "cargo", "test", *extra, "--workspace", "--lib", "--locked",
            "--features", features, "--", "--test-threads=1", "--exact",
            *sorted({case[2:] for case in rust}),
        ], cwd=ROOT, env=env, text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        if result.returncode:
            failures.append("Rust")
        rust_passed = set(RUST_PASS.findall(result.stdout))
        if result.returncode or any(case[2:] not in rust_passed for case in rust):
            # Direct stderr diagnostics must not split libtest's stdout
            # execution receipt. Preserve both streams when diagnosing failure.
            print(result.stdout, file=sys.stderr)
            print(result.stderr, file=sys.stderr)
        passed.update(case for case in rust if case[2:] in rust_passed)
    if flutter:
        paths = {case[2:].split("#", 1)[0] for case in flutter}
        names = {case.split("#", 1)[1] for case in flutter}
        selection = r"^(?:" + "|".join(re.escape(name) for name in sorted(names)) + ")$"
        root = ROOT / "apps/desktop"
        result = subprocess.run([
            shutil.which("fvm") or "fvm", "flutter", "test", "--no-pub", "--reporter", "json", "--name", selection,
            *("test/" + path for path in sorted(paths)),
        ], cwd=root, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        if result.returncode:
            failures.append("Flutter")
            for line in result.stdout.splitlines():
                if not line.startswith("{") or '"type":"error"' in line:
                    print(line, file=sys.stderr)
        passed.update(flutter_passes(result.stdout, flutter, root))
    return passed, failures


def report(matrix, runnable, passed):
    for group, row in matrix.items():
        cases = {phase: row[phase] for phase in PHASES}
        cases.update({f"windows[{i}]": case for i, case in enumerate(row.get("windows", ()))})
        cases.update({f"macos[{i}]": case for i, case in enumerate(row.get("macos", ()))})
        cases.update({f"shared[{i}]": case for i, case in enumerate(row.get("shared", ()))})
        print(f"{group} {row['label']}")
        for phase, case in cases.items():
            if case.startswith("-"):
                status = "N/A"
                case = case[1:]
            elif case not in runnable:
                status = "HOST PENDING"
            else:
                status = "PASS" if case in passed else "FAIL"
            print(f"  {phase}: {status} {case}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="check the manifest without executing tests")
    args = parser.parse_args()
    matrix = tomllib.loads(MANIFEST.read_text(encoding="utf-8"))
    issues = list(validate(matrix, ROOT))
    if issues:
        raise SystemExit("\n".join(issues))
    if args.check:
        print(f"V1 regression inventory: {len(matrix)} groups")
        return
    runnable = collect(matrix)
    passed, failures = run_cases(runnable)
    report(matrix, runnable, passed)
    if failures or passed != runnable:
        raise SystemExit("At least one applicable regression failed or did not execute")


if __name__ == "__main__":
    main()
