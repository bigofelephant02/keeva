#!/usr/bin/env python3
"""Run the complete host-applicable first-principle gate with synthetic data.

Requires the repository Rust toolchain, FVM and Flutter pub dependencies.
Other-host cases remain pending.
"""
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def main():
    stages = (
        ("source boundaries", ["scripts/check_first_principle.py"]),
        ("regression inventory", ["scripts/verify_first_principle_regressions.py", "--check"]),
        ("source gate positive/negative cases", ["-m", "unittest", "discover", "-s", "scripts", "-p", "test_check_first_principle.py"]),
        ("regression gate positive/negative cases", ["-m", "unittest", "discover", "-s", "scripts", "-p", "test_verify_first_principle_regressions.py"]),
        ("submission hook positive/negative cases", ["-m", "unittest", "discover", "-s", "scripts", "-p", "test_review_first_principle.py"]),
        ("complete gate failure propagation", ["-m", "unittest", "discover", "-s", "scripts", "-p", "test_verify_first_principle.py"]),
        ("host-applicable workflow regressions", ["scripts/verify_first_principle_regressions.py"]),
    )
    for label, arguments in stages:
        print(f"START: {label}", flush=True)
        result = subprocess.run([sys.executable, *arguments], cwd=ROOT)
        if result.returncode:
            raise SystemExit(f"FAIL: {label} (exit {result.returncode})")
        print(f"PASS: {label}", flush=True)
    print("PASS: host-applicable first-principle gate; other-host cases remain pending", flush=True)


if __name__ == "__main__":
    main()
