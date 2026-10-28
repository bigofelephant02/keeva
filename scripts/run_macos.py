#!/usr/bin/env python3
"""Build and launch the macOS app."""
from pathlib import Path
import argparse
import os
import shlex
import subprocess
ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / 'apps/desktop'

def run(args, cwd=ROOT):
    subprocess.run([str(a) for a in args], cwd=cwd, check=True)

def seal(bundle):
    # Flutter incremental AOT builds can replace App.framework after its prior
    # signature was made. Seal this owned build's inner code first, then the app.
    # Local personal preview only: ad-hoc signing is not notarized distribution.
    run(['codesign', '--force', '--sign', '-', '--timestamp=none',
         bundle / 'Contents/Frameworks/App.framework'])
    run(['codesign', '--force', '--sign', '-', '--timestamp=none',
         '--entitlements', APP / 'macos/Runner/Release.entitlements', bundle])
    run(['codesign', '--verify', '--deep', '--strict', bundle])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--build-only', action='store_true')
    args = parser.parse_args()
    cargo = shlex.split(os.environ.get('KEEPLUNE_CARGO_ARGS', ''))
    run(['cargo', 'build', *cargo, '--locked', '-p', 'vault_native', '--features', 'local-product', '--release', '--target-dir', 'target/local-product'])
    run(['cargo', 'build', *cargo, '--locked', '-p', 'vault_bridge', '--release'])
    run(['fvm', 'flutter', '--no-version-check', 'pub', 'get'], APP)
    run(['fvm', 'flutter', '--no-version-check', 'build', 'macos', '--release'], APP)
    bundle = APP / 'build/macos/Build/Products/Release/Keeplune.app'
    seal(bundle)
    print(f'Built {bundle}')
    if not args.build_only:
        run(['open', '-n', bundle])
if __name__ == '__main__':
    main()
