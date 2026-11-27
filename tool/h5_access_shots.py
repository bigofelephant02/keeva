"""渲染 H5 access-view 各状态截图，供与 make shots 并排对照。

用法：python tool/h5_access_shots.py [输出目录]（默认 target/h5-shots）
"""

import pathlib
import sys

from playwright.sync_api import sync_playwright

ROOT = pathlib.Path(__file__).resolve().parent.parent
PAGE = ROOT / "docs/design/reference/keelune-review.html"
OUT = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / "target/h5-shots"
WIDTHS = {"wide": 1200, "narrow": 520}


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    with sync_playwright() as p:
        browser = p.chromium.launch()
        for size, width in WIDTHS.items():
            page = browser.new_page(viewport={"width": width, "height": 900})
            page.goto(PAGE.as_uri() + "#access")
            page.wait_for_selector("#access-view:not([hidden])")
            scenarios = page.eval_on_selector_all(
                "#scenario option", "os => os.map(o => o.value)"
            )
            for theme in ("light", "dark"):
                page.evaluate(
                    "t => document.getElementById('access-view').dataset.theme = t",
                    theme,
                )
                for s in scenarios:
                    page.select_option("#scenario", s)
                    page.wait_for_timeout(150)
                    name = f"h5-{s}-{size}-{theme}.png"
                    page.locator("#access-view .window").screenshot(path=OUT / name)
            page.close()
        browser.close()
    print(f"wrote {len(list(OUT.glob('h5-*.png')))} shots to {OUT}")


if __name__ == "__main__":
    main()
