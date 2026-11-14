"""Keep Rust/C and Flutter builds on the app's declared macOS deployment target."""
import os
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]


def macos_build_environment():
    project = ROOT / 'apps/desktop/macos/Runner.xcodeproj/project.pbxproj'
    targets = set(re.findall(r'MACOSX_DEPLOYMENT_TARGET = ([0-9.]+);', project.read_text()))
    if len(targets) != 1:
        raise SystemExit('Expected one consistent macOS deployment target in the app project')
    # cc-rs (including FRB C glue) otherwise defaults to the build host SDK's
    # minimum. Pass the same target to Cargo and Flutter, overriding host-local
    # settings so the static library cannot silently require a newer OS.
    # The pinned Rust toolchain's Mach-O stripping can misalign proc-macro
    # LINKEDIT tables rejected by current dyld (rust-lang/rust#157750). Keep
    # Cargo artifacts unstripped; Xcode handles the final app's symbol policy.
    return dict(os.environ, MACOSX_DEPLOYMENT_TARGET=targets.pop(),
                CARGO_PROFILE_RELEASE_STRIP='none')


def verify_macos_deployment(binary):
    """Reject a linked executable or archive member requiring a newer macOS."""
    import subprocess
    target = macos_build_environment()['MACOSX_DEPLOYMENT_TARGET']
    def version(value):
        parts = tuple(int(part) for part in value.split('.'))
        return parts + (0,) * (3 - len(parts))

    output = subprocess.run(['xcrun', 'otool', '-l', str(binary)],
                            capture_output=True, text=True, check=True).stdout
    command = None
    minimums = []
    for line in output.splitlines():
        words = line.split()
        if len(words) == 2 and words[0] == 'cmd':
            command = words[1]
        elif len(words) == 2 and (
            (command == 'LC_BUILD_VERSION' and words[0] == 'minos') or
            (command == 'LC_VERSION_MIN_MACOSX' and words[0] == 'version')
        ):
            minimums.append(words[1])
    if not minimums or any(version(value) > version(target) for value in minimums):
        raise SystemExit(f'macOS deployment mismatch: {binary.name}: {sorted(set(minimums))}, target {target}')
    print(f'PASS: {binary.name}: {len(minimums)} Mach-O minimums <= macOS {target}', flush=True)
