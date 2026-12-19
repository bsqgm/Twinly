"""将原生图标和快捷键目录同步到单文件原型。默认只检查。"""
import argparse
import base64
import hashlib
import json
from pathlib import Path
import re

root = Path(__file__).resolve().parents[1]
source = root / "Sources/Twinly"
page = root / "Prototype/Luma.html"


def catalog(swift):
    # 仅支持 Shortcut.all 的单行字面量。格式改变时停止，避免静默丢失条目。
    sections = dict(re.findall(r'(\w+) = "([^"]+)"', swift.split("var symbolName")[0]))
    body = swift.split("static let all: [Shortcut] = [", 1)[1].split("\n    ]", 1)[0]
    rows = []
    for line in body.splitlines():
        if not line.strip():
            continue
        match = re.fullmatch(r'\.init\(\.(\w+), "([^"]+)"(?:, "([^"]+)")?(?:, action: \.\w+)?'
                             r'(?:, note: "([^"]+)")?(?:, gesture: "([^"]+)")?(, common: true)?\),?', line.strip())
        if not match:
            raise ValueError("无法同步快捷键条目 " + line)
        section, name, keys, note, gesture, common = match.groups()
        rows.append([sections[section], name, keys or "", note or "", gesture or "", bool(common)])
    if not rows or sections.get("common") != "常用操作":
        raise ValueError("未找到完整快捷键目录")
    return ",\n".join(" " + json.dumps(row, ensure_ascii=False).replace("<", r"\u003c") for row in rows)


def replace_block(text, start, end, value):
    if text.count(start) != 1:
        raise ValueError("缺少或重复的原型标记 " + start)
    before, after = text.split(start)
    _, tail = after.split(end, 1)
    return before + start + value + end + tail


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--write", action="store_true", help="写回原型中的图标和快捷键目录")
    args = parser.parse_args()
    html = page.read_text(encoding="utf-8")
    photos = html.split("const photos=", 1)[1].split("}", 1)[0] + "}"
    if hashlib.sha256(photos.encode()).hexdigest() != "11bab6b325e88ff2e98c484b435ff19a767bf6f5ea921b2889659f2164b6d88b":
        raise SystemExit("原型示例照片发生变化，请核对素材来源与窗口测试")
    icon = base64.b64encode((source / "Twinly.png").read_bytes()).decode()
    rows = catalog((source / "ShortcutGuide.swift").read_text(encoding="utf-8"))
    updated = replace_block(html, 'id="twinlyIcon" href="data:image/png;base64,', '"', icon)
    updated = replace_block(updated, "const guideRows=[\n", "\n]", rows)
    if updated != html:
        if not args.write:
            raise SystemExit("原型未同步，请执行 python3 Scripts/sync_prototype.py --write")
        page.write_text(updated, encoding="utf-8")
    print("原型图标、快捷键和示例照片校验通过")
