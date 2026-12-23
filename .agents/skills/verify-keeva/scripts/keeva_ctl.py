#!/usr/bin/env python3
"""Local verification controller for Keeva (.agents/skills/verify-keeva)."""

from __future__ import annotations

import argparse
from datetime import datetime, timezone
import glob
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import secrets
import shlex
import shutil
import signal
import subprocess
import sys
import time
from typing import Any


ROOT = Path(__file__).resolve().parents[4]
VERIFY_ROOT = ROOT / "target" / "verify-keeva"
RUNS_ROOT = VERIFY_ROOT / "runs"
EVIDENCE_ROOT = VERIFY_ROOT / "evidence"
RUN_ID_RE = re.compile(r"^[A-Za-z0-9._-]+$")
REDACT_B64_RE = re.compile(
    r"(--dart-define=(?:SYNTHETIC_VAULT_B64|COMPOUND_FIXTURE_B64)=)\S+"
)
DEFAULT_LATIN_FONT = "/System/Library/Fonts/SFNS.ttf"
DEFAULT_HAN_GLOB = (
    "/System/Library/AssetsV2/com_apple_MobileAsset_Font*/"
    "*.asset/AssetData/PingFang.ttc"
)
APP_KEEPASSXC = Path("/Applications/KeePassXC.app/Contents/MacOS/keepassxc-cli")
CACHE_KEEPASSXC = (
    Path.home()
    / ".cache"
    / "keeva"
    / "tools"
    / "keepassxc"
    / "KeePassXC.app"
    / "Contents"
    / "MacOS"
    / "keepassxc-cli"
)

FEATURES: dict[str, dict[str, Any]] = {
    "unlock-and-vault-access": {
        "shots": [
            ("test_shots/access_shots_test.dart", "unlock-quick"),
            ("test_shots/access_shots_test.dart", "unlock-current-read-only"),
        ],
        "flutter_tests": [
            "test/access_interaction_test.dart",
            "test/unlock_page_test.dart",
        ],
        "cargo_tests": [
            ["-p", "keeva_core", "--test", "access"],
        ],
    },
    "workspace-browse-and-search": {
        "shots": [
            ("test_shots/workspace_shots_test.dart", "正式工作区空库、读取失败、搜索、只读"),
        ],
        "flutter_tests": [
            "test/phase1_workspace_test.dart",
            "test/reader_media_test.dart",
        ],
        "cargo_tests": [
            ["-p", "keeva_core", "--test", "flow"],
        ],
    },
    "entry-draft-and-structure": {
        "shots": [
            ("test_shots/workspace_write_shots_test.dart", "新建模板、分组和恢复 / light"),
        ],
        "flutter_tests": [
            "test/phase1_draft_settings_test.dart",
        ],
        "cargo_tests": [
            ["-p", "keeva_core", "--test", "flow", "save"],
        ],
    },
    "password-generator-and-settings": {
        "shots": [
            ("test_shots/settings_shots_test.dart", "设置分类 / desktop"),
            ("test_shots/workspace_shots_test.dart", "独立密码生成器桌面和手机 / light"),
        ],
        "flutter_tests": [
            "test/generator_test.dart",
            "test/app_settings_test.dart",
        ],
        "cargo_tests": [],
    },
    "remote-sources-and-offline-cache": {
        "shots": [
            (
                "test_shots/remote_sources_shots_test.dart",
                "远端入口：解锁页与选择器 / desktop-ocean-light",
            ),
        ],
        "flutter_tests": [
            "test/remote_sources_test.dart",
        ],
        "cargo_tests": [
            ["-p", "keeva_core", "--test", "flow", "remote_sources"],
        ],
    },
}


def now_iso() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def generate_run_id() -> str:
    stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    return f"{stamp}-{secrets.token_hex(3)}"


def validate_run_id(run_id: str) -> str:
    if not RUN_ID_RE.fullmatch(run_id) or run_id in {".", ".."}:
        raise ValueError(
            f"Invalid --run-id {run_id!r}; expected [A-Za-z0-9._-]+."
        )
    return run_id


