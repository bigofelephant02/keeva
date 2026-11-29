#!/usr/bin/env python3
"""在评审册的 P04 历史设置底图上，使用统一 H5 的确认组件重拍 P05。

运行 python3 tools/h5_history_pruning.py [图册的 supplement 目录]。
输入为 history-{desktop,phone}.png，输出为同目录的 prune-{desktop,phone}.png。
"""
import argparse
import base64
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

ROOT = Path(__file__).resolve().parent.parent
REVIEW = ROOT / "docs/design/reference/keelune-review.html"
SUPPLEMENT = ROOT / "target/design-review/full-confirm/supplement"


def capture(browser, directory, side, width, height):
    background = directory / f"history-{side}.png"
    data = base64.b64encode(background.read_bytes()).decode("ascii")
    page = browser.new_page(viewport={"width": width, "height": height},
                            has_touch=side == "phone")
    page.goto(REVIEW.as_uri() + "?workspace#dashboard")
    page.emulate_media(reduced_motion="reduce")
    page.evaluate("""async data => {
      const view = document.querySelector('#dashboard-view');
      const image = document.createElement('img');
      image.alt = '个人密码库的历史设置';
      image.src = 'data:image/png;base64,' + data;
      await image.decode();
      view.querySelector('.workspace').hidden = true;
      Object.assign(image.style, {position:'fixed', inset:'0', width:'100%', height:'100%'});
      view.append(image);
    }""", data)
    if side == "phone":
        page.touchscreen.tap(20, 20)
    else:
        page.keyboard.press("Tab")
    page.evaluate("""() => window.openKeeluneConfirmation({
      title: '缩小历史上限？',
      description: '将永久删除超出上限的 3 个历史版本。',
      action: '删除旧版本',
      destructive: true,
    })""")
    dialog = page.get_by_role("dialog", name="缩小历史上限？")
    expect(dialog).to_be_visible()
    cancel = dialog.get_by_role("button", name="取消")
    if side == "desktop":
        page.keyboard.press("Tab")
        page.keyboard.press("Shift+Tab")
    expect(cancel).to_be_focused()
    expect(dialog.get_by_role("button", name="删除旧版本")).to_be_visible()
    output = directory / f"prune-{side}.png"
    page.screenshot(path=output, animations="disabled")
    cancel.click()
    expect(dialog).to_be_hidden()
    page.close()
    print(output)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path, nargs="?", default=SUPPLEMENT)
    directory = parser.parse_args().directory
    with sync_playwright() as playwright:
        browser = playwright.chromium.launch(channel="chrome")
        for side, width, height in (("desktop", 1120, 760), ("phone", 390, 800)):
            capture(browser, directory, side, width, height)
        browser.close()


if __name__ == "__main__":
    main()
