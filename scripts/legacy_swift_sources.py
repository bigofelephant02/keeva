"""Compile-time-only source/flag bundle for legacy compatibility harnesses.

Never import this module into product build commands or include these Swift
sources in the Xcode target. No runtime switch exposes legacy business methods.
"""
from pathlib import Path

_ROOT = Path(__file__).resolve().parents[1]
LEGACY_READ_SOURCE_SWIFT_ARGS = (
    str(_ROOT / "foundation/harness/legacy_read_source_unlock.swift"),
)
LEGACY_WRITE_FEATURE = "legacy-write-harness"
LEGACY_WRITE_TARGET = "target/legacy-local-write"
LEGACY_WRITE_HEADER_ARGS = ("-Xcc", "-DKEEPLUNE_LEGACY_WRITE_HARNESS")
LEGACY_LOCAL_SWIFT_ARGS = (
    *LEGACY_WRITE_HEADER_ARGS,
    "-D", "KEEPLUNE_LEGACY_HARNESS",
    str(_ROOT / "foundation/harness/legacy_local_operations.swift"),
    *LEGACY_READ_SOURCE_SWIFT_ARGS,
)
