"""校验应用语言资源，将图标、快捷键和界面文案同步到单文件原型。默认只检查。"""
import argparse
import base64
import hashlib
import json
from pathlib import Path
import plistlib
import re

root = Path(__file__).resolve().parents[1]
source = root / "Sources/Twinly"
page = root / "Prototype/Luma.html"


def translations(html, shortcuts, info):
    """原型可以使用原生词表，反方向没有依赖。检查缺词、重复、参数和系统权限说明。"""
    directory = source / "Localization"
    languages = info["CFBundleLocalizations"]
    if languages != ["zh-Hans", "en", "es", "ar", "hi", "ru", "fr", "pt"]:
        raise ValueError("应用语言声明与词表约定不一致")
    native = {}
    combined = {}
    for path in (directory / "Messages.json", page.with_name("Translations.json")):
        catalog_data = json.loads(path.read_text(encoding="utf-8"))
        if catalog_data["languages"] != languages:
            raise ValueError(f"{path.name} 的语言顺序不一致")
        for row in catalog_data["rows"]:
            if len(row) != len(languages) or not all(isinstance(s, str) and s.strip() for s in row):
                raise ValueError(f"{path.name} 翻译不完整：{row[:1]}")
            key = row[0]
            if key in combined:
                raise ValueError(f"翻译键重复：{key}")
            markers = sorted(re.findall(r"\{\d+\}", key))
            for lc, value in zip(languages, row):
                if sorted(re.findall(r"\{\d+\}", value)) != markers:
                    raise ValueError(f"{lc} 翻译的参数不一致：{key}")
            combined[key] = row
        if path.parent == directory:
            native.update(combined)

    # 除对照检查固定文案外，快捷键的分类、标题、说明和手势还来自 Swift 原始目录。
    # 始终保留键位的原始标识，避免语言偏好改变键盘事件的分发。
    required = {"常用操作", "回车", "空格", "在 Twinly 中显示", "文件夹"}
    for row in json.loads("[" + shortcuts + "]"):
        required.update(row[i] for i in (0, 1, 3, 4) if row[i])
    for file in source.glob("*.swift"):
        for literal in re.findall(r'\bL\(("(?:\\.|[^"\\])*")', file.read_text(encoding="utf-8")):
            required.add(json.loads(literal))
    if required - native.keys():
        raise ValueError("原生界面缺少翻译：" + repr(sorted(required - native.keys())))
    used = set(re.findall(r"\btr\('([^']+)'", html))
    if used - combined.keys():
        raise ValueError("原型缺少翻译：" + repr(sorted(used - combined.keys())))

    # 系统权限对话框由 macOS 读取 .lproj，不能依赖应用启动后的翻译逻辑。
    system_keys = {k: v for k, v in info.items() if k.endswith("UsageDescription")}
    system_keys["文件夹"] = "文件夹"
    service = info["NSServices"][0]["NSMenuItem"]["default"]
    for index, lc in enumerate(languages):
        bundle = directory / (lc + ".lproj")
        values = (bundle / "InfoPlist.strings").read_text(encoding="utf-8")
        services = (bundle / "ServicesMenu.strings").read_text(encoding="utf-8")
        label = json.dumps(native[service][index], ensure_ascii=False)
        if f'"{service}" = {label};' not in services.splitlines():
            raise ValueError(f"{lc} Finder 服务名称不一致")
        for name, key in system_keys.items():
            expected = json.dumps(native[key][index], ensure_ascii=False)
            if f'"{name}" = {expected};' not in values.splitlines():
                raise ValueError(f"{lc} 系统文案不一致：{name}")

    # JSON 作为脚本字面量写入。把 < 编码，防止翻译意外结束内嵌脚本。
    return ",\n".join(" " + json.dumps(row, ensure_ascii=False, separators=(",", ":")).replace("<", r"\u003c")
                       for row in combined.values())


def catalog(swift):
    # 仅支持 Shortcut.all 的单行字面量。格式改变时停止，避免静默丢失条目。
    sections = dict(re.findall(r'(\w+) = "([^"]+)"', swift.split("var symbolName")[0]))
    body = swift.split("static let all: [Shortcut] = [", 1)[1].split("\n    ]", 1)[0]
    rows = []
    for line in body.splitlines():
        if not line.strip():
            continue
        match = re.fullmatch(r'\.init\(\.(\w+), "([^"]+)"(?:, "([^"]+)")?(?:, action: \.(\w+))?'
                             r'(?:, note: "([^"]+)")?(?:, gesture: "([^"]+)")?'
                             r'(?:, trackpad: \.(\w+))?(, common: true)?\),?', line.strip())
        if not match:
            raise ValueError("无法同步快捷键条目 " + line)
        section, name, keys, action, note, gesture, trackpad, common = match.groups()
        row = [sections[section], name, keys or "", note or "", gesture or "", bool(common)]
        # 可配置的导航手势要带上稳定标识，避免按译名或键盘默认值分发。
        if trackpad:
            if not action or gesture:
                raise ValueError("触控板手势需要独立的操作标识 " + name)
            row.extend([action, trackpad])
        rows.append(row)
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
    parser.add_argument("--write", action="store_true", help="写回原型中的版本、图标、快捷键和多语言文案")
    args = parser.parse_args()
    html = page.read_text(encoding="utf-8")
    photos = html.split("const photos=", 1)[1].split("}", 1)[0] + "}"
    if hashlib.sha256(photos.encode()).hexdigest() != "11bab6b325e88ff2e98c484b435ff19a767bf6f5ea921b2889659f2164b6d88b":
        raise SystemExit("原型示例照片发生变化，请核对素材来源与窗口测试")
    icon = base64.b64encode((source / "Twinly.png").read_bytes()).decode()
    rows = catalog((source / "ShortcutGuide.swift").read_text(encoding="utf-8"))
    updated = replace_block(html, 'id="twinlyIcon" href="data:image/png;base64,', '"', icon)
    updated = replace_block(updated, "const guideRows=[\n", "\n]", rows)
    info = plistlib.loads((root / "Resources/Info.plist").read_bytes())
    updated = replace_block(updated, "const translationRows=[\n", "\n]", translations(html, rows, info))
    # 演示从当前源码版本开始，下一补丁号只用于模拟，不读取或改动实际更新源。
    version = info["CFBundleShortVersionString"]
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version):
        raise ValueError("应用版本应为三段数字")
    series, patch = version.rsplit(".", 1)
    updated = replace_block(updated, "const updateDemo={version:'", "',automatic:",
                            f"{version}',next:'{series}.{int(patch) + 1}")
    if updated != html:
        if not args.write:
            raise SystemExit("原型未同步，请执行 python3 Scripts/sync_prototype.py --write")
        # 与网站按字节同步。Windows 下也保持 LF，避免浏览器示例与发布文件不一致。
        page.write_bytes(updated.encode("utf-8"))
    print("原型版本、图标、快捷键、示例照片、八语词表与系统权限说明校验通过")
