#!/usr/bin/env python3
"""Manage only the fixed recovery-copy77 synthetic fixture; no UI/build/decryption.

Run prepare before the first helper launch. After the helper has produced its
synthetic recovery records and has quit, run snapshot once. Run reset CASE only
while that same helper is stopped; every preceding directory/file is preserved.
No preferences or bookmark authorization outside this bundle is touched.
"""
import argparse
import datetime
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import subprocess

import verify_vault_settings_gui as base

ROOT = base.ROOT
WORK = ROOT / 'target/ui-acceptance/recovery-copy77'
OWNED_BUILD = ROOT / 'target/ui-acceptance/recovery-copy77-build'
RESUME_APP = ROOT / 'target/ui-acceptance/automatic-resume78-app'
BUNDLE_ID = 'dev.keeplune.recovery.copy77.acceptance'
SUPPORT = (Path.home() / 'Library/Containers' / BUNDLE_ID / 'Data/Library/Application Support' / BUNDLE_ID)
CONTAINER = Path.home() / 'Library/Containers' / BUNDLE_ID
MARKER = b'KEEPLUNE_SYNTHETIC_RECOVERY_COPY77_V1\n'
CONTAINER_MARKER = '.recovery-copy77-fixture'
KINDS = ('normal', 'ack', 'finish', 'open', 'lock', 'denied', 'conflict', 'automatic')
CASES = tuple(f'{source}-{kind}' for source in ('source', 'detached') for kind in KINDS)
LIMIT = 32 * 1024 * 1024
TOTAL_LIMIT = 128 * 1024 * 1024
NAME = re.compile(r'[A-Za-z0-9._-]{1,255}\Z')


def now():
    return datetime.datetime.now(datetime.timezone.utc).isoformat()


def no_links(path):
    """Refuse symlinks in every existing component, including fixed parents."""
    for item in [path, *path.parents]:
        try:
            mode = item.lstat().st_mode
        except FileNotFoundError:
            continue
        if stat.S_ISLNK(mode):
            raise RuntimeError('Synthetic fixture path contains a symlink')


def read_regular(path, limit=LIMIT):
    no_links(path)
    descriptor = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC)
    try:
        before = os.fstat(descriptor)
        if not stat.S_ISREG(before.st_mode) or before.st_size > limit:
            raise RuntimeError('Bounded regular synthetic file required')
        with os.fdopen(descriptor, 'rb', closefd=False) as source:
            data = source.read(limit + 1)
        after = os.fstat(descriptor)
        stamp = lambda value: (value.st_dev, value.st_ino, value.st_size, value.st_mtime_ns, value.st_ctime_ns)
        if len(data) > limit or stamp(before) != stamp(after) or len(data) != after.st_size:
            raise RuntimeError('Synthetic file changed while reading')
        return data
    finally:
        os.close(descriptor)


def digest(path):
    return hashlib.sha256(read_regular(path)).hexdigest()


def write_new(path, data):
    no_links(path)
    descriptor = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW | os.O_CLOEXEC, 0o600)
    with os.fdopen(descriptor, 'wb') as output:
        output.write(data)
        output.flush()
        os.fsync(output.fileno())


def identity(path):
    no_links(path)
    value = path.stat()
    if not stat.S_ISREG(value.st_mode):
        raise RuntimeError('Working synthetic database must be regular')
    return {'device': value.st_dev, 'inode': value.st_ino}


def original_location(name, expected):
    candidates = [WORK / name]
    candidates += [WORK / 'cases' / case / 'preserved' / name for case in CASES]
    found = []
    for path in candidates:
        no_links(path)
        if path.exists() and identity(path) == expected:
            found.append(path)
    if len(found) != 1:
        raise RuntimeError('Exactly one preserved original source inode is required')
    if (WORK / name).exists() and found[0] != WORK / name:
        raise RuntimeError('A different file occupies the original synthetic source path')
    return found[0]


def rewrite_original(path, data, expected):
    no_links(path)
    descriptor = os.open(path, os.O_WRONLY | os.O_NOFOLLOW | os.O_CLOEXEC)
    try:
        value = os.fstat(descriptor)
        if {'device': value.st_dev, 'inode': value.st_ino} != expected or not stat.S_ISREG(value.st_mode):
            raise RuntimeError('Synthetic source identity changed before in-place reset')
        os.ftruncate(descriptor, 0)
        with os.fdopen(descriptor, 'wb', closefd=False) as output:
            output.write(data)
            output.flush()
            os.fsync(output.fileno())
    finally:
        os.close(descriptor)
    if identity(path) != expected or digest(path) != base.SOURCE_SHA:
        raise RuntimeError('In-place synthetic source reset failed')


def json_new(path, value):
    write_new(path, (json.dumps(value, indent=2, sort_keys=True) + '\n').encode())


