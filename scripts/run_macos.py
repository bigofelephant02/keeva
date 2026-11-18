#!/usr/bin/env python3
"""Build and launch the macOS app."""
from pathlib import Path
import argparse
import os
import shlex
import subprocess
import time
from macos_build_environment import macos_build_environment, verify_macos_deployment
from macos_build_source_guard import MacosBuildSourceGuard
from macos_chrome_autofill import enable as seal_chrome_autofill
from macos_chrome_autofill import remove_registration_from_bundle
ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / 'apps/desktop'

def run(args, cwd=ROOT):
    subprocess.run([str(a) for a in args], cwd=cwd, env=macos_build_environment(), check=True)

def seal(bundle):
    # Flutter incremental AOT builds can replace App.framework after its prior
    # signature was made. Seal this owned build's inner code first, then the app.
    # Local personal preview only: ad-hoc signing is not notarized distribution.
    remove_registration_from_bundle(bundle)
    run(['codesign', '--force', '--sign', '-', '--timestamp=none',
         bundle / 'Contents/Frameworks/App.framework'])
    run(['codesign', '--force', '--sign', '-', '--timestamp=none',
         '--entitlements', APP / 'macos/Runner/Release.entitlements', bundle])
    run(['codesign', '--verify', '--deep', '--strict', bundle])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--build-only', action='store_true')
    parser.add_argument('--hot', action='store_true', help='Flutter debug hot reload; reuse existing Rust archive')
    parser.add_argument('--chrome-identity', help='Apple signing identity for the Chrome integration')
    parser.add_argument('--chrome-extension-id', help='Exact Chrome extension authorized by the signed bundle')
    parser.add_argument('--chrome-verification', action='store_true',
                        help='use an isolated app identity for synthetic Chrome verification')
    args = parser.parse_args()
    if bool(args.chrome_identity) != bool(args.chrome_extension_id):
        parser.error('--chrome-identity and --chrome-extension-id must be supplied together')
    if args.chrome_verification and (not args.build_only or not args.chrome_identity):
        parser.error('--chrome-verification requires a signed Chrome build and --build-only')
    if args.hot and args.chrome_identity:
        parser.error('Chrome integration requires a Release build')
    if args.hot and args.build_only:
        parser.error('--hot cannot be combined with --build-only')
    run(['python3', 'scripts/check_first_principle.py'])
    bundle = APP / 'build/macos/Build/Products/Release/Keelune.app'
    # Never overwrite a running checkout build or launch beside another Keelune.
    def running():
        return any(
            subprocess.run(['pgrep', '-x', name], capture_output=True).returncode == 0
            for name in ('Keelune', 'Keeplune')
        )
    if running():
        print('请在 Keelune 中保存修改并正常退出；退出后自动继续编译。', flush=True)
        while running():
            time.sleep(1)
    if args.hot:
        archive = ROOT / 'target/local-product/release/libvault_native.a'
        if not archive.exists():
            raise SystemExit('请先运行一次普通构建以生成Rust库，再使用--hot。')
        print('复用已有Rust库；Rust/FFI变化后需重新普通构建。按r热重载，R热重启，q退出。', flush=True)
        run(['fvm', 'flutter', 'run', '-d', 'macos', '--debug'], APP)
        return
    with MacosBuildSourceGuard(ROOT) as guard:
        dependencies = ['fvm', 'flutter', '--no-version-check', 'pub', 'get']
        if args.chrome_identity:
            dependencies.append('--enforce-lockfile')
        run(dependencies, APP)
        guard.capture()
        cargo = shlex.split(os.environ.get('KEEPLUNE_CARGO_ARGS', ''))
        run(['cargo', 'build', *cargo, '--locked', '-p', 'vault_native', '--features', 'local-product', '--release', '--target-dir', 'target/local-product'])
        verify_macos_deployment(ROOT / 'target/local-product/release/libvault_native.a')
        # Resolve once, then compile only while the captured inputs stay frozen.
        run(['fvm', 'flutter', '--no-version-check', 'build', 'macos', '--release', '--no-pub'], APP)
        guard.verify()
        verify_macos_deployment(bundle / 'Contents/MacOS/Keelune')
        if args.chrome_identity:
            seal_chrome_autofill(bundle, args.chrome_identity, args.chrome_extension_id,
                                 verification=args.chrome_verification)
        else:
            seal(bundle)
        guard.finish()
    print(f'Built {bundle}')
    if not args.build_only:
        run(['open', '-n', '--stdout', '/tmp/keelune.stdout.log',
             '--stderr', '/tmp/keelune.stderr.log', bundle])
if __name__ == '__main__':
    main()
