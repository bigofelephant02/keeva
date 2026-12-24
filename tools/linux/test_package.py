"""Verify Linux .deb, .tar.gz, and SHA256SUMS.txt release artifacts."""
import argparse
import io
import json
from pathlib import Path
import struct
import sys
import tarfile

TOOLS = Path(__file__).resolve().parents[1]
if str(TOOLS) not in sys.path:
    sys.path.insert(0, str(TOOLS))

from installer.checksums import verify_sha256sums
from installer.chrome_manifest import build_manifest
from installer.spec import load_spec
from linux.package import DEB_ARCHES, ELF_MACHINES, ICON_SIZES


def _parse_ar(data: bytes) -> dict[str, bytes]:
    if not data.startswith(b'!<arch>\n'):
        raise ValueError('Invalid Debian ar archive magic')
    members = {}
    offset = 8
    while offset < len(data):
        if offset + 60 > len(data):
            raise ValueError('Truncated ar header')
        header = data[offset:offset + 60]
        if header[58:60] != b'`\n':
            raise ValueError('Invalid ar header trailer')
        name = header[0:16].decode('ascii').strip().rstrip('/')
        size = int(header[48:58].decode('ascii').strip())
        offset += 60
        if offset + size > len(data):
            raise ValueError(f'Truncated ar member: {name}')
        members[name] = data[offset:offset + size]
        offset += size + (size % 2)
    return members


def _verify_elf(blob: bytes, expected_machine: int, name: str) -> None:
    if len(blob) < 20 or blob[:4] != b'\x7fELF':
        raise ValueError(f'Invalid ELF payload in {name}')
    actual = struct.unpack_from('<H', blob, 18)[0]
    if actual != expected_machine:
        raise ValueError(f'ELF mismatch in {name}: expected 0x{expected_machine:04x}, got 0x{actual:04x}')


def check_packages(output_dir: Path, arch: str, spec=None) -> None:
    spec = load_spec() if spec is None else spec
    tar_name = f'Keeva-{spec.release_version}-linux-{arch}.tar.gz'
    deb_name = f'Keeva-{spec.release_version}-linux-{arch}.deb'
    tar_path = output_dir / tar_name
    deb_path = output_dir / deb_name
    sums_path = output_dir / 'SHA256SUMS.txt'

    verified = verify_sha256sums(sums_path, output_dir)
    if sorted(verified) != sorted([tar_name, deb_name]):
        raise ValueError(f'Unexpected checksum entries: {verified}')

    expected_elf = ELF_MACHINES[arch]
    root_prefix = f'Keeva-{spec.release_version}'
    with tarfile.open(tar_path, 'r:gz') as tar:
        names = {m.name: m for m in tar.getmembers()}
        for script in ('install.sh', 'uninstall.sh'):
            key = f'{root_prefix}/{script}'
            if key not in names or (names[key].mode & 0o111) == 0:
                raise ValueError(f'Missing executable script in tar.gz: {key}')
        for rel in (
            spec.linux.app_bin,
            spec.linux.helper_bin,
            spec.linux.facade_so,
            'lib/libflutter_linux_gtk.so',
            'lib/libapp.so',
        ):
            key = f'{root_prefix}/app/{rel}'
            if key not in names:
                raise ValueError(f'Missing payload in tar.gz: {key}')
            blob = tar.extractfile(names[key]).read()
            _verify_elf(blob, expected_elf, key)

    ar = _parse_ar(deb_path.read_bytes())
    for required in ('debian-binary', 'control.tar.gz', 'data.tar.gz'):
        if required not in ar:
            raise ValueError(f'Missing .deb member: {required}')
    if ar['debian-binary'] != b'2.0\n':
        raise ValueError(f'Unexpected debian-binary: {ar["debian-binary"]!r}')

    with tarfile.open(fileobj=io.BytesIO(ar['control.tar.gz']), mode='r:gz') as ctar:
        cnames = {m.name: m for m in ctar.getmembers()}
        control = ctar.extractfile(cnames['./control']).read().decode('utf-8')
        if f'Architecture: {DEB_ARCHES[arch]}\n' not in control:
            raise ValueError('Control architecture mismatch')
        if f'Version: {spec.release_version}\n' not in control:
            raise ValueError('Control version mismatch')
        for hook in ('./postinst', './postrm'):
            if hook not in cnames or (cnames[hook].mode & 0o111) == 0:
                raise ValueError(f'Missing executable maintainer script: {hook}')

    install_rel = spec.linux.install_dir.lstrip('/')
    helper_abs = f'{spec.linux.install_dir}/{spec.linux.helper_bin}'
    expected_manifest = build_manifest(spec, helper_abs)
    with tarfile.open(fileobj=io.BytesIO(ar['data.tar.gz']), mode='r:gz') as dtar:
        dnames = {m.name: m for m in dtar.getmembers()}
        for rel in (spec.linux.app_bin, spec.linux.helper_bin):
            key = f'./{install_rel}/{rel}'
            if key not in dnames or (dnames[key].mode & 0o111) == 0:
                raise ValueError(f'Missing executable in .deb: {key}')
            _verify_elf(dtar.extractfile(dnames[key]).read(), expected_elf, key)
        for rel in (spec.linux.facade_so, 'lib/libflutter_linux_gtk.so', 'lib/libapp.so'):
            key = f'./{install_rel}/{rel}'
            if key not in dnames:
                raise ValueError(f'Missing library in .deb: {key}')
            _verify_elf(dtar.extractfile(dnames[key]).read(), expected_elf, key)
        desktop_key = f'./usr/share/applications/{spec.linux.desktop_file}'
        if desktop_key not in dnames:
            raise ValueError(f'Missing desktop entry in .deb: {desktop_key}')
        desktop = dtar.extractfile(dnames[desktop_key]).read().decode('utf-8')
        if 'MimeType=x-scheme-handler/keeva;' not in desktop:
            raise ValueError('Desktop entry missing keeva:// scheme handler')
        for size in ICON_SIZES:
            icon_key = f'./usr/share/icons/hicolor/{size}x{size}/apps/{spec.host_id}.png'
            if icon_key not in dnames:
                raise ValueError(f'Missing icon in .deb: {icon_key}')
        for manifest_path in (
            spec.linux.chrome_system_manifest_path,
            spec.linux.chromium_system_manifest_path,
        ):
            mkey = f'.{manifest_path}'
            if mkey not in dnames:
                raise ValueError(f'Missing native messaging manifest in .deb: {mkey}')
            actual_manifest = json.loads(dtar.extractfile(dnames[mkey]).read().decode('utf-8'))
            if actual_manifest != expected_manifest:
                raise ValueError(f'Manifest mismatch in .deb: {mkey}')


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output-dir', type=Path, required=True)
    parser.add_argument('--arch', default='x64', choices=('x64', 'arm64'))
    args = parser.parse_args(argv)
    check_packages(args.output_dir, args.arch)
    print(f'Verified Linux packages in {args.output_dir} ({args.arch})')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