def stopped():
    # The fixture and its dedicated builder own separate fixed workspaces.
    # Refuse an app executable in either; never infer safety from argv lacking
    # the bundle ID (LaunchServices normally launches using the binary path).
    result = subprocess.run(['ps', '-axo', 'pid=,command='], check=True, capture_output=True, text=True)
    for line in result.stdout.splitlines():
        parts = line.strip().split(maxsplit=1)
        if len(parts) != 2:
            continue
        command = parts[1]
        owned_executable = '.app/Contents/MacOS/' in command and any(
            str(directory) + '/' in command for directory in (WORK, OWNED_BUILD, RESUME_APP))
        if owned_executable or BUNDLE_ID in command:
            raise RuntimeError('The fixed acceptance helper must quit before fixture management')


def check_source():
    no_links(base.SOURCE)
    if read_regular(base.SOURCE.parent / '.keeplune-interop-fixture', 128) != base.CASE_MARKER:
        raise RuntimeError('Pinned rich synthetic source marker differs')
    if digest(base.SOURCE) != base.SOURCE_SHA:
        raise RuntimeError('Pinned rich synthetic ciphertext differs')


def validate_work():
    no_links(WORK)
    if read_regular(WORK / '.marker', 128) != MARKER:
        raise RuntimeError('Fixed recovery-copy77 marker required')
    if read_regular(WORK / '.keeplune-interop-fixture', 128) != base.CASE_MARKER:
        raise RuntimeError('Synthetic interop marker required')
    state = json.loads(read_regular(WORK / 'fixture.json', 8192))
    if state.get('bundle_id') != BUNDLE_ID or state.get('source_sha256') != base.SOURCE_SHA:
        raise RuntimeError('Fixed fixture identity differs')
    if digest(WORK / 'input.kdbx') != base.SOURCE_SHA:
        raise RuntimeError('Immutable fixture input changed')
    return state


def inventory(directory):
    no_links(directory)
    if not directory.is_dir():
        raise RuntimeError('Expected helper metadata directory missing')
    result = {}
    total = 0
    for path in sorted(directory.iterdir()):
        if len(result) >= 512 or not NAME.fullmatch(path.name):
            raise RuntimeError('Unexpected helper metadata namespace')
        data = read_regular(path)
        total += len(data)
        if total > TOTAL_LIMIT:
            raise RuntimeError('Helper metadata exceeds fixture bound')
        result[path.name] = {'bytes': len(data), 'sha256': hashlib.sha256(data).hexdigest()}
    return result


def copy_metadata(source, destination, expected):
    no_links(destination)
    destination.mkdir(mode=0o700)
    for name, record in expected.items():
        data = read_regular(source / name)
        if len(data) != record['bytes'] or hashlib.sha256(data).hexdigest() != record['sha256']:
            raise RuntimeError('Helper metadata changed before snapshot copy')
        write_new(destination / name, data)
    if inventory(source) != expected or inventory(destination) != expected:
        raise RuntimeError('Helper metadata changed during snapshot copy')


def container_marker(state, initialize=False):
    no_links(SUPPORT)
    marker = SUPPORT / CONTAINER_MARKER
    if not SUPPORT.is_dir():
        raise RuntimeError('Launch the fixed helper to create its own application support directory first')
    if marker.exists():
        if read_regular(marker, 128) != MARKER:
            raise RuntimeError('Acceptance container marker differs')
    elif initialize and state.get('container_initially_absent') is True:
        # prepare recorded absence before any helper launch. Never claim an
        # arbitrary pre-existing application container or touch its preferences.
        write_new(marker, MARKER)
    else:
        raise RuntimeError('Unmarked existing container cannot be reset')


def prepare():
    stopped()
    check_source()
    no_links(WORK)
    no_links(CONTAINER)
    if WORK.exists() and any(WORK.iterdir()):
        validate_work()
        return {'prepared': True, 'existing': True, 'bundle_id': BUNDLE_ID}
    if CONTAINER.exists():
        raise RuntimeError('Prepare must precede the first fixed helper launch')
    WORK.mkdir(parents=True, mode=0o700, exist_ok=True)
    write_new(WORK / '.marker', MARKER)
    write_new(WORK / '.keeplune-interop-fixture', base.CASE_MARKER)
    data = read_regular(base.SOURCE)
    for name in ('input.kdbx', 'working-source.kdbx', 'working-detached.kdbx'):
        write_new(WORK / name, data)
    (WORK / 'output').mkdir(mode=0o700)
    (WORK / 'cases').mkdir(mode=0o700)
    json_new(WORK / 'fixture.json', {'synthetic_only': True, 'bundle_id': BUNDLE_ID,
             'source_sha256': base.SOURCE_SHA, 'container_initially_absent': True, 'prepared_at': now()})
    return {'prepared': True, 'existing': False, 'bundle_id': BUNDLE_ID}


