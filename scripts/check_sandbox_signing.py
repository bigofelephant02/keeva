#!/usr/bin/env python3
"""Inspect signing metadata; runtime Sandbox enforcement requires a probe."""
import json
from pathlib import Path
import plistlib
import subprocess
import sys


def sandbox_entitlement(data):
    try:
        entitlements = plistlib.loads(data)
    except (ValueError, plistlib.InvalidFileException):
        return None
    return entitlements.get('com.apple.security.app-sandbox') is True if isinstance(entitlements, dict) else None


def main():
    app = Path(sys.argv[1] if len(sys.argv) > 1 else 'target/mac-core-save/Keeplune Core Save Harness.app')
    if not app.exists():
        raise SystemExit('missing app: ' + str(app))
    details = subprocess.run(['codesign', '-dv', '--verbose=4', str(app)], capture_output=True, text=True).stderr
    entitlement_result = subprocess.run(['codesign', '-d', '--entitlements', ':-', str(app)], capture_output=True)
    verified = subprocess.run(['codesign', '--verify', '--strict', str(app)], capture_output=True).returncode == 0
    identity = next((line.split('Authority=', 1)[1] for line in details.splitlines() if line.startswith('Authority=')), 'none')
    team = next((line.split('TeamIdentifier=', 1)[1] for line in details.splitlines() if line.startswith('TeamIdentifier=')), 'none')
    print(json.dumps({
        'app': str(app), 'signature_valid': verified,
        'sandbox_entitlement': sandbox_entitlement(entitlement_result.stdout) if entitlement_result.returncode == 0 else None,
        'authority': identity, 'team': team,
        'embedded_provisioning_profile': (app / 'Contents/embedded.provisionprofile').exists(),
        'sandbox_enforceable': None,
        'runtime_enforcement': 'not_tested',
        'reason': 'Signing metadata does not prove or disprove runtime isolation; require an independent pre-grant denial and scoped access probe.',
    }, indent=2))


if __name__ == '__main__':
    main()