def sanitize_text(text: str) -> str:
    return REDACT_B64_RE.sub(r"\1<REDACTED_SYNTHETIC_B64>", text)


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(65536), b""):
            digest.update(chunk)
    return digest.hexdigest()


def run_dirs(run_id: str) -> tuple[Path, Path, Path]:
    run_base = RUNS_ROOT / run_id
    scratch = run_base / "scratch"
    evidence = EVIDENCE_ROOT / run_id
    return run_base, scratch, evidence


def manifest_path_for(run_id: str) -> Path:
    return RUNS_ROOT / run_id / "scratch" / "manifest.json"


def load_manifest(run_id: str) -> dict[str, Any]:
    path = manifest_path_for(run_id)
    if not path.is_file():
        raise FileNotFoundError(f"Manifest not found for run-id {run_id}: {path}")
    return json.loads(path.read_text(encoding="utf-8"))


def save_manifest(run_id: str, manifest: dict[str, Any]) -> None:
    path = manifest_path_for(run_id)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )


def resolve_cargo_args() -> list[str]:
    raw = os.environ.get("CARGO_ARGS") or os.environ.get("KEEVA_CARGO_ARGS") or ""
    return shlex.split(raw) if raw.strip() else []


def _cmd_ok(cmd: list[str]) -> bool:
    try:
        proc = subprocess.run(
            cmd,
            cwd=ROOT,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=10,
            check=False,
        )
        return proc.returncode == 0
    except (OSError, subprocess.SubprocessError):
        return False


def resolve_flutter_dart() -> tuple[list[str], list[str]]:
    if os.environ.get("FLUTTER") and os.environ.get("DART"):
        return shlex.split(os.environ["FLUTTER"]), shlex.split(os.environ["DART"])
    if shutil.which("fenv"):
        if _cmd_ok(["fenv", "exec", "--help"]):
            return ["fenv", "exec", "flutter"], ["fenv", "exec", "dart"]
        try:
            proc = subprocess.run(
                ["fenv", "which", "flutter"],
                cwd=ROOT,
                capture_output=True,
                text=True,
                timeout=10,
                check=False,
            )
            if proc.returncode == 0 and proc.stdout.strip():
                flutter_bin = proc.stdout.strip()
                dart_proc = subprocess.run(
                    ["fenv", "which", "dart"],
                    cwd=ROOT,
                    capture_output=True,
                    text=True,
                    timeout=10,
                    check=False,
                )
                dart_bin = (
                    dart_proc.stdout.strip()
                    if dart_proc.returncode == 0 and dart_proc.stdout.strip()
                    else "dart"
                )
                return [flutter_bin], [dart_bin]
        except (OSError, subprocess.SubprocessError):
            pass
    return ["flutter"], ["dart"]


def resolve_fonts() -> tuple[str, str]:
    latin = os.environ.get("SHOT_FONT_LATIN") or DEFAULT_LATIN_FONT
    han = os.environ.get("SHOT_FONT_HAN") or ""
    if not han:
        matches = sorted(glob.glob(DEFAULT_HAN_GLOB))
        han = matches[0] if matches else ""
    return latin, han


def resolve_keepassxc_cli() -> str | None:
    override = os.environ.get("KEEVA_KEEPASSXC_CLI")
    if override is not None:
        p = Path(override)
        return str(p.resolve()) if override.strip() and p.is_file() and os.access(p, os.X_OK) else None
    found = shutil.which("keepassxc-cli")
    if found:
        return str(Path(found).resolve())
    for candidate in (APP_KEEPASSXC, CACHE_KEEPASSXC):
        if candidate.is_file() and os.access(candidate, os.X_OK):
            return str(candidate.resolve())
    return None


def git_head() -> str:
    try:
        proc = subprocess.run(
            ["git", "rev-parse", "HEAD"],
            cwd=ROOT,
            capture_output=True,
            text=True,
            timeout=5,
            check=False,
        )
        return proc.stdout.strip() if proc.returncode == 0 else "unknown"
    except (OSError, subprocess.SubprocessError):
        return "unknown"


def _pid_alive(pid: int) -> bool:
    if pid <= 0:
        return False
    try:
        os.kill(pid, 0)
        return True
    except PermissionError:
        return True
    except OSError:
        return False


