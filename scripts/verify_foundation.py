#!/usr/bin/env python3
"""Reproducible Foundation checks using synthetic credentials only."""
from pathlib import Path
from legacy_swift_sources import LEGACY_READ_SOURCE_SWIFT_ARGS
import os
import platform
import subprocess
import tempfile
import shlex
from contextlib import nullcontext
from verification_timing import VerificationTimeline, command_identity

ROOT = Path(__file__).resolve().parents[1]
TIMELINE = None


def run(*args: str, timeout: float | None = None) -> None:
    label, category = command_identity(args)
    if args[0] == "cargo" and args[1] != "fmt":
        # Optional per-process overrides; no machine proxy/mirror settings in the repo.
        extra = shlex.split(os.environ.get("KEEPLUNE_CARGO_ARGS", ""))
        args = (*args[:2], *extra, *args[2:])
    # Do not print injected Cargo config values or temporary fixture paths.
    print("+", label, flush=True)
    environment = os.environ.copy()
    if args[0] == "cargo" and args[1] == "test":
        # Independent cases share deliberately tight process-wide budgets.
        # Keep those cases deterministic; explicit concurrency inside each case
        # still runs normally. An intentional stress run may override this env.
        environment.setdefault("RUST_TEST_THREADS", "1")
    with TIMELINE.stage(label, category) if TIMELINE else nullcontext():
        subprocess.run(args, cwd=ROOT, check=True, timeout=timeout, env=environment)