def snapshot():
    stopped()
    state = validate_work()
    if (WORK / 'snapshot').exists():
        raise RuntimeError('Snapshot is immutable and cannot be overwritten')
    container_marker(state, initialize=True)
    before = {name: inventory(SUPPORT / name) for name in ('Recovery', 'Sources')}
    active = [name for name in before['Recovery'] if re.fullmatch(r'recovery-[0-9a-f]{64}\.klr', name)]
    if len(active) != 2:
        raise RuntimeError('Both working sources need a real retained draft before snapshot')
    working_identities = {}
    for name in ('working-source.kdbx', 'working-detached.kdbx'):
        if digest(WORK / name) != base.SOURCE_SHA:
            raise RuntimeError('Failed-save snapshot must retain the pinned original ciphertexts')
        working_identities[name] = identity(WORK / name)
    stopped()
    destination = WORK / 'snapshot'
    destination.mkdir(mode=0o700)
    for name in ('Recovery', 'Sources'):
        copy_metadata(SUPPORT / name, destination / name, before[name])
    stopped()
    json_new(destination / 'manifest.json', {'synthetic_only': True, 'bundle_id': BUNDLE_ID,
             'created_at': now(), 'source_sha256': base.SOURCE_SHA, 'directories': before,
             'working_identities': working_identities})
    return {'snapshot': True, 'bundle_id': BUNDLE_ID, 'record_count': sum(map(len, before.values()))}


def reset(case):
    if case not in CASES:
        raise RuntimeError('Unknown fixed acceptance case')
    stopped()
    state = validate_work()
    container_marker(state)
    manifest = json.loads(read_regular(WORK / 'snapshot/manifest.json', 256 * 1024))
    if manifest.get('bundle_id') != BUNDLE_ID or manifest.get('source_sha256') != base.SOURCE_SHA:
        raise RuntimeError('Snapshot identity differs')
    expected = manifest['directories']
    if set(expected) != {'Recovery', 'Sources'}:
        raise RuntimeError('Snapshot directory scope differs')
    for name in expected:
        if inventory(WORK / 'snapshot' / name) != expected[name]:
            raise RuntimeError('Immutable snapshot changed')
    destination = WORK / 'cases' / case
    backup = WORK / 'cases' / (case + '-before-reset')
    output = WORK / 'output' / case
    for path in (destination, backup, output):
        no_links(path)
        if path.exists():
            raise RuntimeError('Case evidence cannot be overwritten')
    before = {name: inventory(SUPPORT / name) for name in expected}
    working_identities = manifest.get('working_identities', {})
    if set(working_identities) != {'working-source.kdbx', 'working-detached.kdbx'}:
        raise RuntimeError('Snapshot lacks exact original working-file identities')
    working_before, originals = {}, {}
    for name, expected_identity in working_identities.items():
        original = original_location(name, expected_identity)
        originals[name] = original
        working_before[name] = {'sha256': digest(original), 'identity': identity(original),
                                'location': str(original.relative_to(WORK))}
    stopped()
    backup.mkdir(mode=0o700)
    # No removal: the previous complete directories and working files are kept.
    for name in expected:
        (SUPPORT / name).rename(backup / name)
        copy_metadata(WORK / 'snapshot' / name, SUPPORT / name, expected[name])
    for name, original in originals.items():
        # Preserve bytes first, then restore the original file object. In-place
        # writes keep security-scoped bookmarks and logical source IDs stable.
        previous = read_regular(original)
        write_new(backup / name, previous)
        path = WORK / name
        if original != path:
            retained = original.with_name(name + '.retained-copy')
            write_new(retained, previous)
            original.rename(path)
        rewrite_original(path, read_regular(WORK / 'input.kdbx'), working_identities[name])
    destination.mkdir(mode=0o700)
    if case.startswith('detached-'):
        (destination / 'preserved').mkdir(mode=0o700)
        (WORK / 'working-detached.kdbx').rename(destination / 'preserved/working-detached.kdbx')
    output.mkdir(mode=0o700)
    json_new(destination / 'reset.json', {'synthetic_only': True, 'case': case, 'bundle_id': BUNDLE_ID,
             'created_at': now(), 'source_sha256': base.SOURCE_SHA,
             'before_directories': before, 'snapshot_directories': expected,
             'working_before': working_before, 'working_identities': working_identities,
             'working_after': {'working-source.kdbx': base.SOURCE_SHA,
                               'working-detached.kdbx': None if case.startswith('detached-') else base.SOURCE_SHA},
             'output_directory': str(output), 'previous_state_preserved': True})
    return {'reset': True, 'case': case, 'output_directory': str(output)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest='operation', required=True)
    commands.add_parser('prepare')
    commands.add_parser('snapshot')
    reset_parser = commands.add_parser('reset')
    reset_parser.add_argument('case', choices=CASES)
    args = parser.parse_args()
    result = prepare() if args.operation == 'prepare' else snapshot() if args.operation == 'snapshot' else reset(args.case)
    print(json.dumps({'synthetic_only': True, **result}))


if __name__ == '__main__':
    main()
