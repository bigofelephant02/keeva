#!/usr/bin/env python3
"""Generate macOS icon sizes from high-resolution brand artwork."""
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / 'apps/desktop/branding/keeplune-icon-master.png'
ICONS = ROOT / 'apps/desktop/macos/Runner/Assets.xcassets/AppIcon.appiconset'

def main():
    data = SOURCE.read_bytes()
    if data[:8] != b'\x89PNG\r\n\x1a\n':
        raise SystemExit('Brand master must be PNG')
    width, height = struct.unpack('>II', data[16:24])
    if width != height or width < 1024:
        raise SystemExit('Brand master must be square and at least 1024 pixels')
    with tempfile.TemporaryDirectory(prefix='keeplune-icon-') as temporary:
        for size in (16, 32, 64, 128, 256, 512, 1024):
            output = Path(temporary) / f'app_icon_{size}.png'
            subprocess.run(
                ['sips', '-s', 'format', 'png', '-z', str(size), str(size),
                 str(SOURCE), '--out', str(output)],
                check=True, stdout=subprocess.DEVNULL,
            )
            shutil.copyfile(output, ICONS / output.name)
            if size == 256:
                shutil.copyfile(output, ROOT / 'apps/desktop/branding/keeplune-mark.png')
    print('Rendered seven icon sizes and the shared welcome mark')

if __name__=='__main__':main()
