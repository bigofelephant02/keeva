"""Build Linux .tar.gz and .deb packages from a Flutter Linux Release bundle."""
import argparse
import gzip
import io
import json
import os
from pathlib import Path
import shutil
import stat
import struct
import sys
import tarfile
import tempfile

TOOLS = Path(__file__).resolve().parents[1]
if str(TOOLS) not in sys.path:
    sys.path.insert(0, str(TOOLS))

from installer.assets import generate_linux_icons
from installer.checksums import write_sha256sums
from installer.chrome_manifest import build_manifest
from installer.spec import load_spec

ELF_MACHINES = {'x64': 0x003E, 'arm64': 0x00B7}
DEB_ARCHES = {'x64': 'amd64', 'arm64': 'arm64'}
ICON_SIZES = (16, 32, 48, 64, 128, 256, 512)


def read_elf_machine(path: Path) -> int:
    with path.open('rb') as stream:
        header = stream.read(20)
    if len(header) < 20 or header[:4] != b'\x7fELF':
        raise ValueError(f'Invalid ELF header in {path.name}')
    return struct.unpack_from('<H', header, 18)[0]


def validate_bundle(bundle: Path, arch: str, spec) -> None:
    if arch not in spec.linux.arches:
        raise ValueError(f'Unsupported Linux architecture: {arch}')
    expected = ELF_MACHINES[arch]
    for rel in (
        spec.linux.app_bin,
        spec.linux.helper_bin,
        spec.linux.facade_so,
        'lib/libflutter_linux_gtk.so',
        'lib/libapp.so',
    ):
        binary = bundle / rel
        if not binary.is_file():
            raise ValueError(f'Missing bundle file: {rel}')
        actual = read_elf_machine(binary)
        if actual != expected:
            raise ValueError(
                f'ELF architecture mismatch for {rel}: expected {arch} (0x{expected:04x}), got 0x{actual:04x}'
            )
    for rel in ('data/icudtl.dat',):
        if not (bundle / rel).is_file():
            raise ValueError(f'Missing bundle file: {rel}')
    if not (bundle / 'data/flutter_assets').is_dir():
        raise ValueError('Missing bundle directory: data/flutter_assets/')
    debug_files = sorted(
        p.relative_to(bundle).as_posix()
        for p in bundle.rglob('*')
        if p.is_file() and (p.name.endswith('.debug') or '.dSYM' in p.parts)
    )
    if debug_files:
        raise ValueError(f'Release bundle must not contain debug symbols: {", ".join(debug_files)}')


def render_desktop_entry(spec, exec_path: str) -> str:
    return (
        '[Desktop Entry]\n'
        'Type=Application\n'
        f'Name={spec.app_name}\n'
        'Comment=KeePass password manager\n'
        f'Exec={exec_path} %u\n'
        f'Icon={spec.host_id}\n'
        'Terminal=false\n'
        'Categories=Utility;Security;\n'
        'MimeType=x-scheme-handler/keeva;\n'
        f'StartupWMClass={spec.host_id}\n'
    )


def render_user_install_script(spec) -> str:
    return (
        '#!/usr/bin/env bash\n'
        'set -euo pipefail\n'
        'SRC="$(cd "$(dirname "$0")" && pwd)"\n'
        'INSTALL_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/keeva-app"\n'
        'BIN_DIR="$HOME/.local/bin"\n'
        'APP_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/applications"\n'
        'ICON_ROOT="${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor"\n'
        'mkdir -p "$INSTALL_DIR" "$BIN_DIR" "$APP_DIR"\n'
        'rm -rf "$INSTALL_DIR"\n'
        'cp -a "$SRC/app" "$INSTALL_DIR"\n'
        f'chmod 0755 "$INSTALL_DIR/{spec.linux.app_bin}" "$INSTALL_DIR/{spec.linux.helper_bin}"\n'
        f'ln -sf "$INSTALL_DIR/{spec.linux.app_bin}" "$BIN_DIR/{spec.linux.app_bin}"\n'
        f'sed "s|__EXEC_PATH__|$INSTALL_DIR/{spec.linux.app_bin}|g" "$SRC/share/{spec.linux.desktop_file}.in" > "$APP_DIR/{spec.linux.desktop_file}"\n'
        'for size in 16 32 48 64 128 256 512; do\n'
        f'  mkdir -p "$ICON_ROOT/${{size}}x${{size}}/apps"\n'
        f'  cp "$SRC/share/icons/${{size}}x${{size}}.png" "$ICON_ROOT/${{size}}x${{size}}/apps/{spec.host_id}.png"\n'
        'done\n'
        f'for rel in "{spec.linux.chrome_user_manifest_rel_path}" "{spec.linux.chromium_user_manifest_rel_path}"; do\n'
        '  dest="$HOME/$rel"\n'
        '  mkdir -p "$(dirname "$dest")"\n'
        f'  sed "s|__HELPER_PATH__|$INSTALL_DIR/{spec.linux.helper_bin}|g" "$SRC/share/{spec.host_id}.json.in" > "$dest"\n'
        '  chmod 0644 "$dest"\n'
        'done\n'
        'if command -v update-desktop-database >/dev/null 2>&1; then update-desktop-database "$APP_DIR" || true; fi\n'
        'if command -v gtk-update-icon-cache >/dev/null 2>&1; then gtk-update-icon-cache -f -t "$ICON_ROOT" || true; fi\n'
    )


