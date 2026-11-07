#!/usr/bin/env python3
"""Build and open the native responsive Flutter design workbench, not the product."""
import platform
import subprocess
import sys
from pathlib import Path


def open_linux(gallery, architecture):
    output = gallery / 'build/linux' / architecture / 'release'
    executable = output / 'bundle/keelune_design_gallery'
    stdout_log = output / 'keelune-design.stdout.log'
    stderr_log = output / 'keelune-design.stderr.log'
    with stdout_log.open('wb') as stdout, stderr_log.open('wb') as stderr:
        process = subprocess.Popen(
            [str(executable)], cwd=executable.parent, stdin=subprocess.DEVNULL,
            stdout=stdout, stderr=stderr, start_new_session=True,
        )
    try:
        status = process.wait(timeout=2)
    except subprocess.TimeoutExpired:
        print(f'Keelune 设计稿已启动（PID {process.pid}）')
        print(f'运行日志：{stdout_log} 和 {stderr_log}')
    else:
        if status != 0:
            raise SystemExit(f'Keelune 设计稿启动失败（{status}）。日志：{stderr_log}')


def main():
    if sys.platform == 'darwin':
        target = 'macos'
    elif sys.platform == 'linux':
        target = 'linux'
        architecture = {'x86_64': 'x64', 'aarch64': 'arm64'}.get(platform.machine())
        if architecture is None:
            raise SystemExit(f'当前 Linux 架构不受支持：{platform.machine()}')
    else:
        raise SystemExit('Keelune 设计稿支持 macOS 和 Linux。')
    gallery = Path(__file__).resolve().parents[1] / 'tools/design_gallery'
    flutter = ['fvm', 'flutter', '--no-version-check']
    subprocess.run([*flutter, 'pub', 'get'], cwd=gallery, check=True)
    subprocess.run([*flutter, 'build', target, '--release', '--no-pub'], cwd=gallery, check=True)
    if target == 'linux':
        open_linux(gallery, architecture)
        return
    bundle = gallery / 'build/macos/Build/Products/Release/Keelune 设计稿.app'
    subprocess.run(['open', '-n', '--stdout', '/tmp/keelune-design.stdout.log',
                    '--stderr', '/tmp/keelune-design.stderr.log', str(bundle)], check=True)


if __name__ == '__main__':
    main()