def _kill_pid(pid: int, timeout_sec: float = 3.0) -> str:
    if not _pid_alive(pid):
        return "already_exited"
    try:
        os.killpg(pid, signal.SIGTERM)
    except OSError:
        try:
            os.kill(pid, signal.SIGTERM)
        except OSError:
            return "already_exited"
    deadline = time.monotonic() + timeout_sec
    while time.monotonic() < deadline:
        if not _pid_alive(pid):
            return "terminated"
        time.sleep(0.1)
    try:
        os.killpg(pid, signal.SIGKILL)
    except OSError:
        try:
            os.kill(pid, signal.SIGKILL)
        except OSError:
            return "terminated"
    return "killed"


def _record_pid(run_id: str | None, pid: int, add: bool) -> None:
    if not run_id:
        return
    path = manifest_path_for(run_id)
    if not path.is_file():
        return
    manifest = json.loads(path.read_text(encoding="utf-8"))
    pids = list(manifest.get("pids", []))
    if add:
        if pid not in pids:
            pids.append(pid)
    else:
        pids = [item for item in pids if item != pid]
    manifest["pids"] = pids
    save_manifest(run_id, manifest)


def run_tracked(
    cmd: list[str],
    *,
    cwd: Path = ROOT,
    env: dict[str, str] | None = None,
    run_id: str | None = None,
) -> tuple[int, str, float]:
    started = time.monotonic()
    merged_env = os.environ.copy()
    if env:
        merged_env.update(env)
    proc = subprocess.Popen(
        cmd,
        cwd=cwd,
        env=merged_env,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        encoding="utf-8",
        errors="replace",
        start_new_session=True,
    )
    _record_pid(run_id, proc.pid, add=True)
    try:
        output, _ = proc.communicate()
        returncode = proc.returncode
    except BaseException:
        _kill_pid(proc.pid)
        raise
    finally:
        _record_pid(run_id, proc.pid, add=False)
    elapsed = round(time.monotonic() - started, 3)
    return returncode, sanitize_text(output or ""), elapsed


def append_log(log_path: Path, cmd: list[str], rc: int, elapsed: float, output: str) -> None:
    log_path.parent.mkdir(parents=True, exist_ok=True)
    header = (
        f"=== {now_iso()} | exit={rc} | elapsed={elapsed}s ===\n"
        f"$ {sanitize_text(shlex.join(cmd))}\n"
    )
    with log_path.open("a", encoding="utf-8") as handle:
        handle.write(header)
        handle.write(output)
        if output and not output.endswith("\n"):
            handle.write("\n")
        handle.write("\n")


def collect_pngs(shots_dir: Path, since_epoch: float | None = None) -> list[dict[str, Any]]:
    if not shots_dir.is_dir():
        return []
    entries: list[dict[str, Any]] = []
    for path in sorted(shots_dir.glob("*.png")):
        stat = path.stat()
        if since_epoch is not None and stat.st_mtime < since_epoch:
            continue
        entries.append(
            {
                "path": path.relative_to(ROOT).as_posix()
                if path.resolve().is_relative_to(ROOT.resolve())
                else str(path),
                "bytes": stat.st_size,
                "sha256": sha256_file(path),
            }
        )
    return entries


def check_active_keeva() -> dict[str, Any]:
    try:
        proc = subprocess.run(
            ["pgrep", "-lf", "Keeva.app/Contents/MacOS/Keeva"],
            capture_output=True,
            text=True,
            timeout=5,
            check=False,
        )
        if proc.returncode == 0:
            lines = [line.strip() for line in proc.stdout.splitlines() if line.strip()]
            return {"status": "running", "count": len(lines)}
        if proc.returncode == 1:
            return {"status": "not_running", "count": 0}
        return {"status": "unknown_in_sandbox", "detail": (proc.stderr or proc.stdout).strip()[:200]}
    except (OSError, subprocess.SubprocessError) as error:
        return {"status": "unknown_in_sandbox", "detail": type(error).__name__}