def render_user_uninstall_script(spec) -> str:
    return (
        '#!/usr/bin/env bash\n'
        'set -euo pipefail\n'
        'INSTALL_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/keeva-app"\n'
        'BIN_DIR="$HOME/.local/bin"\n'
        'APP_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/applications"\n'
        'ICON_ROOT="${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor"\n'
        f'rm -f "$BIN_DIR/{spec.linux.app_bin}" "$APP_DIR/{spec.linux.desktop_file}"\n'
        f'rm -f "$HOME/{spec.linux.chrome_user_manifest_rel_path}" "$HOME/{spec.linux.chromium_user_manifest_rel_path}"\n'
        'for size in 16 32 48 64 128 256 512; do\n'
        f'  rm -f "$ICON_ROOT/${{size}}x${{size}}/apps/{spec.host_id}.png"\n'
        'done\n'
        'rm -rf "$INSTALL_DIR"\n'
    )


def _tar_add_bytes(tar: tarfile.TarFile, arcname: str, data: bytes, mode: int = 0o644) -> None:
    info = tarfile.TarInfo(name=arcname)
    info.size = len(data)
    info.mode = mode
    info.uid = 0
    info.gid = 0
    info.uname = 'root'
    info.gname = 'root'
    info.mtime = 0
    tar.addfile(info, io.BytesIO(data))


def _tar_add_file(tar: tarfile.TarFile, arcname: str, src: Path, mode: int | None = None) -> None:
    data = src.read_bytes()
    file_mode = mode if mode is not None else (stat.S_IMODE(src.stat().st_mode) & 0o755)
    _tar_add_bytes(tar, arcname, data, mode=file_mode)


def _tar_add_symlink(tar: tarfile.TarFile, arcname: str, target: str) -> None:
    info = tarfile.TarInfo(name=arcname)
    info.type = tarfile.SYMTYPE
    info.linkname = target
    info.mode = 0o777
    info.uid = 0
    info.gid = 0
    info.uname = 'root'
    info.gname = 'root'
    info.mtime = 0
    tar.addfile(info)


def _gzip_bytes(payload: bytes) -> bytes:
    buf = io.BytesIO()
    with gzip.GzipFile(filename='', mode='wb', fileobj=buf, mtime=0) as gz:
        gz.write(payload)
    return buf.getvalue()


def _write_ar_archive(dest: Path, members: list[tuple[str, bytes]]) -> None:
    out = io.BytesIO()
    out.write(b'!<arch>\n')
    for name, payload in members:
        header = (
            f'{name:<16}'
            f'{0:<12}'
            f'{0:<6}'
            f'{0:<6}'
            f'{100644:<8}'
            f'{len(payload):<10}'
            '`\n'
        ).encode('ascii')
        assert len(header) == 60
        out.write(header)
        out.write(payload)
        if len(payload) % 2 == 1:
            out.write(b'\n')
    dest.write_bytes(out.getvalue())


def build_tar_gz(bundle: Path, icons: dict[str, Path], dest: Path, spec) -> None:
    root_name = f'Keeva-{spec.release_version}'
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode='w') as tar:
        for path in sorted(bundle.rglob('*')):
            if path.is_file():
                rel = path.relative_to(bundle).as_posix()
                mode = 0o755 if rel in (spec.linux.app_bin, spec.linux.helper_bin) else 0o644
                _tar_add_file(tar, f'{root_name}/app/{rel}', path, mode=mode)
        for size_key, icon_path in sorted(icons.items(), key=lambda kv: int(kv[0])):
            _tar_add_file(tar, f'{root_name}/share/icons/{size_key}x{size_key}.png', icon_path, 0o644)
        _tar_add_bytes(
            tar,
            f'{root_name}/share/{spec.linux.desktop_file}.in',
            render_desktop_entry(spec, '__EXEC_PATH__').encode('utf-8'),
            0o644,
        )
        manifest_template = json.dumps(
            {
                'name': spec.host_id,
                'description': spec.app_name,
                'path': '__HELPER_PATH__',
                'type': 'stdio',
                'allowed_origins': [spec.chrome_extension_origin],
            },
            ensure_ascii=False,
            indent=2,
        ) + '\n'
        _tar_add_bytes(
            tar,
            f'{root_name}/share/{spec.host_id}.json.in',
            manifest_template.encode('utf-8'),
            0o644,
        )
        _tar_add_bytes(
            tar, f'{root_name}/install.sh',
            render_user_install_script(spec).encode('utf-8'), 0o755,
        )
        _tar_add_bytes(
            tar, f'{root_name}/uninstall.sh',
            render_user_uninstall_script(spec).encode('utf-8'), 0o755,
        )
    dest.write_bytes(_gzip_bytes(buf.getvalue()))


