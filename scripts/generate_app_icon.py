#!/usr/bin/env python3
"""Generate app and design preview icon sizes from the brand master."""
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / 'apps/desktop/branding/keeplune-icon-master.png'
ICONS = ROOT / 'apps/desktop/macos/Runner/Assets.xcassets/AppIcon.appiconset'

def resize(source, output, size):
    subprocess.run(
        ['sips', '-s', 'format', 'png', '-z', str(size), str(size),
         str(source), '--out', str(output)],
        check=True, stdout=subprocess.DEVNULL,
    )


def main():
    data = SOURCE.read_bytes()
    if data[:8] != b'\x89PNG\r\n\x1a\n':
        raise SystemExit('Brand master must be PNG')
    width, height = struct.unpack('>II', data[16:24])
    if width != height or width < 1024:
        raise SystemExit('Brand master must be square and at least 1024 pixels')
    with tempfile.TemporaryDirectory(prefix='keeplune-icon-') as temporary:
        temporary = Path(temporary)
        mac_icon = temporary / 'mac.png'
        mark = temporary / 'mark.png'
        renderer = ROOT / 'scripts/render_icon_shape.swift'
        for output, inset in ((mac_icon, '0.09'), (mark, '0')):
            subprocess.run(['swift', str(renderer), str(SOURCE), str(output), inset], check=True)
        gallery = ROOT / 'tools/design_gallery'
        gallery_icons = gallery / 'macos/Runner/Assets.xcassets/AppIcon.appiconset'
        for size in (16, 32, 64, 128, 256, 512, 1024):
            output = ICONS / f'app_icon_{size}.png'
            resize(mac_icon, output, size)
            shutil.copyfile(output, gallery_icons / output.name)
        resize(mark, ROOT / 'apps/desktop/branding/keeplune-mark.png', 256)
        resize(mark, gallery / 'assets/keeplune-mark.png', 256)
        android = ROOT / 'apps/desktop/android/app/src/main/res'
        for density, size in (
            ('mdpi', 48), ('hdpi', 72), ('xhdpi', 96),
            ('xxhdpi', 144), ('xxxhdpi', 192),
        ):
            resize(mark, android / f'mipmap-{density}/ic_launcher.png', size)
        resize(SOURCE, android / 'drawable/ic_launcher_foreground.png', 432)
    print('Rendered macOS, Android, and shared preview icons')

if __name__=='__main__':main()
