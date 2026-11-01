#!/usr/bin/env python3
"""Build a separate, synthetic-only Flutter fault host; never install or launch it."""
import hashlib
import argparse
import json
from pathlib import Path
import plistlib
import shutil
import subprocess

from macos_build_environment import macos_build_environment, verify_macos_deployment
from macos_build_source_guard import MacosBuildSourceGuard
from run_macos import seal

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / 'apps/desktop'
ENTRY = ROOT / 'foundation/acceptance_flutter/recovery_copy/main.dart'
WORK = ROOT / 'target/ui-acceptance/recovery-copy77-build'
BUNDLE_ID = 'dev.keeplune.recovery.copy77.acceptance'
PROBE_MARKER = b'KEEPLUNE_SYNTHETIC_RECOVERY_COPY_PROBE_V1'


def run(args, cwd=ROOT):
    subprocess.run([str(arg) for arg in args], cwd=cwd,
                   env=macos_build_environment(), check=True)


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main():
    global WORK
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--candidate', choices=['77', '80', '81'], default='81')
    args = parser.parse_args()
    WORK = ROOT / f'target/ui-acceptance/recovery-copy{args.candidate}-build'
    if WORK.exists() or not ENTRY.is_file() or ENTRY.is_symlink():
        raise RuntimeError('New owned build workspace and regular internal entry required')
    WORK.mkdir(parents=True, mode=0o700)
    entry_hash = digest(ENTRY)
    # First qualify the ordinary production target, proving the probe is absent.
    run(['python3', 'scripts/run_macos.py', '--build-only'])
    built = APP / 'build/macos/Build/Products/Release/Keeplune.app'
    aot = Path('Contents/Frameworks/App.framework/Versions/A/App')
    if PROBE_MARKER in (built / aot).read_bytes():
        raise RuntimeError('Internal probe unexpectedly compiled into production')
    product = WORK / 'product/Keeplune.app'
    shutil.copytree(built, product, symlinks=True)
    shutil.copy2(ROOT / 'target/build-state/macos-release-source.json', WORK / 'product-source-proof.json')
    with MacosBuildSourceGuard(ROOT) as guard:
        guard.capture()
        compiled_entry = APP / '.dart_tool/recovery_copy_acceptance/main.dart'
        compiled_entry.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(ENTRY, compiled_entry)
        run(['fvm', 'flutter', '--no-version-check', 'build', 'macos', '--release',
             '--no-pub', '--target', compiled_entry], APP)
        guard.verify()
        if digest(ENTRY) != entry_hash or digest(compiled_entry) != entry_hash:
            raise RuntimeError('Internal entry changed during compilation')
        if PROBE_MARKER not in (built / aot).read_bytes():
            raise RuntimeError('Internal entry was not compiled; stale AOT rejected')
        verify_macos_deployment(built / 'Contents/MacOS/Keeplune')
        info = built / 'Contents/Info.plist'
        value = plistlib.loads(info.read_bytes())
        value['CFBundleIdentifier'] = BUNDLE_ID
        info.write_bytes(plistlib.dumps(value))
        seal(built)
        guard.finish()
    helper = WORK / 'helper/Keeplune.app'
    shutil.copytree(built, helper, symlinks=True)
    shutil.copy2(ROOT / 'target/build-state/macos-release-source.json', WORK / 'helper-source-proof.json')
    (WORK / 'qualification.json').write_text(json.dumps({
        'synthetic_only': True, 'bundle_id': BUNDLE_ID,
        'entry': str(ENTRY.relative_to(ROOT)), 'entry_sha256': entry_hash,
        'production_aot_sha256': digest(product / aot),
        'instrumented_aot_sha256': digest(helper / aot),
        'production_excludes_probe_marker': True,
        'instrumented_includes_probe_marker': True,
        'same_production_sources_and_rust': True,
        'instrumented_aot_equals_production': False,
        'installed_or_launched': False,
    }, indent=2) + '\n')
    print(f'Built internal synthetic-only host: {helper}')


if __name__ == '__main__':
    main()