def build_deb(bundle: Path, icons: dict[str, Path], dest: Path, arch: str, spec) -> None:
    install_rel = spec.linux.install_dir.lstrip('/')
    helper_abs = f'{spec.linux.install_dir}/{spec.linux.helper_bin}'
    manifest_bytes = (
        json.dumps(build_manifest(spec, helper_abs), ensure_ascii=False, indent=2) + '\n'
    ).encode('utf-8')
    desktop_bytes = render_desktop_entry(
        spec, f'{spec.linux.install_dir}/{spec.linux.app_bin}'
    ).encode('utf-8')

    data_buf = io.BytesIO()
    installed_bytes = 0
    with tarfile.open(fileobj=data_buf, mode='w') as tar:
        for path in sorted(bundle.rglob('*')):
            if path.is_file():
                rel = path.relative_to(bundle).as_posix()
                mode = 0o755 if rel in (spec.linux.app_bin, spec.linux.helper_bin) else 0o644
                _tar_add_file(tar, f'./{install_rel}/{rel}', path, mode=mode)
                installed_bytes += path.stat().st_size
        _tar_add_symlink(
            tar, f'./usr/bin/{spec.linux.app_bin}',
            f'{spec.linux.install_dir}/{spec.linux.app_bin}',
        )
        _tar_add_bytes(
            tar, f'./usr/share/applications/{spec.linux.desktop_file}',
            desktop_bytes, 0o644,
        )
        for size_key, icon_path in sorted(icons.items(), key=lambda kv: int(kv[0])):
            _tar_add_file(
                tar,
                f'./usr/share/icons/hicolor/{size_key}x{size_key}/apps/{spec.host_id}.png',
                icon_path,
                0o644,
            )
        for manifest_path in (
            spec.linux.chrome_system_manifest_path,
            spec.linux.chromium_system_manifest_path,
        ):
            _tar_add_bytes(tar, f'.{manifest_path}', manifest_bytes, 0o644)

    installed_kb = max(1, (installed_bytes + 1023) // 1024)
    control_text = (
        'Package: keeva\n'
        f'Version: {spec.release_version}\n'
        'Section: utils\n'
        'Priority: optional\n'
        f'Architecture: {DEB_ARCHES[arch]}\n'
        f'Installed-Size: {installed_kb}\n'
        'Maintainer: Keeva Maintainers <maintainers@taicheng.tech>\n'
        'Depends: libgtk-3-0, libsecret-1-0, libgdk-pixbuf-2.0-0, libpng16-16\n'
        'Recommends: libayatana-appindicator3-1\n'
        'Description: Keeva KeePass password manager desktop client\n'
    )
    postinst = (
        '#!/bin/sh\nset -e\n'
        'if command -v update-desktop-database >/dev/null 2>&1; then update-desktop-database /usr/share/applications || true; fi\n'
        'if command -v gtk-update-icon-cache >/dev/null 2>&1; then gtk-update-icon-cache -f -t /usr/share/icons/hicolor || true; fi\n'
    )
    postrm = postinst

    control_buf = io.BytesIO()
    with tarfile.open(fileobj=control_buf, mode='w') as tar:
        _tar_add_bytes(tar, './control', control_text.encode('utf-8'), 0o644)
        _tar_add_bytes(tar, './postinst', postinst.encode('utf-8'), 0o755)
        _tar_add_bytes(tar, './postrm', postrm.encode('utf-8'), 0o755)

    _write_ar_archive(
        dest,
        [
            ('debian-binary', b'2.0\n'),
            ('control.tar.gz', _gzip_bytes(control_buf.getvalue())),
            ('data.tar.gz', _gzip_bytes(data_buf.getvalue())),
        ],
    )


def package(bundle_dir: Path, output_dir: Path, arch: str, spec=None) -> tuple[Path, Path]:
    spec = load_spec() if spec is None else spec
    bundle = bundle_dir.resolve(strict=True)
    validate_bundle(bundle, arch, spec)
    output = output_dir.resolve()
    if output == bundle or bundle in output.parents:
        raise ValueError('Output directory must be outside the bundle')
    if output.exists():
        shutil.rmtree(output)
    output.mkdir(parents=True, exist_ok=True)

    with tempfile.TemporaryDirectory() as tmp:
        icons = generate_linux_icons(Path(tmp) / 'icons', spec)
        tar_path = output / f'Keeva-{spec.release_version}-linux-{arch}.tar.gz'
        deb_path = output / f'Keeva-{spec.release_version}-linux-{arch}.deb'
        build_tar_gz(bundle, icons, tar_path, spec)
        build_deb(bundle, icons, deb_path, arch, spec)
    write_sha256sums((tar_path, deb_path), output / 'SHA256SUMS.txt')
    return deb_path, tar_path


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--arch', default='x64', choices=('x64', 'arm64'))
    parser.add_argument('--bundle-dir', type=Path, required=True)
    parser.add_argument('--output-dir', type=Path, required=True)
    args = parser.parse_args(argv)
    deb_path, tar_path = package(args.bundle_dir, args.output_dir, args.arch)
    print(f'Packaged {deb_path} and {tar_path}')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