def cmd_launch(args: argparse.Namespace) -> int:
    run_id = validate_run_id(args.run_id) if args.run_id else generate_run_id()
    run_base, scratch, evidence = run_dirs(run_id)
    scratch.mkdir(parents=True, exist_ok=True)
    evidence.mkdir(parents=True, exist_ok=True)

    synthetic_vault = scratch / "synthetic.kdbx"
    compound_fixture = scratch / "with-key.kdbx"
    cargo_args = resolve_cargo_args()

    manifest: dict[str, Any] = {
        "run_id": run_id,
        "created_at": now_iso(),
        "git_head": git_head(),
        "run_dir": run_base.relative_to(ROOT).as_posix(),
        "scratch_dir": scratch.relative_to(ROOT).as_posix(),
        "evidence_dir": evidence.relative_to(ROOT).as_posix(),
        "synthetic_vault": synthetic_vault.relative_to(ROOT).as_posix(),
        "compound_fixture": compound_fixture.relative_to(ROOT).as_posix(),
        "pids": [],
        "fixtures": {},
    }
    save_manifest(run_id, manifest)

    gen_cmd = [
        "cargo",
        "run",
        *cargo_args,
        "--locked",
        "-q",
        "-p",
        "keeva_platform",
        "--example",
        "synthetic_vault",
        "--",
        str(synthetic_vault),
        str(compound_fixture),
    ]
    rc, output, elapsed = run_tracked(gen_cmd, run_id=run_id)
    if rc != 0:
        sys.stderr.write(f"Failed to generate synthetic fixtures (exit {rc}):\n{output}\n")
        return rc

    signing_synced = False
    if not args.skip_signing_sync:
        sync_cmd = [sys.executable, "-B", "tools/macos/sync_signing.py"]
        sync_rc, sync_out, _ = run_tracked(sync_cmd, run_id=run_id)
        if sync_rc != 0:
            sys.stderr.write(f"Failed to sync macOS signing (exit {sync_rc}):\n{sync_out}\n")
            return sync_rc
        signing_synced = True

    fixtures_info: dict[str, Any] = {}
    for label, path in (
        ("synthetic_vault", synthetic_vault),
        ("compound_fixture", compound_fixture),
    ):
        if not path.is_file() or path.stat().st_size == 0:
            sys.stderr.write(f"Missing or empty synthetic fixture: {path}\n")
            return 1
        fixtures_info[label] = {
            "path": path.relative_to(ROOT).as_posix(),
            "bytes": path.stat().st_size,
            "sha256": sha256_file(path),
        }

    manifest["fixtures"] = fixtures_info
    manifest["signing_synced"] = signing_synced
    manifest["launch_elapsed_sec"] = elapsed
    save_manifest(run_id, manifest)

    launch_record = {
        "ok": True,
        "run_id": run_id,
        "created_at": manifest["created_at"],
        "git_head": manifest["git_head"],
        "scratch_dir": manifest["scratch_dir"],
        "evidence_dir": manifest["evidence_dir"],
        "fixtures": fixtures_info,
        "signing_synced": signing_synced,
        "launch_elapsed_sec": elapsed,
    }
    (evidence / "launch.json").write_text(
        json.dumps(launch_record, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    print(json.dumps(launch_record, ensure_ascii=False, indent=2))
    return 0


def cmd_doctor(args: argparse.Namespace) -> int:
    run_id = validate_run_id(args.run_id)
    _, scratch, evidence = run_dirs(run_id)
    checks: dict[str, Any] = {}
    primary_ok = True

    os_name = platform.system()
    arch = platform.machine()
    checks["platform"] = {"os": os_name, "arch": arch, "ok": os_name == "Darwin"}
    if not checks["platform"]["ok"]:
        primary_ok = False

    tools_status: dict[str, bool] = {}
    for tool in ("fenv", "flutter", "dart", "cargo", "python3", "node", "xcodebuild"):
        tools_status[tool] = shutil.which(tool) is not None
    checks["tools"] = tools_status
    for required in ("flutter", "dart", "cargo", "python3", "xcodebuild"):
        if not tools_status[required]:
            primary_ok = False

    keepassxc = resolve_keepassxc_cli()
    checks["keepassxc_cli"] = {"available": keepassxc is not None, "path": keepassxc}

    latin, han = resolve_fonts()
    latin_ok = Path(latin).is_file()
    han_ok = bool(han) and Path(han).is_file()
    checks["fonts"] = {
        "latin": latin,
        "latin_exists": latin_ok,
        "han": han,
        "han_exists": han_ok,
        "ok": latin_ok and han_ok,
    }
    if not checks["fonts"]["ok"]:
        primary_ok = False

    head = git_head()
    manifest_file = scratch / "manifest.json"
    if not manifest_file.is_file():
        checks["manifest"] = {"exists": False, "path": str(manifest_file), "ok": False}
        primary_ok = False
    else:
        manifest = json.loads(manifest_file.read_text(encoding="utf-8"))
        head_match = manifest.get("git_head") == head
        checks["manifest"] = {
            "exists": True,
            "git_head": head,
            "manifest_git_head": manifest.get("git_head"),
            "git_head_match": head_match,
            "ok": head_match,
        }
        if not head_match:
            primary_ok = False

        fixtures_report: dict[str, Any] = {}
        target_root = (ROOT / "target").resolve()
        for label in ("synthetic_vault", "compound_fixture"):
            meta = manifest.get("fixtures", {}).get(label)
            if not meta:
                fixtures_report[label] = {"ok": False, "reason": "missing_metadata"}
                primary_ok = False
                continue
            fpath = (ROOT / meta["path"]).resolve()
            in_target = fpath.is_relative_to(target_root)
            exists = fpath.is_file()
            size = fpath.stat().st_size if exists else 0
            actual_sha = sha256_file(fpath) if exists else ""
            sha_ok = exists and actual_sha == meta.get("sha256")
            item_ok = in_target and exists and size > 0 and sha_ok
            fixtures_report[label] = {
                "path": meta["path"],
                "inside_repo_target": in_target,
                "exists": exists,
                "bytes": size,
                "sha256_match": sha_ok,
                "ok": item_ok,
            }
            if not item_ok:
                primary_ok = False
        checks["fixtures"] = fixtures_report

        stranded = [pid for pid in manifest.get("pids", []) if _pid_alive(pid)]
        checks["stranded_pids"] = {"pids": stranded, "ok": len(stranded) == 0}
        if stranded:
            primary_ok = False

    evidence_exists = evidence.is_dir()
    checks["evidence_dir"] = {
        "path": evidence.relative_to(ROOT).as_posix(),
        "exists": evidence_exists,
        "ok": evidence_exists,
    }
    if not evidence_exists:
        primary_ok = False

    checks["active_keeva_app"] = check_active_keeva()

    report = {
        "ok": primary_ok,
        "run_id": run_id,
        "checked_at": now_iso(),
        "checks": checks,
    }
    rendered = json.dumps(report, ensure_ascii=False, indent=2) + "\n"
    if args.out:
        out_path = Path(args.out)
        if not out_path.is_absolute():
            out_path = ROOT / out_path
        out_path.parent.mkdir(parents=True, exist_ok=True)
        out_path.write_text(rendered, encoding="utf-8")
    sys.stdout.write(rendered)
    return 0 if primary_ok else 1


def cmd_drive(args: argparse.Namespace) -> int:
    run_id = validate_run_id(args.run_id)
    feature = args.feature
    if feature not in FEATURES:
        raise ValueError(f"Unknown feature {feature!r}; choices: {sorted(FEATURES)}")
    manifest = load_manifest(run_id)
    _, _, evidence = run_dirs(run_id)
    evidence.mkdir(parents=True, exist_ok=True)
    shots_dir = evidence / "shots"
    spec = FEATURES[feature]

    with_ui = args.with_ui
    with_shots = args.with_shots or args.full_shots
    with_tests = args.with_tests
    if not (with_ui or with_shots or with_tests):
        with_ui = True
        with_shots = True
        with_tests = True

    cargo_args = resolve_cargo_args()
    flutter_cmd, _ = resolve_flutter_dart()
    latin, han = resolve_fonts()
    if with_shots and (not Path(latin).is_file() or not han or not Path(han).is_file()):
        sys.stderr.write("Missing SFNS.ttf or PingFang.ttc for shots.\n")
        return 1

    synthetic_vault = ROOT / manifest["fixtures"]["synthetic_vault"]["path"]
    compound_fixture = ROOT / manifest["fixtures"]["compound_fixture"]["path"]

    steps: list[dict[str, Any]] = []
    overall_ok = True
    drive_started_epoch = time.time() - 1.0

    if with_ui:
        ui_log = evidence / f"{feature}-test-ui.log"
        ui_cmd = [
            "make",
            "test-ui",
            f"SYNTHETIC_VAULT={synthetic_vault}",
            f"COMPOUND_FIXTURE={compound_fixture}",
        ]
        if cargo_args:
            ui_cmd.append(f"CARGO_ARGS={' '.join(cargo_args)}")
        rc, out, elapsed = run_tracked(ui_cmd, run_id=run_id)
        append_log(ui_log, ui_cmd, rc, elapsed, out)
        steps.append(
            {
                "kind": "test-ui",
                "cmd": sanitize_text(shlex.join(ui_cmd)),
                "exit_code": rc,
                "elapsed_sec": elapsed,
                "log": ui_log.relative_to(ROOT).as_posix(),
            }
        )
        if rc != 0:
            overall_ok = False

    if with_shots:
        shots_dir.mkdir(parents=True, exist_ok=True)
        shots_log = evidence / f"{feature}-shots.log"
        if args.full_shots:
            s_cmd = [
                "make",
                "shots",
                f"SHOTS_DIR={shots_dir}",
                f"SHOT_FONT_LATIN={latin}",
                f"SHOT_FONT_HAN={han}",
            ]
            rc, out, elapsed = run_tracked(s_cmd, run_id=run_id)
            append_log(shots_log, s_cmd, rc, elapsed, out)
            steps.append(
                {
                    "kind": "shots-full",
                    "cmd": shlex.join(s_cmd),
                    "exit_code": rc,
                    "elapsed_sec": elapsed,
                    "log": shots_log.relative_to(ROOT).as_posix(),
                }
            )
            if rc != 0:
                overall_ok = False
        else:
            for test_file, plain_name in spec["shots"]:
                s_cmd = [
                    *flutter_cmd,
                    "test",
                    test_file,
                    "--plain-name",
                    plain_name,
                    f"--dart-define=SHOTS_DIR={shots_dir}",
                    f"--dart-define=FONT_LATIN={latin}",
                    f"--dart-define=FONT_HAN={han}",
                ]
                rc, out, elapsed = run_tracked(
                    s_cmd, cwd=ROOT / "app", run_id=run_id
                )
                append_log(shots_log, s_cmd, rc, elapsed, out)
                steps.append(
                    {
                        "kind": "shots-targeted",
                        "cmd": shlex.join(s_cmd),
                        "exit_code": rc,
                        "elapsed_sec": elapsed,
                        "log": shots_log.relative_to(ROOT).as_posix(),
                    }
                )
                if rc != 0:
                    overall_ok = False

    if with_tests:
        tests_log = evidence / f"{feature}-tests.log"
        if spec["flutter_tests"]:
            f_cmd = [*flutter_cmd, "test", *spec["flutter_tests"]]
            rc, out, elapsed = run_tracked(f_cmd, cwd=ROOT / "app", run_id=run_id)
            append_log(tests_log, f_cmd, rc, elapsed, out)
            steps.append(
                {
                    "kind": "flutter-test",
                    "cmd": shlex.join(f_cmd),
                    "exit_code": rc,
                    "elapsed_sec": elapsed,
                    "log": tests_log.relative_to(ROOT).as_posix(),
                }
            )
            if rc != 0:
                overall_ok = False
        for c_args in spec["cargo_tests"]:
            c_cmd = ["cargo", "test", *cargo_args, "--locked", *c_args]
            rc, out, elapsed = run_tracked(c_cmd, run_id=run_id)
            append_log(tests_log, c_cmd, rc, elapsed, out)
            steps.append(
                {
                    "kind": "cargo-test",
                    "cmd": shlex.join(c_cmd),
                    "exit_code": rc,
                    "elapsed_sec": elapsed,
                    "log": tests_log.relative_to(ROOT).as_posix(),
                }
            )
            if rc != 0:
                overall_ok = False

    pngs = collect_pngs(shots_dir, since_epoch=drive_started_epoch) if with_shots else []
    if with_shots and overall_ok and not pngs:
        overall_ok = False

    proof = {
        "ok": overall_ok,
        "run_id": run_id,
        "feature": feature,
        "recorded_at": now_iso(),
        "git_head": manifest.get("git_head"),
        "steps": steps,
        "screenshots": pngs,
    }
    proof_path = evidence / f"{feature}-proof.json"
    proof_path.write_text(
        json.dumps(proof, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    print(json.dumps(proof, ensure_ascii=False, indent=2))
    return 0 if overall_ok else 1


def cmd_shots(args: argparse.Namespace) -> int:
    run_id = validate_run_id(args.run_id)
    _, _, evidence = run_dirs(run_id)
    evidence.mkdir(parents=True, exist_ok=True)
    shots_dir = (ROOT / "target" / "shots") if args.default_shots_dir else (evidence / "shots")
    shots_dir.mkdir(parents=True, exist_ok=True)
    latin, han = resolve_fonts()
    if not Path(latin).is_file() or not han or not Path(han).is_file():
        sys.stderr.write("Missing SFNS.ttf or PingFang.ttc for shots.\n")
        return 1

    log_path = evidence / "shots.log"
    started_epoch = time.time() - 1.0
    if args.file:
        flutter_cmd, _ = resolve_flutter_dart()
        cmd = [*flutter_cmd, "test", args.file]
        if args.name:
            cmd.extend(["--plain-name", args.name])
        cmd.extend(
            [
                f"--dart-define=SHOTS_DIR={shots_dir}",
                f"--dart-define=FONT_LATIN={latin}",
                f"--dart-define=FONT_HAN={han}",
            ]
        )
        rc, out, elapsed = run_tracked(cmd, cwd=ROOT / "app", run_id=run_id)
    else:
        cmd = [
            "make",
            "shots",
            f"SHOTS_DIR={shots_dir}",
            f"SHOT_FONT_LATIN={latin}",
            f"SHOT_FONT_HAN={han}",
        ]
        rc, out, elapsed = run_tracked(cmd, run_id=run_id)

    append_log(log_path, cmd, rc, elapsed, out)
    pngs = collect_pngs(shots_dir, since_epoch=started_epoch)
    ok = rc == 0 and len(pngs) > 0 and all(item["bytes"] > 0 for item in pngs)
    result = {
        "ok": ok,
        "run_id": run_id,
        "shots_dir": shots_dir.relative_to(ROOT).as_posix(),
        "exit_code": rc,
        "elapsed_sec": elapsed,
        "png_count": len(pngs),
        "log": log_path.relative_to(ROOT).as_posix(),
    }
    print(json.dumps(result, ensure_ascii=False, indent=2))
    return 0 if ok else 1


def cmd_secondary(args: argparse.Namespace) -> int:
    run_id = validate_run_id(args.run_id)
    _, _, evidence = run_dirs(run_id)
    evidence.mkdir(parents=True, exist_ok=True)
    target_map = {
        "swift": "test-swift",
        "extension": "test-extension",
        "interop": "test-interop",
    }
    make_target = target_map[args.surface]
    cargo_args = resolve_cargo_args()
    cmd = ["make", make_target]
    if cargo_args and args.surface in {"extension", "interop"}:
        cmd.append(f"CARGO_ARGS={' '.join(cargo_args)}")
    log_path = evidence / f"secondary-{args.surface}.log"
    rc, out, elapsed = run_tracked(cmd, run_id=run_id)
    append_log(log_path, cmd, rc, elapsed, out)
    result = {
        "ok": rc == 0,
        "run_id": run_id,
        "surface": args.surface,
        "make_target": make_target,
        "exit_code": rc,
        "elapsed_sec": elapsed,
        "log": log_path.relative_to(ROOT).as_posix(),
    }
    print(json.dumps(result, ensure_ascii=False, indent=2))
    return 0 if rc == 0 else 1


def cmd_cleanup(args: argparse.Namespace) -> int:
    run_id = validate_run_id(args.run_id)
    run_base, scratch, evidence = run_dirs(run_id)
    pid_actions: dict[str, str] = {}
    manifest_file = scratch / "manifest.json"
    if manifest_file.is_file():
        manifest = json.loads(manifest_file.read_text(encoding="utf-8"))
        for pid in manifest.get("pids", []):
            pid_actions[str(pid)] = _kill_pid(int(pid))

    if run_base.exists():
        shutil.rmtree(run_base)

    evidence_files: list[str] = []
    if evidence.is_dir():
        evidence_files = sorted(
            path.relative_to(ROOT).as_posix()
            for path in evidence.rglob("*")
            if path.is_file()
        )

    result = {
        "ok": (not run_base.exists()) and evidence.is_dir(),
        "run_id": run_id,
        "scratch_removed": not run_base.exists(),
        "evidence_dir": evidence.relative_to(ROOT).as_posix(),
        "evidence_exists": evidence.is_dir(),
        "evidence_file_count": len(evidence_files),
        "evidence_files": evidence_files,
        "pid_actions": pid_actions,
    }
    print(json.dumps(result, ensure_ascii=False, indent=2))
    return 0 if result["ok"] else 1


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Keeva local verification helper (synthetic vaults only)."
    )
    sub = parser.add_subparsers(dest="command", required=True)

    p_launch = sub.add_parser("launch", help="Generate isolated synthetic fixtures and manifest.")
    p_launch.add_argument("--run-id", help="Optional run identifier [A-Za-z0-9._-]+.")
    p_launch.add_argument(
        "--skip-signing-sync",
        action="store_true",
        help="Skip running tools/macos/sync_signing.py.",
    )
    p_launch.set_defaults(func=cmd_launch)

    p_doctor = sub.add_parser("doctor", help="Read-only readiness check for a verification run.")
    p_doctor.add_argument("--run-id", required=True)
    p_doctor.add_argument("--out", help="Optional output path for the JSON report.")
    p_doctor.set_defaults(func=cmd_doctor)

    p_drive = sub.add_parser("drive", help="Run a mapped feature verification flow.")
    p_drive.add_argument("--run-id", required=True)
    p_drive.add_argument("--feature", required=True, choices=sorted(FEATURES))
    p_drive.add_argument("--with-ui", action="store_true", help="Run make test-ui on macOS.")
    p_drive.add_argument(
        "--with-shots",
        action="store_true",
        help="Run targeted visual proof screenshots for this feature.",
    )
    p_drive.add_argument(
        "--full-shots",
        action="store_true",
        help="Run full make shots into evidence shots dir.",
    )
    p_drive.add_argument(
        "--with-tests",
        action="store_true",
        help="Run mapped Flutter widget and Rust core tests.",
    )
    p_drive.set_defaults(func=cmd_drive)

    p_shots = sub.add_parser("shots", help="Run make shots or a targeted test_shots file.")
    p_shots.add_argument("--run-id", required=True)
    p_shots.add_argument("--file", help="Path under app/ (e.g. test_shots/access_shots_test.dart).")
    p_shots.add_argument("--name", help="Optional --plain-name filter.")
    p_shots.add_argument(
        "--default-shots-dir",
        action="store_true",
        help="Write PNGs to target/shots instead of evidence/<run-id>/shots.",
    )
    p_shots.set_defaults(func=cmd_shots)

    p_sec = sub.add_parser("secondary", help="Run secondary test surface via Makefile.")
    p_sec.add_argument("--run-id", required=True)
    p_sec.add_argument("--surface", required=True, choices=("swift", "extension", "interop"))
    p_sec.set_defaults(func=cmd_secondary)

    p_clean = sub.add_parser("cleanup", help="Stop tracked PIDs and delete scratch only.")
    p_clean.add_argument("--run-id", required=True)
    p_clean.set_defaults(func=cmd_cleanup)

    return parser


def main() -> int:
    parser = build_parser()
    args = parser.parse_args()
    try:
        return int(args.func(args))
    except (ValueError, FileNotFoundError) as error:
        sys.stderr.write(f"error: {error}\n")
        return 1


if __name__ == "__main__":
    sys.exit(main())
