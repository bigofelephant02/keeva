"""把 H5 截图与 make shots 截图左右拼接，输出到 target/h5-compare。

先运行 make shots 与 tool/h5_access_shots.py。
"""

import pathlib

from PIL import Image, ImageDraw

ROOT = pathlib.Path(__file__).resolve().parent.parent
H5 = ROOT / "target/h5-shots"
FL = ROOT / "target/shots"
OUT = ROOT / "target/h5-compare"

# H5 scenario（宽屏）→ Flutter 状态。opened 在 Flutter 中直接进入主界面，无对应页。
PAIRS = {
    "many": "access-unlock-menu",
    "recent": "access-unlock-menu-recent",
    "first": "access-welcome-empty",
    "create": "access-create",
    "historyOnly": "access-welcome-history-only",
    "readonly": "access-unlock-menu-current-read-only",
    "rejected": "access-open-rejected",
    "lost": "access-unlock-lost",
    "wrong": "access-unlock-wrong-password",
    "loading": "access-startup-loading",
    "busy": "access-unlock-busy",
    "long": "access-unlock-menu-long-path",
}
# H5 的 many 场景会自动展开最近菜单，窄屏同样应对照菜单展开态。
NARROW = {"many": "access-unlock-menu-narrow-full"}


def pair(h5: pathlib.Path, fl: pathlib.Path, out: pathlib.Path) -> None:
    a, b = Image.open(h5).convert("RGB"), Image.open(fl).convert("RGB")
    h = max(a.height, b.height) + 28
    img = Image.new("RGB", (a.width + b.width + 16, h), "white")
    img.paste(a, (0, 28))
    img.paste(b, (a.width + 16, 28))
    d = ImageDraw.Draw(img)
    d.text((4, 6), f"H5  {h5.name}", fill="black")
    d.text((a.width + 20, 6), f"Flutter  {fl.name}", fill="black")
    img.save(out)


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    missing = []
    for size, table in (("wide", PAIRS), ("narrow", NARROW)):
        for scen, state in table.items():
            for theme in ("light", "dark"):
                h5 = H5 / f"h5-{scen}-{size}-{theme}.png"
                fl = FL / f"{state}-{theme}.png"
                if not (h5.exists() and fl.exists()):
                    missing.append((h5.name, fl.name))
                    continue
                pair(h5, fl, OUT / f"{scen}-{size}-{theme}.png")
    print(f"wrote {len(list(OUT.glob('*.png')))} pairs; missing: {missing}")


if __name__ == "__main__":
    main()
