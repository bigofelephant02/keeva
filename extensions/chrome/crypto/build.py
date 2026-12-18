#!/usr/bin/env python3
"""Cross-platform build script for the Chrome extension Noise WASM binary."""
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import sys


def main() -> int:
    crypto_dir = Path(__file__).resolve().parent
    wasm_dir = crypto_dir / 'wasm'
    target_dir = Path(
        os.environ.get('CARGO_TARGET_DIR') or str(crypto_dir.parents[2] / 'target' / 'chrome-noise')
    )
    cargo_args = shlex.split(os.environ.get('CARGO_ARGS') or os.environ.get('KEEVA_CARGO_ARGS', ''))
    cargo_bin = shutil.which('cargo') or 'cargo'
    cmd = [
        cargo_bin,
        'build',
        *cargo_args,
        '--locked',
        '--lib',
        '--release',
        '--target',
        'wasm32-unknown-unknown',
        '--target-dir',
        str(target_dir),
    ]
    subprocess.run(cmd, cwd=wasm_dir, check=True)
    built = target_dir / 'wasm32-unknown-unknown' / 'release' / 'keeva_chrome_noise.wasm'
    shutil.copy2(built, crypto_dir / 'noise.wasm')
    return 0


if __name__ == '__main__':
    sys.exit(main())
