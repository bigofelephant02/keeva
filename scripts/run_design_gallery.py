#!/usr/bin/env python3
"""Build and open the native responsive Flutter design workbench, not the product."""
import subprocess
import sys
from pathlib import Path


def main():
    if sys.platform != 'darwin':
        raise SystemExit('The native gallery host currently targets macOS. Shared widgets retain iOS/Android metrics.')
    gallery = Path(__file__).resolve().parents[1] / 'tools/design_gallery'
    subprocess.run(['fvm', 'flutter', '--no-version-check', 'pub', 'get'], cwd=gallery, check=True)
    subprocess.run(['fvm', 'flutter', '--no-version-check', 'build', 'macos', '--release', '--no-pub'], cwd=gallery, check=True)
    bundle = gallery / 'build/macos/Build/Products/Release/Keeplune Design.app'
    subprocess.run(['open', '-n', '--stdout', '/tmp/keeplune-design.stdout.log',
                    '--stderr', '/tmp/keeplune-design.stderr.log', str(bundle)], check=True)


if __name__ == '__main__':
    main()
