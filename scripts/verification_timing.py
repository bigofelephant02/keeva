"""Local verification phase timing; never stores command arguments or output."""
from contextlib import contextmanager
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import re
import subprocess
import time
import uuid


def command_identity(args):
    """Describe known build dimensions without retaining paths, env, or values."""
    tool = Path(str(args[0])).name
    category = {
        'cargo': 'rust', 'swiftc': 'swift_compile', 'python3': 'verification_script',
        'nm': 'archive_check', 'otool': 'archive_check',
    }.get(tool, 'native_probe')
    if tool == 'cargo':
        label = 'cargo ' + args[1]
        for flag in ('-p', '--features', '--example'):
            if flag in args:
                value = args[args.index(flag) + 1]
                if re.fullmatch(r'[a-zA-Z0-9_,/+.-]+', value):
                    label += ' ' + flag + ' ' + value
        for flag in ('--workspace', '--release', '--all-features', '--all-targets', '--lib'):
            if flag in args:
                label += ' ' + flag
        if '--manifest-path' in args:
            # Identify the two independent manifests, not their host paths.
            manifest = Path(args[args.index('--manifest-path') + 1])
            label += ' manifest=' + manifest.parent.name
    elif tool == 'python3' and len(args) > 1:
        label = tool + ' ' + Path(args[1]).name
    elif tool == 'swiftc':
        label = 'swiftc ' + next(
            (Path(arg).name for arg in reversed(args) if arg.endswith('.swift')), 'probe')
    else:
        label = tool
    return label, category


class VerificationTimeline:
    def __init__(self, directory):
        self.started_at = datetime.now(timezone.utc).isoformat()
        self.started = time.monotonic()
        self.status = 'running'
        self.stages = []
        self.path = Path(directory) / (
            datetime.now(timezone.utc).strftime('foundation-%Y%m%dT%H%M%S-')
            + str(os.getpid()) + '-' + uuid.uuid4().hex[:8] + '.json')
        self.path.parent.mkdir(parents=True, exist_ok=True)
        self._write()

    def _write(self):
        report = {
            'schema': 1, 'started_at': self.started_at, 'status': self.status,
            'elapsed_seconds': round(time.monotonic() - self.started, 3),
            'measurement': 'command wall time, including compilation, lock waits, process startup and tests; not compiler-only time',
            'stages': self.stages,
        }
        temporary = self.path.with_suffix('.tmp')
        temporary.write_text(json.dumps(report, indent=2) + '\n')
        temporary.replace(self.path)

    @contextmanager
    def stage(self, label, category):
        number = len(self.stages) + 1
        stage = {'number': number, 'label': label, 'category': category,
                 'status': 'running', 'started_at': datetime.now(timezone.utc).isoformat()}
        self.stages.append(stage)
        start = time.monotonic()
        self._write()
        print(f'[stage {number} START] {label}', flush=True)
        try:
            yield
        except BaseException as error:
            # Exception text/argv/output may contain arbitrary data. Keep only type.
            stage['status'] = ('interrupted' if isinstance(error, KeyboardInterrupt)
                               else 'timed_out' if isinstance(error, subprocess.TimeoutExpired)
                               else 'failed')
            if isinstance(error, subprocess.CalledProcessError):
                stage['exit_code'] = error.returncode
            stage['error_type'] = type(error).__name__
            raise
        else:
            stage['status'] = 'passed'
        finally:
            stage['elapsed_seconds'] = round(time.monotonic() - start, 3)
            self._write()
            print(f'[stage {number} {stage["status"].upper()} {stage["elapsed_seconds"]:.3f}s] {label}', flush=True)

    def finish(self, status):
        self.status = status
        self._write()
        print(f'Foundation {status}: {time.monotonic() - self.started:.3f}s; timings: {self.path}', flush=True)
        for stage in sorted(self.stages, key=lambda item: item.get('elapsed_seconds', 0), reverse=True)[:5]:
            print(f'  {stage.get("elapsed_seconds", 0):.3f}s {stage["status"]}: {stage["label"]}', flush=True)
