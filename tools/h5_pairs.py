#!/usr/bin/env python3
"""把 H5 截图（target/h5shots）与 Flutter 截图（target/shots）左右拼接，便于逐张对照。

用法：python3 tools/h5_shots.py && python3 tools/h5_pairs.py → target/h5pairs/<场景>-<主题>.png
"""
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
H5 = ROOT / "target/h5shots"
FL = ROOT / "target/shots"
OUT = ROOT / "target/h5pairs"
# H5 场景 → Flutter 截图名（access-<名>-<主题>.png）。opened 为有意差异，进入 Dashboard。
PAIRS = {
    "many": "unlock-menu",
    "recent": "unlock-menu-same-name",
    "first": "welcome-empty",
    "create": "create",
    "historyOnly": "welcome-history-only",
    "readonly": "unlock-menu-current-read-only",
    "rejected": "open-rejected",
    "lost": "unlock-lost",
    "wrong": "unlock-wrong-password",
    "loading": "startup-loading",
    "busy": "unlock-busy",
    "long": "unlock-menu-long-path",
}
NARROW = {"many": "unlock-menu-narrow", "first": "unlock-narrow"}


def pair(left: Path, right: Path, out: Path) -> None:
    a, b = Image.open(left).convert("RGB"), Image.open(right).convert("RGB")
    h = max(a.height, b.height)
    # 统一高度便于对照
    a = a.resize((a.width * h // a.height, h)) if a.height != h else a
    b = b.resize((b.width * h // b.height, h)) if b.height != h else b
    img = Image.new("RGB", (a.width + b.width + 12, h + 24), "white")
    img.paste(a, (0, 24)); img.paste(b, (a.width + 12, 24))
    d = ImageDraw.Draw(img)
    d.text((4, 4), "H5 " + left.name, fill="black")
    d.text((a.width + 16, 4), "Flutter " + right.name, fill="black")
    img.save(out)


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    missing = []
    for table, suffix in ((PAIRS, ""), (NARROW, "-narrow")):
        for sc, name in table.items():
            for theme in ("light", "dark"):
                l = H5 / f"h5-{sc}-{theme}{suffix}.png"
                r = FL / f"access-{name}-{theme}.png"
                if not (l.exists() and r.exists()):
                    missing.append(f"{l.name} / {r.name}")
                    continue
                pair(l, r, OUT / f"{sc}-{theme}{suffix}.png")
    print("pairs:", len(list(OUT.glob('*.png'))), "missing:", missing)


if __name__ == "__main__":
    main()
