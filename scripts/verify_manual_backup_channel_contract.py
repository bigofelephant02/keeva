#!/usr/bin/env python3
"""Check the bounded manual-backup Dart/Native channel contract; no UI or build.

This audits only the four literal platform calls in manual_backup.dart. It does
not claim that every channel, dynamic route or entire application is covered.
"""
import json
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
DART = ROOT / 'apps/desktop/lib/bridge/manual_backup.dart'
SWIFT = ROOT / 'apps/desktop/macos/Runner/CoreBridge.swift'
ROUTES = frozenset({'prepareManualBackupScope', 'adoptManualBackupRequest',
                    'prepareManualBackupCheckScope', 'endManualBackupSelection'})
CALL = re.compile(r"_platform\s*\.\s*invoke(?:Map)?Method(?:<[^>]*>)?\s*\(\s*['\"]([^'\"]+)['\"]")
CASE = re.compile(r'\bcase\s+"([^"\n]+)"\s*:')
END_CALL = re.compile(r"_platform\s*\.\s*invokeMethod(?:<[^>]*>)?\s*\(\s*'endManualBackupSelection'\s*,\s*\{(.*?)\}\s*,?\s*\)", re.S)


def verify(dart, swift):
    calls = CALL.findall(dart)
    if set(calls) != ROUTES or len(calls) != len(ROUTES):
        raise ValueError('Manual-backup Dart platform calls differ from the four-route contract')
    cases = CASE.findall(swift)
    for route in sorted(ROUTES):
        if cases.count(route) != 1:
            raise ValueError('Manual-backup Native handler missing or duplicated: ' + route)
    if 'endOutputSelection' in cases:
        raise ValueError('Obsolete manual-backup cleanup alias remains in Native')
    call = END_CALL.search(dart)
    fields = re.findall(r"['\"]([^'\"]+)['\"]\s*:", call.group(1)) if call else []
    if fields != ['ticket']:
        raise ValueError('Manual-backup cleanup must send exactly its ticket')
    body = re.search(r'case\s+"endManualBackupSelection"\s*:(.*?)(?=\n\s*case\s|\n\s*default\s*:)', swift, re.S)
    if body is None:
        raise ValueError('Manual-backup cleanup handler body missing')
    text = body.group(1)
    if not re.search(r'let\s+choice\s*=\s*manualBackupSelection', text) or not re.search(r'args\["ticket"\]\s+as\?\s+String\s*==\s*choice\.ticket', text):
        raise ValueError('Manual-backup cleanup lacks the exact current-selection ticket guard')
    if not re.search(r'manualBackupSelection\s*=\s*nil', text) or not re.search(r'choice\.close\s*\(\s*\)', text):
        raise ValueError('Manual-backup cleanup does not release its selected platform owner')
    return {'scope': 'manual-backup literal platform lifecycle only', 'route_count': len(ROUTES),
            'dart_native_routes_match': True, 'exact_cleanup_ticket': True,
            'native_selection_released': True, 'obsolete_cleanup_alias_absent': True}


def main():
    print(json.dumps(verify(DART.read_text(), SWIFT.read_text()), sort_keys=True))


if __name__ == '__main__':
    main()
