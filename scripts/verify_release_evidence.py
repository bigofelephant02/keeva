#!/usr/bin/env python3
"""Check that the recorded V1 release-gate evidence files still exist."""
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
IMAGES = {
    "light": "target/b06-light.png",
    "dark": "target/b06-dark2.png",
    "fullscreen": "target/b06-fullscreen.png",
    "settings": "target/settings-window3.png",
    "settings_persisted": "target/settings-saved.png",
    "settings_reopened": "target/settings-reopened.png",
    "high_contrast": "target/b06-high-contrast.png",
    "entry_saved": "target/c07-saved2.png",
    "entry_save_failed": "target/c07-failed2.png",
    "history_browser": "target/c07-history.png",
    "history_restored": "target/c07-history-saved.png",
    "history_undone": "target/c07-history-undone.png",
}

def main():
    missing = []
    images = {}
    for name, relative in IMAGES.items():
        path = ROOT / relative
        if not path.is_file() or path.stat().st_size < 10_000:
            missing.append(relative)
        else:
            images[name] = {"path": relative, "bytes": path.stat().st_size}
    foundation = ROOT / "target/foundation-g02.log"
    foundation_passed = (
        foundation.is_file()
        and b"PASS:" in foundation.read_bytes()
        and b"Traceback" not in foundation.read_bytes()
    )
    if not foundation_passed:
        missing.append("target/foundation-g02.log")
    print(json.dumps({
        "synthetic_only": True,
        "images": images,
        "foundation_passed": foundation_passed,
        "missing_or_stale": missing,
        "remaining_release_gates": [
            "human-driven GUI walkthrough",
            "real App Sandbox denial/retry",
            "real ENOSPC / external writer timing",
            "VoiceOver and full keyboard focus chain",
            "performance and security audit",
            "signed/notarized release and published release notes",
        ],
    }, indent=2))
    if missing:
        raise SystemExit(1)

if __name__ == "__main__":
    main()
