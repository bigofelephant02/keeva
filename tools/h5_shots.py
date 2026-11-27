#!/usr/bin/env python3
"""截取 H5 access-view 各预览状态，供与 target/shots 逐张对照。

用法：python3 tools/h5_shots.py  → target/h5shots/h5-<场景>-<主题>[-narrow].png
"""
from pathlib import Path

from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "docs/design/reference/keelune-review.html"
OUT = ROOT / "target/h5shots"
SCENARIOS = [
    "many", "recent", "first", "create", "historyOnly", "readonly", "rejected",
    "lost", "wrong", "loading", "busy", "long", "opened",
]
VIEWPORTS = {"": (1100, 820), "-narrow": (420, 820)}


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    with sync_playwright() as p:
        browser = p.chromium.launch(channel="chrome")
        for suffix, (w, h) in VIEWPORTS.items():
            page = browser.new_page(viewport={"width": w, "height": h})
            page.emulate_media(reduced_motion="reduce")
            page.goto(SRC.as_uri())
            page.wait_for_selector("#scenario")
            for theme in ("light", "dark"):
                for sc in SCENARIOS:
                    page.evaluate(
                        """([sc, theme]) => {
                          const v = document.getElementById('access-view');
                          v.dataset.theme = theme;
                          const s = document.getElementById('scenario');
                          s.value = sc; s.dispatchEvent(new Event('change'));
                        }""",
                        [sc, theme],
                    )
                    page.wait_for_timeout(150)
                    path = OUT / f"h5-{sc}-{theme}{suffix}.png"
                    page.locator("#access-view .window").screenshot(path=str(path))
                    print(path.relative_to(ROOT))
            page.close()
        browser.close()


if __name__ == "__main__":
    main()
