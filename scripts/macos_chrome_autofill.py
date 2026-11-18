"""Seal a Keelune build with an embedded Chrome host and register that host."""
import argparse
import json
from pathlib import Path
import plistlib
import re
import subprocess
import tempfile

from macos_build_environment import macos_build_environment, verify_macos_deployment

ROOT = Path(__file__).resolve().parents[1]
RUNNER = ROOT / "apps/desktop/macos/Runner"
HELPER_ID = "dev.keeplune.chrome.autofill"
HELPER = Path("Contents/Helpers/KeeluneChromeHost")
APP_ID = "dev.keeplune.desktop"
VERIFICATION_ID = "dev.keeplune.chrome.verification"


def checked(*args):
    subprocess.run([str(arg) for arg in args], env=macos_build_environment(), check=True)


def extension_id(value):
    if not re.fullmatch("[a-p]{32}", value):
        raise ValueError("Expected Chrome's 32-letter extension ID")
    return value


def enable(bundle, identity, extension, verification=False):
    """Called on an owned, freshly built bundle before it is launched."""
    extension_id(extension)
    info_path = bundle / "Contents/Info.plist"
    info = plistlib.loads(info_path.read_bytes())
    if info.get("CFBundleIdentifier") not in {APP_ID, VERIFICATION_ID}:
        raise ValueError("Expected the owned Keelune release bundle")
    entitlements = plistlib.loads((RUNNER / "Release.entitlements").read_bytes())
    with tempfile.TemporaryDirectory(prefix="keelune-chrome-signing-") as directory:
        staging = Path(directory)
        signed_helper = staging / HELPER.name
        target = macos_build_environment()["MACOSX_DEPLOYMENT_TARGET"]
        checked("xcrun", "swiftc", "-parse-as-library", "-O", "-D", "CHROME_AUTOFILL_RELAY",
                "-target", f"arm64-apple-macosx{target}",
                RUNNER / "ChromeAutofill.swift", "-o", signed_helper)
        checked("codesign", "--force", "--sign", identity, "--timestamp=none",
                "--options", "runtime", "--identifier", HELPER_ID, signed_helper)
        details = subprocess.run(["codesign", "-dv", str(signed_helper)], capture_output=True,
                                 text=True, check=True).stderr
        team = re.search(r"^TeamIdentifier=([A-Z0-9]{10})$", details, re.MULTILINE)
        if team is None:
            raise ValueError("Chrome autofill requires an Apple signing identity with a team")
        group = team[1] + (".klfillt" if verification else ".klfill")
        entitlement_path = staging / "entitlements.plist"
        entitlement_path.write_bytes(plistlib.dumps({
            **entitlements, "com.apple.security.application-groups": [group],
        }))
        relay_entitlement_path = staging / "relay.plist"
        relay_entitlement_path.write_bytes(plistlib.dumps({
            "com.apple.security.application-groups": [group],
        }))
        relay = bundle / HELPER
        relay.parent.mkdir(exist_ok=True)
        relay.write_bytes(signed_helper.read_bytes())
        relay.chmod(0o755)
        checked("codesign", "--force", "--sign", identity, "--timestamp=none", "--options", "runtime",
                "--identifier", HELPER_ID, "--entitlements", relay_entitlement_path, relay)
        verify_macos_deployment(relay)
        # Give the verification build a fresh sandbox for fixture-only UI use.
        info["CFBundleIdentifier"] = VERIFICATION_ID if verification else APP_ID
        info.update(KeeluneChromeAppGroup=group, KeeluneChromeExtension=extension)
        info_path.write_bytes(plistlib.dumps(info))
        for framework in sorted((bundle / "Contents/Frameworks").glob("*.framework")):
            checked("codesign", "--force", "--sign", identity, "--timestamp=none", framework)
        checked("codesign", "--force", "--sign", identity, "--timestamp=none", "--options", "runtime",
                "--entitlements", entitlement_path, bundle)
    checked("codesign", "--verify", "--deep", "--strict", bundle)


def remove_registration_from_bundle(bundle: Path) -> None:
    """Restore the ordinary bundle metadata before ad-hoc sealing."""
    path = bundle / "Contents/Info.plist"
    info = plistlib.loads(path.read_bytes())
    if info.get("CFBundleIdentifier") not in {APP_ID, VERIFICATION_ID}:
        raise ValueError("Expected the owned Keelune release bundle")
    if "KeeluneChromeAppGroup" in info or "KeeluneChromeExtension" in info:
        info["CFBundleIdentifier"] = APP_ID
        info.pop("KeeluneChromeAppGroup", None)
        info.pop("KeeluneChromeExtension", None)
        path.write_bytes(plistlib.dumps(info))
    (bundle / HELPER).unlink(missing_ok=True)


def register(bundle: Path, profile: Path) -> Path:
    checked("codesign", "--verify", "--deep", "--strict", bundle)
    info = plistlib.loads((bundle / "Contents/Info.plist").read_bytes())
    extension = extension_id(info.get("KeeluneChromeExtension", ""))
    relay = bundle / HELPER
    if not relay.is_file() or not info.get("KeeluneChromeAppGroup"):
        raise ValueError("Keelune was built without a signed Chrome host")
    directory = profile / "NativeMessagingHosts"
    directory.mkdir(exist_ok=True)
    path = directory / (HELPER_ID + ".json")
    manifest = dict(name=HELPER_ID, description="Keelune", path=str(relay), type="stdio",
                    allowed_origins=[f"chrome-extension://{extension}/"])
    text = json.dumps(manifest, indent=2) + "\n"
    try:
        with path.open("x") as output:
            output.write(text)
    except FileExistsError:
        if path.is_symlink() or path.read_text() != text:
            raise ValueError("Existing Native Messaging registration preserved") from None
    return path


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bundle", type=Path)
    parser.add_argument("--chrome-profile", required=True, type=Path,
                        help="Chrome user data directory to explicitly register in")
    args = parser.parse_args()
    print(register(args.bundle.resolve(strict=True), args.chrome_profile.resolve(strict=True)))
