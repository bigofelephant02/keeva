#!/usr/bin/env python3
"""Reproducible Foundation checks using synthetic credentials only."""
from pathlib import Path
import os
import platform
import subprocess
import tempfile
import shlex

ROOT = Path(__file__).resolve().parents[1]


def run(*args: str, timeout: float | None = None) -> None:
    if args[0] == "cargo" and args[1] != "fmt":
        # Optional per-process overrides; no machine proxy/mirror settings in the repo.
        extra = shlex.split(os.environ.get("KEEPLUNE_CARGO_ARGS", ""))
        args = (*args[:2], *extra, *args[2:])
    print("+", " ".join(args), flush=True)
    environment = os.environ.copy()
    if args[0] == "cargo" and args[1] == "test":
        # Independent cases share deliberately tight process-wide budgets.
        # Keep those cases deterministic; explicit concurrency inside each case
        # still runs normally. An intentional stress run may override this env.
        environment.setdefault("RUST_TEST_THREADS", "1")
    subprocess.run(args, cwd=ROOT, check=True, timeout=timeout, env=environment)


def main() -> None:
    if os.environ.get("CARGO_TARGET_DIR"):
        raise SystemExit("Unset CARGO_TARGET_DIR: harness expects this checkout's target/.")
    run("python3", "scripts/verify_vendor.py")
    extra = shlex.split(os.environ.get("KEEPLUNE_CARGO_ARGS", ""))
    graph = subprocess.check_output(["cargo", "tree", *extra, "--locked", "-p", "vault_native", "--edges", "normal"], cwd=ROOT, text=True)
    if "vault_storage" in graph:
        raise SystemExit("Development local writer must not enter the production Native dependency graph")
    print("PASS: Native production graph excludes development local writer", flush=True)
    run("cargo", "fmt", "--all", "--", "--check")
    run("cargo", "test", "--workspace", "--locked")
    if platform.system() in ("Darwin", "Linux"):
        run("cargo", "test", "-p", "vault_storage", "--features", "dev-fixtures", "--locked")
        run("cargo", "test", "-p", "vault_storage", "--features", "authorized-storage", "--locked")
        run("cargo", "test", "-p", "vault_storage", "--features", "copy-upgrade", "--locked")
        run("cargo", "test", "-p", "vault_storage", "--features", "recovery-store", "--locked")
        run("cargo", "test", "-p", "vault_storage", "--features", "backup-store", "--locked")
        run("cargo", "clippy", "-p", "vault_storage", "--features", "recovery-store", "--all-targets", "--locked", "--", "-D", "warnings")
        run("cargo", "clippy", "-p", "vault_storage", "--features", "authorized-storage", "--all-targets", "--locked", "--", "-D", "warnings")
        run("cargo", "test", "-p", "vault_kdbx", "--features", "dev-fixtures", "--locked")
        run("cargo", "test", "-p", "vault_kdbx", "--features", "local-write", "--locked")
        run("cargo", "test", "-p", "vault_application", "--features", "copy-upgrade", "--locked")
        run("cargo", "test", "-p", "vault_kdbx", "--features", "copy-upgrade", "--locked")
        run("cargo", "test", "-p", "vault_native", "--features", "local-product", "--locked")
        run("cargo", "test", "-p", "vault_native", "--features", "copy-product", "--locked")
        run("cargo", "test", "-p", "vault_native", "--features", "acceptance-storage-probe", "--locked")
    run("cargo", "test", "--manifest-path", "vendor/keepass/Cargo.toml",
        "--target-dir", "target/vendor-tests", "--lib", "keeplune", "--features", "save_kdbx4", "--locked")
    run("cargo", "clippy", "--workspace", "--all-targets", "--all-features", "--locked", "--", "-D", "warnings")
    run("cargo", "build", "-p", "vault_native", "--release", "--locked")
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
    symbols = subprocess.check_output(["nm", "-gU", str(ROOT / "target/release/libvault_native.a")],
                                      stderr=subprocess.DEVNULL, text=True)
    if any(symbol in symbols for symbol in ["_kltf_", "EditableKdbxCodec", "_kl_local_bind", "_kl_local_save", "_kl_backup_scope_", "_kl_copy_prepare", "_kl_copy_create"]):
        raise SystemExit("Development transaction symbols must not enter the product Native archive")
    print("PASS: Native product archive excludes development transaction bridge", flush=True)
    run("python3", "scripts/verify_local_product.py")
    run("python3", "scripts/verify_scoped_backup.py")
    run("python3", "scripts/verify_restore.py")
    run("python3", "scripts/verify_restore.py", "--transport", "scoped")
    with tempfile.TemporaryDirectory(prefix="keeplune-foundation-") as tmp:
        work = Path(tmp)
        fixture = work / "synthetic.kdbx"
        run("cargo", "run", "--locked", "-p", "vault_kdbx", "--features", "dev-fixtures",
            "--example", "make_fixture", "--", str(fixture))
        storage_next = work / "storage-next.kdbx"
        run("cargo", "run", "--locked", "-p", "vault_kdbx", "--features", "dev-fixtures",
            "--example", "make_fixture", "--", str(storage_next))
        run("cargo", "run", "--locked", "-p", "vault_storage", "--features", "dev-fixtures,authorized-storage",
            "--example", "storage_fault_harness", "--", str(fixture), str(storage_next))
        combo = work / "combo.kdbx"
        keyfile_only = work / "keyfile-only.kdbx"
        empty_combo = work / "empty-combo.kdbx"
        for path, mode in [(combo, "combo"), (keyfile_only, "keyfile-only"), (empty_combo, "empty-combo")]:
            run("cargo", "run", "--locked", "-p", "vault_kdbx", "--features", "dev-fixtures",
                "--example", "make_fixture", "--", str(path), mode)
        run("swiftc", "-swift-version", "6", "-warnings-as-errors", "-parse-as-library",
            str(ROOT / "apps/desktop/macos/Runner/WindowGeometry.swift"),
            str(ROOT / "foundation/harness/window_geometry_smoke.swift"),
            "-o", str(work / "window-geometry"))
        run(str(work / "window-geometry"), timeout=8)
        include = str(ROOT / "crates/vault_native/include")
        source = str(ROOT / "foundation/harness/native_smoke.swift")
        run("swiftc", "-swift-version", "6", "-warnings-as-errors", "-parse-as-library",
            str(ROOT / "native/apple/AppPreferences.swift"), str(ROOT / "foundation/harness/preferences_smoke.swift"),
            "-o", str(work / "preferences"))
        run(str(work / "preferences"), timeout=60)
        run("swiftc", "-swift-version", "6", "-warnings-as-errors", "-parse-as-library",
            str(ROOT / "native/apple/SystemLockEvents.swift"), str(ROOT / "foundation/harness/system_lock_events_smoke.swift"),
            "-o", str(work / "system-lock-events"))
        run(str(work / "system-lock-events"), timeout=8)
        run("swiftc", "-swift-version", "6", "-warnings-as-errors", "-parse-as-library",
            str(ROOT / "native/apple/WebsiteLink.swift"), str(ROOT / "foundation/harness/website_link_smoke.swift"),
            "-o", str(work / "website-link"))
        run(str(work / "website-link"), timeout=8)
        run("swiftc", "-swift-version", "6", "-warnings-as-errors", "-parse-as-library",
            str(ROOT / "native/apple/FieldInputLimits.swift"), str(ROOT / "foundation/harness/field_input_limits_smoke.swift"),
            "-I", include, "-o", str(work / "field-input-limits"))
        run(str(work / "field-input-limits"), timeout=8)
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
    main()

