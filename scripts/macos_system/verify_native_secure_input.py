#!/usr/bin/env python3
"""Exercise only owned, offscreen AppKit inputs against the product adapter.

Requires a built macOS Flutter framework. No database, credentials, global AX,
keyboard injection, other application or visible window is involved.
"""
import sys as _s, pathlib as _p; _s.path[:0] = [str(x) for x in (_p.Path(__file__).resolve().parent, _p.Path(__file__).resolve().parents[1]) if str(x) not in _s.path]  # l2-path-bootstrap
import argparse
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--framework-directory', type=Path, default=ROOT / 'apps/desktop/build/macos/Build/Products/Release')
    args = parser.parse_args()
    framework = args.framework_directory.resolve()
    if not (framework / 'FlutterMacOS.framework').is_dir():
        raise SystemExit('Build the macOS application before this adapter check.')
    with tempfile.TemporaryDirectory(prefix='native-secure-input-', dir=ROOT / 'target') as directory:
        binary = Path(directory) / 'focus-check'
        subprocess.run(['swiftc', '-swift-version', '5', '-warnings-as-errors', '-parse-as-library',
                        str(ROOT / 'native/apple/SecureInputLifecycle.swift'),
                        str(ROOT / 'apps/desktop/macos/Runner/NativeSecureInput.swift'),
                        str(ROOT / 'foundation/harness/native_secure_input_focus_smoke.swift'),
                        '-F', str(framework), '-framework', 'FlutterMacOS',
                        '-Xlinker', '-rpath', '-Xlinker', str(framework), '-o', str(binary)], check=True, timeout=60)
        subprocess.run([str(binary)], check=True, timeout=20)


if __name__ == '__main__':
    main()
