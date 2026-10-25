#!/usr/bin/env python3
"""Render the repository-owned vector mark into committed app source assets."""
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SVG = ROOT / 'apps/desktop/branding/keeplune-icon.svg'
ICONS = ROOT / 'apps/desktop/macos/Runner/Assets.xcassets/AppIcon.appiconset'

def main():
    renderer = shutil.which('rsvg-convert')
    if not renderer:
        raise SystemExit('librsvg is needed only to regenerate icon source assets')
    with tempfile.TemporaryDirectory(prefix='keeplune-icon-') as temporary:
        work = Path(temporary)
        for size in [16,32,64,128,256,512,1024]:
            output = work / f'app_icon_{size}.png'
            subprocess.run([renderer,'-w',str(size),'-h',str(size),str(SVG),'-o',str(output)],check=True)
            data = output.read_bytes()
            if data[:8] != b'\x89PNG\r\n\x1a\n' or struct.unpack('>II',data[16:24]) != (size,size):
                raise SystemExit('Unexpected icon rendering dimensions')
        for output in work.iterdir():
            shutil.copyfile(output,ICONS/output.name)
        shutil.copyfile(work/'app_icon_256.png',ROOT/'apps/desktop/branding/keeplune-mark.png')
    print('Rendered seven icon sizes and the shared welcome mark')

if __name__=='__main__':main()
