#!/usr/bin/env python3
"""Diagnose whether a .app can be used for real App Sandbox admission tests."""
import json, subprocess, sys
from pathlib import Path

def main():
    app = Path(sys.argv[1] if len(sys.argv) > 1 else "target/mac-core-save/Keeplune Core Save Harness.app")
    if not app.exists():
        raise SystemExit("missing app: " + str(app))
    details = subprocess.run(["codesign", "-dv", "--verbose=4", str(app)],
                             capture_output=True, text=True).stderr
    entropy = subprocess.run(["codesign", "-d", "--entitlements", ":-", str(app)],
                             capture_output=True, text=True).stdout
    identity = next((line.split("Authority=")[1] for line in details.splitlines()
                     if line.startswith("Authority=")), "none")
    team = next((line.split("TeamIdentifier=")[1] for line in details.splitlines()
                 if line.startswith("TeamIdentifier=")), "none")
    profile = (app / "Contents/embedded.provisionprofile").exists()
    sandbox = "com.apple.security.app-sandbox" in entropy
    enforceable = sandbox and (identity.startswith("Developer ID Application") or profile)
    print(json.dumps({
        "app": str(app),
        "sandbox_entitlement": sandbox,
        "authority": identity,
        "team": team,
        "embedded_provisioning_profile": profile,
        "sandbox_enforceable": enforceable,
        "reason": None if enforceable else "needs Developer ID or an embedded provisioning profile; ad-hoc/Apple Development without profile did not enforce denial",
    }, indent=2))

if __name__ == "__main__":
    main()
