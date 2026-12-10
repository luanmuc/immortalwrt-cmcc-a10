#!/usr/bin/env python3
"""让 Vantage 主题的左侧导航栏默认展开（图标 + 文字）。

上游 v1.2.2 的行为：localStorage['vantage.rail'] 只有等于 'pinned' 时展开；
第一次访问（没有这个键）按收起处理，点展开按钮才会记住。
本固件改成：没有记录时按展开处理；用户主动收起时显式写 'collapsed'。
（上游「删键 = 收起」与「空 = 收起」是自洽的，改了默认就必须把收起也记
  下来，否则收起重载后又变回展开。）

只改固定锚点，找不到就失败 —— 上游重构后要立刻发现，不能静默失效。

用法：patch-vantage-rail-default.py <源码树>
"""

import pathlib
import sys

HEADER_REL = "ucode/template/themes/vantage/header.ut"
MENU_REL = "htdocs/luci-static/resources/menu-vantage.js"

HEADER_OLD = "try { rail = localStorage.getItem('vantage.rail') || ''; } catch (e) {}"
HEADER_NEW = "try { rail = localStorage.getItem('vantage.rail') || 'pinned'; } catch (e) {}"

MENU_OLD = "storageSet(RAIL_KEY, pinned ? null : 'pinned');"
MENU_NEW = "storageSet(RAIL_KEY, pinned ? 'collapsed' : 'pinned');"


def locate(src: pathlib.Path) -> pathlib.Path:
    for rel in ("feeds/vantage/luci-theme-vantage", "package/luci-theme-vantage"):
        cand = src / rel
        if cand.is_dir():
            return cand
    raise SystemExit(
        "ERROR: 找不到 luci-theme-vantage（先跑 feeds update/install，"
        "或确认 configs/vantage.feed 已生效）"
    )


def patch(path: pathlib.Path, old: str, new: str) -> bool:
    text = path.read_text(encoding="utf-8")
    if new in text:
        return False
    if text.count(old) != 1:
        raise SystemExit(f"ERROR: {path} 里找不到唯一锚点，上游可能改过结构")
    path.write_text(text.replace(old, new, 1), encoding="utf-8")
    return True


def main() -> None:
    if len(sys.argv) != 2:
        raise SystemExit("用法: patch-vantage-rail-default.py <源码树>")

    theme = locate(pathlib.Path(sys.argv[1]))
    changed = []

    for rel, old, new in (
        (HEADER_REL, HEADER_OLD, HEADER_NEW),
        (MENU_REL, MENU_OLD, MENU_NEW),
    ):
        target = theme / rel
        if not target.is_file():
            raise SystemExit(f"ERROR: 缺少文件 {target}")
        if patch(target, old, new):
            changed.append(rel)

    if changed:
        print("vantage 侧栏默认展开：已改 " + ", ".join(changed))
    else:
        print("vantage 侧栏默认展开：已经是目标状态，跳过")


if __name__ == "__main__":
    main()