def main() -> None:
    if os.environ.get("CARGO_TARGET_DIR"):
        raise SystemExit("Unset CARGO_TARGET_DIR: harness expects this checkout's target/.")
    run("python3", "scripts/verify_first_principle.py")
    run("python3", "scripts/verify_vendor.py")
    extra = shlex.split(os.environ.get("KEEPLUNE_CARGO_ARGS", ""))
    windows = platform.system() == "Windows"
    product_features = ["--features", "windows-local-write"] if windows else []
    with TIMELINE.stage("production dependency graph", "rust_graph") if TIMELINE else nullcontext():
        graph = subprocess.check_output([
            "cargo", "tree", *extra, "--locked", "-p", "vault_native",
            *product_features,
            "--edges", "normal", "--format", "{p} [{f}]",
        ], cwd=ROOT, encoding="utf-8")
        storage = [line for line in graph.splitlines() if "vault_storage v" in line]
        if windows:
            if not storage or not any("windows-transaction" in line for line in storage):
                raise SystemExit("Windows Release must include the local write transaction adapter")
            if "windows-write-acceptance" in graph or "windows-transaction-probe" in graph:
                raise SystemExit("Windows Release must exclude write acceptance and transaction probes")
        elif storage:
            raise SystemExit("Development local writer must not enter the production Native dependency graph")
    print("PASS: Native production graph excludes development features", flush=True)
    run("cargo", "fmt", "--all", "--", "--check")
    run("cargo", "test", "--workspace", "--locked")
    if windows:
        run("cargo", "test", "-p", "vault_native", "--features", "windows-local-write", "--locked")
        run("cargo", "test", "-p", "vault_storage", "--features", "windows-transaction-probe", "--locked")
    if platform.system() in ("Darwin", "Linux"):
        run("cargo", "test", "-p", "vault_storage", "--features", "dev-fixtures", "--locked")
        run("cargo", "test", "-p", "vault_storage", "--features", "authorized-storage", "--locked")
        run("cargo", "test", "-p", "vault_storage", "--features", "recovery-store", "--locked")
        run("cargo", "test", "-p", "vault_storage", "--features", "backup-store", "--locked")
        run("cargo", "clippy", "-p", "vault_storage", "--features", "recovery-store", "--all-targets", "--locked", "--", "-D", "warnings")
        run("cargo", "clippy", "-p", "vault_storage", "--features", "authorized-storage", "--all-targets", "--locked", "--", "-D", "warnings")
        run("cargo", "test", "-p", "vault_kdbx", "--features", "dev-fixtures", "--locked")
        run("cargo", "test", "-p", "vault_kdbx", "--features", "local-write", "--locked")
        run("cargo", "test", "-p", "vault_native", "--features", "local-product", "--locked")
        run("cargo", "test", "-p", "vault_native", "--features", "acceptance-storage-probe", "--locked")
    run("cargo", "test", "--manifest-path", "vendor/keepass/Cargo.toml",
        "--target-dir", "target/vendor-tests", "--lib", "keeplune", "--features", "save_kdbx4", "--locked")
    run("cargo", "test", "--manifest-path", "vendor/keepass/Cargo.toml",
        "--target-dir", "target/vendor-tests", "--lib", "custom_icon_fallback", "--features", "save_kdbx4", "--locked")
    run("cargo", "clippy", "--workspace", "--all-targets", "--all-features", "--locked", "--", "-D", "warnings")
    run("cargo", "build", "-p", "vault_native", "--release", "--locked", *product_features)
    if platform.system() != "Darwin":
        print("Swift harness not executed: requires macOS. Rust checks passed.")
        return
    run("python3", "scripts/verify_acceptance_probe.py", "--skip-tests")
    bridge_manifest = "foundation/fixture_bridge/Cargo.toml"
    bridge_target = str(ROOT / "target/fixture-bridge")
    run("cargo", "fmt", "--manifest-path", bridge_manifest, "--", "--check")
    run("cargo", "test", "--locked", "--manifest-path", bridge_manifest, "--target-dir", bridge_target)
    run("cargo", "clippy", "--locked", "--manifest-path", bridge_manifest, "--target-dir", bridge_target,
        "--all-targets", "--", "-D", "warnings")
    run("cargo", "build", "--locked", "--manifest-path", bridge_manifest, "--target-dir", bridge_target)
    with TIMELINE.stage("production archive symbols", "archive_check") if TIMELINE else nullcontext():
        symbols = subprocess.check_output(["nm", "-gU", str(ROOT / "target/release/libvault_native.a")],
                                          stderr=subprocess.DEVNULL, text=True)
        if any(symbol in symbols for symbol in ["_kltf_", "EditableKdbxCodec", "_kl_local_bind", "_kl_local_save", "_kl_backup_scope_", "_kl_copy_prepare", "_kl_copy_create"]):
            raise SystemExit("Development transaction symbols must not enter the product Native archive")
    print("PASS: Native product archive excludes development transaction bridge", flush=True)
    run("python3", "scripts/verify_local_product.py")
    run("python3", "scripts/verify_biometric_key_store.py")
    run("python3", "scripts/verify_biometric_key_store_bridge.py")
    run("python3", "scripts/verify_biometric_key_store_joint.py")
    with tempfile.TemporaryDirectory(prefix="keeplune-foundation-") as tmp:
        work = Path(tmp)
        fixture = work / "synthetic.kdbx"
        # One build check for this exact feature set; reuse its executable for
        # five synthetic fixtures instead of invoking Cargo five times.
        run("cargo", "build", "--locked", "-p", "vault_kdbx", "--features", "dev-fixtures",
            "--example", "make_fixture")
        fixture_tool = str(ROOT / "target/debug/examples/make_fixture")
        run(fixture_tool, str(fixture))
        storage_next = work / "storage-next.kdbx"
        run(fixture_tool, str(storage_next))
        run("cargo", "run", "--locked", "-p", "vault_storage", "--features", "dev-fixtures,authorized-storage",
            "--example", "storage_fault_harness", "--", str(fixture), str(storage_next))
        combo = work / "combo.kdbx"
        keyfile_only = work / "keyfile-only.kdbx"
        empty_combo = work / "empty-combo.kdbx"
        for path, mode in [(combo, "combo"), (keyfile_only, "keyfile-only"), (empty_combo, "empty-combo")]:
            run(fixture_tool, str(path), mode)
        run("swiftc", "-swift-version", "6", "-warnings-as-errors", "-parse-as-library",
            str(ROOT / "apps/desktop/macos/Runner/WindowGeometry.swift"),
            str(ROOT / "foundation/harness/window_geometry_smoke.swift"),
            "-o", str(work / "window-geometry"))
        run(str(work / "window-geometry"), timeout=8)
        include = str(ROOT / "crates/vault_native/include")
        source = str(ROOT / "foundation/harness/native_smoke.swift")
        chrome_origin = "https://chrome-fill.example.invalid"
        chrome_fixture = work / "Synthetic Chrome Login.kdbx"
        run("cargo", "build", "--locked", "-p", "vault_kdbx",
            "--features", "chrome-autofill-probe", "--example", "chrome_autofill_probe")
        run(str(ROOT / "target/debug/examples/chrome_autofill_probe"), "fixture",
            str(chrome_fixture), chrome_origin, timeout=60)
        run("swiftc", "-swift-version", "6", "-warnings-as-errors", "-parse-as-library",
            str(ROOT / "foundation/harness/chrome_autofill_smoke.swift"),
            "-I", include, str(ROOT / "target/release/libvault_native.a"),
            "-o", str(work / "chrome-autofill-abi"))
        run(str(work / "chrome-autofill-abi"), str(chrome_fixture), chrome_origin, timeout=60)
        run("swiftc", "-swift-version", "6", "-warnings-as-errors", "-parse-as-library",
            str(ROOT / "native/apple/AppPreferences.swift"), str(ROOT / "foundation/harness/preferences_smoke.swift"),
            "-I", include, str(ROOT / "target/release/libvault_native.a"),
            "-o", str(work / "preferences"))
        run(str(work / "preferences"), timeout=60)
        run("swiftc", "-swift-version", "6", "-warnings-as-errors", "-parse-as-library",
            str(ROOT / "native/apple/EntryMetadataStore.swift"), str(ROOT / "foundation/harness/entry_metadata_store_smoke.swift"),
            "-I", include, str(ROOT / "target/release/libvault_native.a"),
            "-o", str(work / "entry-metadata"))
        run(str(work / "entry-metadata"), timeout=60)
        run("swiftc", "-swift-version", "6", "-warnings-as-errors", "-parse-as-library",
            str(ROOT / "native/apple/SystemLockEvents.swift"), str(ROOT / "foundation/harness/system_lock_events_smoke.swift"),
            "-o", str(work / "system-lock-events"))
        run(str(work / "system-lock-events"), timeout=8)
        run("swiftc", "-swift-version", "6", "-warnings-as-errors", "-parse-as-library",
            str(ROOT / "native/apple/WebsiteLink.swift"), str(ROOT / "foundation/harness/website_link_smoke.swift"),
            "-I", str(ROOT / "crates/vault_native/include"),
            "-o", str(work / "website-link"))
        run(str(work / "website-link"), timeout=8)
        run("swiftc", "-swift-version", "6", "-warnings-as-errors", "-parse-as-library",
            str(ROOT / "native/apple/SecureInputLifecycle.swift"), str(ROOT / "foundation/harness/secure_input_lifecycle_smoke.swift"),
            "-o", str(work / "secure-input-lifecycle"))
        run(str(work / "secure-input-lifecycle"), timeout=8)
        run("swiftc", "-swift-version", "6", "-warnings-as-errors", "-parse-as-library",
            str(ROOT / "native/apple/FileAccess.swift"), str(ROOT / "native/apple/ProtectedClipboard.swift"),
            str(ROOT / "foundation/harness/protected_clipboard_smoke.swift"), "-o", str(work / "clipboard"))
        run(str(work / "clipboard"), timeout=45)
        # Link static Rust directly: extension-style packaging without Flutter symbols.
        run("swiftc", source, "-I", include, str(ROOT / "target/release/libvault_native.a"),
            "-o", str(work / "native-static"))
        run(str(work / "native-static"), str(fixture), str(combo), str(keyfile_only))
        # Also exercise the dynamic image used by a future Flutter bridge.
        run("swiftc", source, "-I", include, "-L", str(ROOT / "target/release"), "-lvault_native",
            "-Xlinker", "-rpath", "-Xlinker", str(ROOT / "target/release"),
            "-o", str(work / "native-dynamic"))
        run(str(work / "native-dynamic"), str(fixture), str(combo), str(keyfile_only))
        run("swiftc", "-swift-version", "6", "-warnings-as-errors", "-parse-as-library",
            str(ROOT / "native/apple/FileAccess.swift"), str(ROOT / "native/apple/ReadSourceBinding.swift"),
            *LEGACY_READ_SOURCE_SWIFT_ARGS,
            str(ROOT / "foundation/harness/file_access_smoke.swift"),
            "-I", include, str(ROOT / "target/release/libvault_native.a"), "-o", str(work / "file-access"))
        run(str(work / "file-access"), str(fixture), timeout=60)
        run("swiftc", "-swift-version", "6", "-warnings-as-errors", "-parse-as-library",
            str(ROOT / "native/apple/FileAccess.swift"), str(ROOT / "native/apple/WriteDirectoryAccess.swift"),
            str(ROOT / "foundation/harness/write_directory_smoke.swift"), "-o", str(work / "write-directory"))
        run(str(work / "write-directory"), timeout=60)
        run("swiftc", "-swift-version", "6", "-warnings-as-errors", "-parse-as-library",
            str(ROOT / "native/apple/FileAccess.swift"), str(ROOT / "native/apple/WriteDirectoryAccess.swift"),
            str(ROOT / "foundation/fixture_bridge/WriteTransactionBinding.swift"),
            str(ROOT / "foundation/harness/write_transaction_smoke.swift"),
            "-I", str(ROOT / "foundation/fixture_bridge/include"),
            str(ROOT / "target/fixture-bridge/debug/libkeeplune_fixture_bridge.a"),
            "-o", str(work / "write-transaction"))
        run(str(work / "write-transaction"), str(fixture), str(storage_next), timeout=60)
        run("swiftc", "-swift-version", "6", "-warnings-as-errors", "-parse-as-library",
            str(ROOT / "native/apple/FileAccess.swift"), str(ROOT / "native/apple/WriteDirectoryAccess.swift"),
            str(ROOT / "foundation/fixture_bridge/WriteTransactionBinding.swift"),
            str(ROOT / "foundation/harness/core_save_smoke.swift"),
            "-I", str(ROOT / "foundation/fixture_bridge/include"),
            str(ROOT / "target/fixture-bridge/debug/libkeeplune_fixture_bridge.a"),
            "-o", str(work / "core-save"))
        run(str(work / "core-save"), str(fixture), str(combo), str(keyfile_only), str(empty_combo), timeout=90)
        run("otool", "-L", str(work / "native-static"))


if __name__ == "__main__":
    TIMELINE = VerificationTimeline(ROOT / "target/verification-timings")
    try:
        main()
    except BaseException as error:
        TIMELINE.finish("interrupted" if isinstance(error, KeyboardInterrupt) else "failed")
        raise
    else:
        TIMELINE.finish("passed")

