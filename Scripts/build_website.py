#!/usr/bin/env python3
"""用 Python 标准库生成官网。默认只检查，不扫描或打包工作目录。"""

from __future__ import annotations

import argparse
import json
import plistlib
import re
import zipfile

import releases
from html import escape
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
WEB = ROOT / "Prototype" / "Website"
ORIGIN = "https://twinly-mac.pages.dev"
REPO = releases.REPO
# 键是 HTML 和 hreflang 使用的语言标记，最后一项只供 Open Graph 表示地区格式。
LOCALES = {
    "zh-Hans": ("简体中文", "中", "zh_CN"),
    "en": ("English", "EN", "en_US"),
    "es": ("Español", "ES", "es_ES"),
    "ar": ("العربية", "ع", "ar_SA"),
    "hi": ("हिन्दी", "हि", "hi_IN"),
    "ru": ("Русский", "RU", "ru_RU"),
    "fr": ("Français", "FR", "fr_FR"),
    "pt": ("Português", "PT", "pt_BR"),
}
ROUTES = {lang: "/" if lang == "zh-Hans" else f"/{lang}/" for lang in LOCALES}
# 每种主题独立互链。语言菜单、canonical、站点地图和文章索引都用这组固定路径。
PAGES = {"home": "", "switch": "guides/windows-to-mac/", "pane": "guides/dual-pane/"}
PAGE_URLS = {page: {lang: ORIGIN + root + suffix for lang, root in ROUTES.items()}
             for page, suffix in PAGES.items()}
URLS = PAGE_URLS["home"]
APPLE_LOCALES = dict(zip(LOCALES, ("zh-cn", "en-us", "es-es", "ar-sa", "hi-in", "ru-ru", "fr-fr", "pt-br")))
FAQ = ("windows", "panes", "install", "access", "privacy", "demo", "conflict", "trash", "templates",
       "sizes", "terminal", "finder", "language", "updates", "reinstall", "stats")
PHOTOS = ("alpenglow", "aurora", "milky-way", "ocean")
INFO = plistlib.loads((ROOT / "Resources/Info.plist").read_bytes())
SOURCE_VERSION = INFO["CFBundleShortVersionString"]
# 版本摘要跟随官网下载入口。Sparkle 更新源永远只读已验签的正式记录。
RELEASES, FEED = releases.catalog(json.loads((WEB / "releases.json").read_text(encoding="utf-8")), INFO)
MANUAL = releases.manual_download(json.loads((WEB / "manual-download.json").read_text(encoding="utf-8")))


def website_download() -> releases.Release | releases.ManualDownload | None:
    """一旦有正式版，所有入口同时切换到正式版，不再推荐手动预发布包。"""
    return RELEASES[0] if RELEASES else MANUAL


def uses_name_dialog(item: releases.Download | None) -> bool:
    """只为仍使用改名对话框的首个预览包附注，避免后续下载沿用旧说明。"""
    return isinstance(item, releases.ManualDownload) and (item.version, item.preview) == ("0.3.0", 1)


def checks_input_monitoring(item: releases.Download | None) -> bool:
    """旧手动包仍检查输入监控。以实际下载为准，避免源码同版本号导致说明混淆。"""
    return isinstance(item, releases.ManualDownload) and (item.version, item.preview) in {
        ("0.3.0", 1), ("0.3.1", 1),
    }


def terminal_needs_source(item: releases.Download | None) -> bool:
    """下载区的构建号 6 及更早版本没有终端入口。同版本号的当前源码已支持。"""
    return item is not None and item.build <= 6


def automatic_folder_sizes(item: releases.Download | None) -> bool:
    """构建 8 起默认统计。仅提供源码时，说明当前代码的行为。"""
    return item is None or item.build >= 8


VERSION = website_download().version if website_download() else SOURCE_VERSION
TEMPLATE = (WEB / "template.html").read_text(encoding="utf-8")
PREVIEW = WEB / "index.html"
SLOT = re.compile(r"{{([a-zA-Z][a-zA-Z0-9]*)}}")
# 固定分区只处理模板本身，保持译文与模板指令分离。外层先处理，再选择对应的文章。
BLOCKS = {key: re.compile(r"^ *{{#" + key + r"}}\n(.*?)^ *{{/" + key + r"}}\n", re.M | re.S)
          for key in ("home", "article", "switch", "pane", "analytics", "manual", "nameDialog",
                      "inputMonitoring", "terminalSource")}


def alternates(page: str) -> dict[str, str]:
    urls = PAGE_URLS[page]
    return {**urls, "x-default": urls["zh-Hans"]}


def minimum_system() -> str:
    """开发中的系统要求可能先于正式版调整，下载提示始终描述实际分发的镜像。"""
    item = website_download()
    return item.minimum if item else INFO["LSMinimumSystemVersion"]


def translations() -> dict[str, dict[str, str]]:
    """复用应用中的命令和原型里的示例目录名。缺列、少行或占位符错误时停止发布。"""
    catalog = json.loads((WEB / "content.json").read_text(encoding="utf-8"))
    if catalog["languages"] != list(LOCALES):
        raise ValueError("官网语言顺序与模板不匹配")
    messages = catalog["messages"]
    for filename, names in (
        ("Sources/Twinly/Localization/Messages.json", {
            "shortcuts": "快捷键", "move": "移动", "copy": "复制", "suffix": " 副本",
            "action": "操作", "open": "打开", "rename": "重命名", "quickLook": "快速预览",
            "spaceKey": "空格", "releaseNotes": "查看更新日志",
            "checkUpdates": "检查更新…", "noRelease": "暂无可用安装包", "updateTitle": "软件更新",
            "automaticUpdates": "自动检查更新",
            "gestureTitle": "触控板手势", "gesturePinch": "双指向内捏合",
            "gestureSpread": "双指向外张开", "gestureParent": "返回上级目录",
            "keyCopyPath": "复制完整路径", "keyTerminal": "在终端中打开当前文件夹",
            "externalApps": "外部应用", "tabbyFolder": "在 {0} 中打开",
            "tabbyContaining": "在 {0} 中打开所在文件夹",
            "sizeColumn": "大小", "moreActions": "更多操作",
            "measure": "统计文件夹大小", "measureHere": "统计此目录下的文件夹大小",
            "statusOn": "已开启", "statusOff": "已关闭", "viewSettings": "显示与设置",
        }),
        ("Prototype/Translations.json", {
            "projects": "设计项目", "exports": "交付文件", "references": "参考素材",
            "branding": "品牌资产", "landscapes": "风景摄影",
        }),
    ):
        source = json.loads((ROOT / filename).read_text(encoding="utf-8"))
        if source["languages"] != list(LOCALES):
            raise ValueError(f"{filename} 的语言顺序不一致")
        rows = {row[0]: row for row in source["rows"]}
        for key, label in names.items():
            messages[key] = rows[label]

    # 分开替换源码和正式包的最低系统，保留各语言的词序和「及以上」写法。
    item = website_download()
    download_keys = ("requires", "sizesDescription", "manualDescription", "legacyManualDescription")
    for key in ("description", "requirements", *download_keys):
        minimum = minimum_system() if key in download_keys else INFO["LSMinimumSystemVersion"]
        if any(text.count("{systemVersion}") != 1 for text in messages[key]):
            raise ValueError(f"{key} 缺少最低系统版本占位符")
        messages[key] = [text.replace("{systemVersion}", minimum.removesuffix(".0")) for text in messages[key]]
    messages["sourceRequirements"] = messages["requirements"]
    # 旧包仍可单独回退。问答、搜索摘要和桌面设置说明均跟随实际下载，不依赖开发中的版本号。
    messages["desktopNote"] = messages["manualDesktop" if checks_input_monitoring(item) else "desktopAccess"]
    needs_source = terminal_needs_source(item)
    if needs_source:
        messages["paneDescription"] = messages["legacyPaneDescription"]
    if RELEASES:
        messages["requirements"] = [f"{os} · {step}" for os, step in zip(messages["requires"], messages["downloadInfo"])]
        messages["description"] = messages["releaseDescription"]
    elif MANUAL:
        messages["requirements"] = [f"{os} · {step}" for os, step in zip(messages["requires"], messages["manualInfo"])]
        if automatic_folder_sizes(item):
            messages["description"] = messages["sizesDescription"]
        else:
            messages["description"] = messages["legacyManualDescription" if needs_source else "manualDescription"]
        messages["download"] = messages["manualDownload"]

    # 主页问答直接复用对应指南的可见回答，避免改了正文却漏改搜索摘要。
    for topic, question, answer in (("windows", "switchHeading", "switchIntro"),
                                    ("panes", "paneHeading", "paneIntro"),
                                    ("install", "installQ", "requirements")):
        messages[topic + "Q"] = messages[question]
        messages[topic + "A"] = messages[answer]

    # 命令及设置名称与各国语言的实际界面一致。照片名仍由浏览器在操作时填入。
    for key in ("tabbyFolder", "tabbyContaining"):
        if any(text.count("{0}") != 1 for text in messages[key]):
            raise ValueError(f"{key} 缺少应用名占位符")
        messages[key] = [text.replace("{0}", "Tabby") for text in messages[key]]
    replacements = {
        # 旧版仍可通过菜单检查，只有新版手动安装包提供每日检查开关。
        "manualUpdates": {"{checkUpdates}": messages["checkUpdates"], "{releaseNotes}": messages["releaseNotes"],
                          "{automaticUpdates}": messages["automaticUpdates"], "{updateTitle}": messages["updateTitle"]},
        "sourceUpdates": {"{checkUpdates}": messages["checkUpdates"], "{updateTitle}": messages["updateTitle"]},
        "gestureSettings": {"{gestures}": messages["gestureTitle"]},
        "sizesManual": {"{version}": [VERSION] * len(LOCALES), "{measure}": messages["measure"]},
        "sizesAuto": {"{measure}": messages["measure"]},
        "sizesNotes": {"{on}": messages["statusOn"], "{off}": messages["statusOff"],
                       "{settings}": messages["viewSettings"]},
        "sizesExample": {"{projects}": messages["projects"], "{branding}": messages["branding"],
                         "{size}": messages["sizeColumn"], "{more}": messages["moreActions"],
                         "{here}": messages["measureHere"]},
        "terminalA": {"{apps}": messages["externalApps"]},
        "terminalLegacy": {"{version}": [VERSION] * len(LOCALES)},
        "terminalTarget": {"{folder}": messages["tabbyFolder"], "{containing}": messages["tabbyContaining"]},
    }
    for key, row in messages.items():
        if len(row) != len(LOCALES) or any(not text.strip() for text in row):
            raise ValueError(f"{key} 存在缺失的翻译")
        expected = ["{file}"] if key in ("selected", "moved", "copied") else list(replacements.get(key, {}))
        if any(sorted(re.findall(r"\{[^{}]*\}", text)) != sorted(expected) for text in row):
            raise ValueError(f"{key} 的占位符错误")
    for key, slots in replacements.items():
        for placeholder, labels in slots.items():
            messages[key] = [text.replace(placeholder, label) for text, label in zip(messages[key], labels)]
    # 替换完成后再复用说明，保持问答、更新日志与搜索摘要一致。
    messages["updatesA"] = messages["signedUpdates" if RELEASES else "manualUpdates" if MANUAL else "sourceUpdates"]
    messages["sizesA"] = messages["sizesAuto" if automatic_folder_sizes(item) else "sizesManual"]
    if needs_source:
        # 安装限制也出现在问答摘要中，避免搜索结果把源码能力误标为下载包功能。
        messages["terminalA"] = [
            ("" if lang == "zh-Hans" else " ").join((answer, warning))
            for lang, answer, warning in zip(LOCALES, messages["terminalA"], messages["terminalLegacy"])
        ]
    return {
        lang: {key: row[i] for key, row in messages.items()}
        for i, lang in enumerate(LOCALES)
    }


def screenshot(lang: str, mode: str, preview: bool = False) -> str:
    """原生版和原型截图标明各自来源，发布路径只映射需要的图片。"""
    if lang == "zh-Hans":
        prefix = "../../Docs/" if preview else "/images/windows/"
        return f"{prefix}Twinly-{mode.title()}.png"
    return f"/images/windows/{lang}-{mode}.webp"


def apple_url(lang: str, article: str) -> str:
    return f"https://support.apple.com/{APPLE_LOCALES[lang]}/{article}"


def questions(texts: dict[str, str], articles: dict[str, str]) -> str:
    """折叠项正文与 JSON-LD 保持一致，教程、安装步骤另作可直接访问的链接。"""
    related = {
        "windows": ("article_click", articles["switch"], texts["switchLabel"]),
        "panes": ("article_click", articles["pane"], texts["paneLabel"]),
        "sizes": ("article_click", articles["pane"] + "#sizes", texts["sizesTitle"]),
        "install": ("install_click", "#install", texts["install"]) if website_download() else
                   ("install_click", "#build", texts["build"]),
        "updates": ("release_notes", "#releases", texts["releaseNotes"]),
    }
    if terminal_needs_source(website_download()):
        related["terminal"] = ("install_click", "#build", texts["build"])
    rows = []
    for key in FAQ:
        body = f'<p>{texts[key + "A"]}</p>'
        if key in related:
            event, href, label = related[key]
            body += f'\n          <a href="{href}" data-event="{event}">{label}</a>'
        elif key == "access":
            # 权限区在进入视口时已有统计，页内跳转不再重复触发。
            body += f'\n          <a href="#permissions">{texts["accessTitle"]}</a>'
        rows.append(
            f'<details id="faq-{key}">\n          <summary>{texts[key + "Q"]}</summary>\n'
            f'          {body}\n        </details>'
        )
    return "\n        ".join(rows)


def structured_data(lang: str, t: dict[str, str], page: str) -> str:
    """同一应用使用稳定标识，网页和指南使用各自的规范地址。所有内容来自实际展示的译文。"""
    site_id = ORIGIN + "/#website"
    product_id = ORIGIN + "/#software"
    item = website_download()
    url = PAGE_URLS[page][lang]
    image = ORIGIN + screenshot(lang, "light")
    guide = page != "home"
    document = {
        "@type": "WebPage", "@id": url + "#page", "url": url, "inLanguage": lang,
        "name": t[page + "Title" if guide else "title"],
        "description": t[page + "Description" if guide else "description"],
        "isPartOf": {"@id": site_id}, "about": {"@id": product_id},
        "mainEntity": {"@id": url + "#article" if guide else product_id},
    }
    graph = [
        {
            "@type": "WebSite", "@id": site_id, "url": ORIGIN + "/",
            "name": "Twinly", "inLanguage": list(LOCALES),
        },
        {
            "@type": "SoftwareApplication", "@id": product_id, "name": "Twinly",
            "url": URLS[lang], "description": t["description"],
            "identifier": INFO["CFBundleIdentifier"], "installUrl": URLS[lang] + "#install",
            "softwareVersion": VERSION, "applicationCategory": "UtilitiesApplication",
            **({"downloadUrl": item.url, "releaseNotes": URLS[lang] + "#releases"} if item else {}),
            "operatingSystem": f"macOS {minimum_system()}+",
            "inLanguage": list(LOCALES), "sameAs": REPO,
            "screenshot": image, "image": ORIGIN + "/Twinly.svg",
            "featureList": [t["paneLabel"], t["shortcutTitle"], t["keyRename"], t["keyCut"],
                            t["keyNew"], t["measure"], t["gestureTitle"], t["updateTitle"],
                            *([] if terminal_needs_source(item) else [t["keyTerminal"]])],
        },
        document,
    ]
    if guide:
        document["breadcrumb"] = {"@id": url + "#breadcrumb"}
        sources = [REPO + "/blob/main/Docs/Guide.md"]
        if page == "switch":
            sources.extend(apple_url(lang, path) for path in ("102650", "guide/mac-help/mchlp1144/mac"))
        graph.extend([{
            "@type": "TechArticle", "@id": url + "#article", "url": url,
            "mainEntityOfPage": {"@id": document["@id"]}, "about": {"@id": product_id},
            "headline": t[page + "Heading"], "description": document["description"],
            "inLanguage": lang, "image": image, "citation": sources,
        }, {
            "@type": "BreadcrumbList", "@id": url + "#breadcrumb", "itemListElement": [
                {"@type": "ListItem", "position": 1, "name": t["home"], "item": URLS[lang]},
                {"@type": "ListItem", "position": 2, "name": t[page + "Label"], "item": url},
            ],
        }])
    else:
        document["hasPart"] = [{"@id": url + "#faq"}]
        document["relatedLink"] = [PAGE_URLS[key][lang] for key in PAGES if key != "home"]
        graph.append({
            "@type": "FAQPage", "@id": URLS[lang] + "#faq", "inLanguage": lang,
            "name": t["faqTitle"], "isPartOf": {"@id": site_id},
            "about": {"@id": product_id},
            "mainEntity": [
                {
                    "@type": "Question", "name": t[key + "Q"], "url": url + "#faq-" + key,
                    "acceptedAnswer": {"@type": "Answer", "text": t[key + "A"]},
                }
                for key in FAQ
            ],
        })
    # 即使译文中含有 HTML 结束标签，写入 JSON-LD 时也不能提前闭合脚本。
    payload = json.dumps({"@context": "https://schema.org", "@graph": graph}, ensure_ascii=False)
    return payload.replace("<", r"\u003c")


def metadata(lang: str, t: dict[str, str], verification: str, *, page: str, candidate: bool) -> str:
    """索引地址与语言互链保持绝对路径。只有正式根页面需要站长验证。"""
    url = PAGE_URLS[page][lang]
    is_home = page == "home"
    title = escape(t["title" if is_home else page + "Title"])
    description = escape(t["description" if is_home else page + "Description"])
    tags = [
        '<meta name="robots" content="noindex,follow">' if candidate else
        '<meta name="robots" content="index,follow,max-image-preview:large">',
        f'<link rel="canonical" href="{url}">',
        *(f'<link rel="alternate" hreflang="{key}" href="{href}">' for key, href in alternates(page).items()),
        '<meta property="og:type" content="website">' if is_home else '<meta property="og:type" content="article">',
        '<meta property="og:site_name" content="Twinly">',
        f'<meta property="og:url" content="{url}">',
        f'<meta property="og:locale" content="{LOCALES[lang][2]}">',
        *(f'<meta property="og:locale:alternate" content="{locale[2]}">'
          for key, locale in LOCALES.items() if key != lang),
        f'<meta property="og:title" content="{title}">',
        f'<meta property="og:description" content="{description}">',
        f'<meta property="og:image" content="{ORIGIN}{screenshot(lang, "light")}">',
        '<meta property="og:image:width" content="1320">',
        '<meta property="og:image:height" content="800">',
        f'<meta property="og:image:alt" content="{escape(t["window"])}">',
        '<meta name="twitter:card" content="summary_large_image">',
        f'<script type="application/ld+json">{structured_data(lang, t, page)}</script>',
    ]
    if is_home and ROUTES[lang] == "/" and verification:
        tags.insert(0, f'<meta name="google-site-verification" content="{escape(verification)}">')
    return "\n  ".join(tags)


def release_section(lang: str, texts: dict[str, str]) -> str:
    """历史版本直接下载到对应的版本标签。更新说明是纯文本，不能向页面插入 HTML。"""
    if not RELEASES and MANUAL:
        # 下载记录回退时，保留各批次实际提供的功能说明。
        if uses_name_dialog(MANUAL):
            notes = texts["manualDialogNotes"]
        elif terminal_needs_source(MANUAL):
            notes = texts["manualNotes"]
        elif automatic_folder_sizes(MANUAL):
            notes = texts["sizesNotes"]
        else:
            notes = texts["terminalNotes"]
        return (
            f'<p><strong><bdi>Twinly {MANUAL.version}</bdi> · {texts["manualLabel"]}</strong>'
            f' · <time dir="ltr">{MANUAL.date}</time></p>'
            f'<p>{notes}</p>'
        )
    if not RELEASES:
        return (f'<p><strong>{texts["noRelease"]}</strong></p>'
                f'<p><bdi>Twinly {escape(SOURCE_VERSION)}</bdi> · {texts["sizesNotes"]}</p>')
    rows = []
    for i, item in enumerate(RELEASES):
        label = f'Twinly {item.version} · macOS {item.minimum}+ · {item.length / 1048576:.1f} MB'
        rows.append(
            '<details' + (' open' if i == 0 else '') + '>'
            f'<summary><bdi>{label}</bdi></summary><time dir="ltr">{item.date}</time>'
            f'<p>{escape(item.notes[lang])}</p>'
            f'<a data-event="download_click" data-version="{item.version}" href="{item.url}">'
            f'{texts["download"]} · <bdi>{item.filename}</bdi></a>'
            f'<code dir="ltr">SHA-256 · {item.sha256}</code></details>'
        )
    return "\n".join(rows)


def render(lang: str, t: dict[str, str], verification: str = "", *, page: str = "home",
           preview: bool = False, candidate: bool = False) -> str:
    """模板只允许固定槽位。一般译文只作文本节点或属性值，HTML 片段在本函数内组装。"""
    # 只有正式站包含统计脚本、同意面板和偏好入口。静态预览的正文与结构化回答都要匹配。
    tracking = not (preview or candidate)
    is_home = page == "home"
    item = website_download()
    manual = isinstance(item, releases.ManualDownload)
    active = {page}
    if manual:
        active.add("manual")
    if uses_name_dialog(item):
        active.add("nameDialog")
    if checks_input_monitoring(item):
        active.add("inputMonitoring")
    if terminal_needs_source(item):
        active.add("terminalSource")
    if not is_home:
        active.add("article")
    if tracking:
        active.add("analytics")
    template = TEMPLATE
    for name, block in BLOCKS.items():
        template = block.sub(r"\1" if name in active else "", template)
    if not tracking:
        t = {**t, "statsA": t["candidateStatsA"]}
    local_root = lang == "zh-Hans"
    languages = []
    for code, (name, _, _) in LOCALES.items():
        href = PAGE_URLS[page][code] if preview else ROUTES[code] + PAGES[page]
        if preview and lang == code:
            href = "index.html"
        current = ' aria-current="page"' if lang == code else ""
        languages.append(
            f'<a href="{href}" lang="{code}" hreflang="{code}" dir="auto"{current}>{name}</a>'
        )

    texts = {key: escape(value) for key, value in t.items()}
    if lang == "ar":
        # 文字按阿拉伯语方向阅读，保留版本号、文件名、扩展名和快捷键的物理顺序。
        texts["sizesA"] = re.sub(r"Twinly \d+\.\d+\.\d+", r'<bdi dir="ltr">\g<0></bdi>', texts["sizesA"])
        texts["manualNames"] = re.sub(r"\d+\.\d+\.\d+-preview\.\d+", r'<bdi dir="ltr">\g<0></bdi>', texts["manualNames"])
        for key in ("switchRenameBody", "switchMoveBody", "paneStep1Body", "paneConflictBody", "paneTip",
                    "terminalA", "terminalExample", "terminalNotes"):
            texts[key] = re.sub(r"Aurora(?: نسخة)?\.jpg|Plan\.(?:draft|final)(?:\.pdf)?|\.pdf|[⇧⌥]*⌘[A-Z]",
                                r'<bdi dir="ltr">\g<0></bdi>', texts[key])
    root = ROUTES[lang]
    articles = {key: PAGE_URLS[key][lang] if preview else root + path
                for key, path in PAGES.items() if key != "home"}
    aria = ' aria-describedby="manual-warning"' if manual else ""
    fragments = {
        "lang": lang, "dir": "rtl" if lang == "ar" else "ltr",
        "head": '<meta name="robots" content="noindex">' if preview else
                metadata(lang, t, verification, page=page, candidate=candidate),
        "homePath": "" if is_home else root,
        "switchURL": articles["switch"], "paneURL": articles["pane"],
        "skipTarget": "#demo" if is_home else "#article",
        "skip": texts["skip"] if is_home else texts["guideSkip"],
        "heroClass": "hero" if is_home else "guide-header",
        "icon": "../../Resources/Twinly.svg" if preview else "/Twinly.svg",
        "assets": "" if preview else "/",
        "repoURL": REPO, "version": escape(VERSION), "sourceVersion": escape(SOURCE_VERSION),
        "releaseList": release_section(lang, texts) if is_home else "",
        "guideInstall": texts["install"] if item else texts["build"],
        "guideTarget": "#install" if item else "#build",
        "heroInstall": (
            f'<a class="button secondary" href="#install" data-event="install_click">'
            f'<svg class="icon" aria-hidden="true"><use href="#apple"/></svg>{texts["install"]}</a>'
            if not item else ""
        ),
        "downloadButton": (
            f'<a class="button primary" href="{item.url}" data-event="download_click" '
            f'data-version="{item.version}"{aria}><svg class="icon" aria-hidden="true"><use href="#apple"/></svg>'
            f'{texts["download"]}</a>' if item else ""
        ),
        "demoStyle": "secondary" if item else "primary",
        "sourceStyle": "secondary" if item else "primary",
        "releaseVersion": f'<bdi>v{VERSION}</bdi><span aria-hidden="true">·</span>' if item else "",
        "sourceNotice": f'<p>{texts["sourceRequirements"]}</p>' if item else "",
        "demoURL": ("../Luma.html" if preview else "/demo/") + f"?lang={lang}&amp;example=photos",
        "light": screenshot(lang, "light", preview), "dark": screenshot(lang, "dark", preview),
        "traffic": '<span class="traffic" aria-hidden="true"><i></i><i></i><i></i></span>' if local_root else "",
        "space": "" if local_root else " ",
        "languages": "\n            ".join(languages), "languageCode": LOCALES[lang][1],
        "questions": questions(texts, articles) if is_home else "",
    }
    if manual:
        fragments.update({
            "manualFile": item.filename, "manualSize": f"{item.length / 1_000_000:.1f} MB",
            "manualHash": item.sha256, "checksumURL": item.url + ".sha256",
            "appleHelpURL": apple_url(lang, "102445"),
        })
    if not is_home:
        other = "pane" if page == "switch" else "switch"
        fragments.update({
            "title": texts[page + "Title"], "description": texts[page + "Description"],
            "articleLabel": texts[page + "Label"], "articleHeading": texts[page + "Heading"],
            "articleIntro": texts[page + "Intro"],
            "otherURL": articles[other], "otherHeading": texts[other + "Heading"],
            "appleKeysURL": apple_url(lang, "102650"),
            "appleRenameURL": apple_url(lang, "guide/mac-help/mchlp1144/mac"),
        })
    if local_root:
        # 只收紧中文全角标点，不影响其他语言的单词断行。
        for key in ("headline", "tagline"):
            value = texts[key]
            texts[key] = value[:-1] + f"<span>{value[-1]}</span>"
    values = {**texts, **fragments}
    html = SLOT.sub(lambda match: values[match[1]], template)
    # 下载和源码提示按发布状态择一显示。移除空槽位带来的空白行，不影响命令示例。
    html = re.sub(r"^[ \t]+\n", "", html, flags=re.MULTILINE)
    if "{{" in html:
        raise ValueError(f"存在未处理的官网模板片段：{page}/{lang}")
    return html


def sitemap() -> str:
    """站点地图与 HTML 中的替代链接共用一组映射；不把折叠项或演示参数当作新页面。"""
    entries = []
    for page, urls in PAGE_URLS.items():
        links = "\n".join(
            f'    <xhtml:link rel="alternate" hreflang="{code}" href="{href}"/>'
            for code, href in alternates(page).items()
        )
        entries.extend(f"  <url>\n    <loc>{url}</loc>\n{links}\n  </url>" for url in urls.values())
    return (
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9" '
        'xmlns:xhtml="http://www.w3.org/1999/xhtml">\n' + "\n".join(entries) + "\n</urlset>\n"
    )


def facts(translated: dict[str, dict[str, str]]) -> str:
    """供人和工具核对的简短来源目录。产品说明仍以可索引的 HTML 和仓库文档为准。"""
    en = translated["en"]
    item = website_download()
    lines = [
        "# Twinly — Dual-pane file manager for Mac", "", f"> {en['description']}", "",
        f"Twinly {VERSION} · {en['requires']} · {en['chips']} · {INFO['CFBundleIdentifier']}", "",
        "## Product pages", "",
        *(f"- [{LOCALES[code][0]}]({url})" for code, url in URLS.items()),
        "", f"## {en['guidesTitle']}", "",
        *(f"- [{translated[code][page + 'Heading']}]({url})"
          for page, urls in PAGE_URLS.items() if page != "home" for code, url in urls.items()),
        "", en["switchIntro"], "", en["aliasInline"], "", en["groupNames"],
        *(["", en["manualNames"]] if uses_name_dialog(item) else []),
        "", en["paneIntro"], "", en["conflictA"], "", en["trashA"],
        "", f"- [{en['shortcuts']}]({URLS['en']}#shortcuts)",
        f"- [{en['demoLabel']}]({URLS['en']}#demo)",
        "", f"## {en['sizesQ']}", "", en["sizesA"], "", en["sizesExample"], "", en["sizesScope"],
        "", f"- [{en['sizesTitle']}]({PAGE_URLS['pane']['en']}#sizes)",
        f"- [{en['measure']}]({URLS['en']}#faq-sizes)",
        "", f"## {en['terminalQ']}", "", en["terminalA"], "", en["terminalIntro"], "", en["terminalTarget"],
        "", f"- [{en['terminalTitle']}]({PAGE_URLS['pane']['en']}#terminal)",
        f"- [{en['keyTerminal']}]({URLS['en']}#faq-terminal)",
        "", f"## {en['gestureTitle']}", "", en["gestureIntro"], "",
        *(f"- {en[action]} — {en[result]}" for action, result in (
            ("gesturePinch", "gestureParent"), ("gestureSpread", "gestureEnter"),
            ("gestureSwipe", "gestureHistory"),
        )),
        "", en["gestureSettings"], "", f"- [{en['gestureTitle']}]({URLS['en']}#gestures)",
        "", "## Permissions and data", "",
        f"- [{en['accessQ']}]({URLS['en']}#faq-access)", "", en["accessA"], "",
        en["accessIntro"], "", en["filesBody"], "", en["desktopBody"],
        f"Twinly {VERSION} · {en['desktopNote']}",
        "", en["finderA"], "", en["privacyA"], "", en["demoA"],
        "", "## Installation and sources", "", en["requirements"], "",
        f"- [Installation]({URLS['en']}#install)",
        f"- [{en['updatesQ']}]({URLS['en']}#faq-updates)",
        "", en["updatesA"], "", en["reinstallA"], "",
        *([f"Twinly {VERSION} · {en['sizesNotes']}", ""] if not RELEASES and automatic_folder_sizes(item) else []),
        f"- [Release notes]({URLS['en']}#releases)",
        *([f"- [Download Twinly {VERSION}]({item.url})"] if item else []),
        *([f"- SHA-256: {item.sha256}", en["manualSafety"]] if isinstance(item, releases.ManualDownload) else []),
        f"- [Permissions]({URLS['en']}#permissions)",
        f"- [Questions and answers]({URLS['en']}#faq)",
        f"- [Source code]({REPO})",
        f"- [Guide in Chinese]({REPO}/blob/main/Docs/Guide.md)",
        f"- [Finder integration in Chinese]({REPO}/blob/main/Docs/SystemIntegration.md)", "",
    ]
    return "\n".join(lines)


def missing(translated: dict[str, dict[str, str]]) -> str:
    """顶级 404 让 Pages 返回真实的未找到状态，避免无效路径被映射为中文首页。"""
    choices = "\n".join(
        f'<p lang="{code}" dir="auto">{t["notFound"]} '
        f'<a href="{ROUTES[code]}">{escape(t["home"])}</a></p>'
        for code, t in translated.items()
    )
    return (
        '<!doctype html>\n<html lang="zh-Hans"><meta charset="utf-8">'
        '<meta name="viewport" content="width=device-width, initial-scale=1">'
        '<meta name="robots" content="noindex"><title>404 · Twinly</title>'
        '<link rel="stylesheet" href="/style.css"><main class="content missing">'
        '<h1>404 · Twinly</h1>\n' + choices + "\n</main></html>\n"
    )


def site_files(translated: dict[str, dict[str, str]], verification: str, *,
               candidate: bool = False, indexnow_key: str = "") -> dict[str, bytes]:
    """只列出公开的成品文件，私有配置、源码目录、测试截图和授权文件不会随站点打包。"""
    if candidate and (verification or indexnow_key):
        raise ValueError("新网址确认前不能携带旧站验证值")
    files = {
        **releases.update_files(RELEASES, FEED, MANUAL),
        "style.css": (WEB / "style.css").read_bytes(),
        "demo.js": (WEB / "demo.js").read_bytes(),
        "Twinly.svg": (ROOT / "Resources/Twinly.svg").read_bytes(),
        "demo/index.html": (ROOT / "Prototype/Luma.html").read_bytes(),
        "sitemap.xml": sitemap().encode(),
        "robots.txt": f"User-agent: *\nAllow: /\nSitemap: {ORIGIN}/sitemap.xml\n".encode(),
        "llms.txt": facts(translated).encode(),
        "404.html": missing(translated).encode(),
        "_headers": (
            "/*\n"
            "  X-Content-Type-Options: nosniff\n"
            "  Referrer-Policy: no-referrer\n"
            "  Permissions-Policy: camera=(), microphone=(), geolocation=()\n"
            "  X-Frame-Options: DENY\n"
            + ("" if candidate else "/demo/*\n")
            + "  X-Robots-Tag: noindex, follow\n"
            + "/latest.json\n  Cache-Control: no-cache, no-transform\n  X-Robots-Tag: noindex\n"
            + "/appcast.xml\n  Cache-Control: no-cache, no-transform\n  X-Robots-Tag: noindex\n"
        ).encode(),
    }
    if not candidate:
        files["analytics.js"] = (WEB / "analytics.js").read_bytes()
    if indexnow_key:
        # 只接收为这个站点单独生成的公开验证串，不复制任意凭据文件、目录或其他平台的令牌。
        if not re.fullmatch(r"[0-9a-f]{32}", indexnow_key):
            raise ValueError("IndexNow 验证串应使用 32 位小写十六进制字符")
        files[indexnow_key + ".txt"] = indexnow_key.encode("ascii")
    for item in PHOTOS:
        path = f"images/{item}.jpg"
        files[path] = (WEB / path).read_bytes()
    for lang, route in ROUTES.items():
        for page, suffix in PAGES.items():
            files[route.lstrip("/") + suffix + "index.html"] = render(
                lang, translated[lang], verification, page=page, candidate=candidate
            ).encode()
        for mode in ("light", "dark"):
            name = screenshot(lang, mode).lstrip("/")
            source = ROOT / "Docs" / Path(name).name if lang == "zh-Hans" else WEB / name
            files[name] = source.read_bytes()
    return files


def write_archive(target, files: dict[str, bytes]) -> None:
    # 固定条目次序与时间戳。相同输入重复构建不会因为系统时间改变发布锁的产物指纹。
    with zipfile.ZipFile(target, mode="x") as archive:
        for name, data in sorted(files.items()):
            archive.writestr(zipfile.ZipInfo(name), data, compress_type=zipfile.ZIP_DEFLATED)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, help="写到新目录，拒绝覆盖已有目录")
    parser.add_argument("--archive", type=Path, help="创建可直接上传 Pages 的 ZIP，拒绝覆盖已有文件")
    parser.add_argument("--refresh-preview", action="store_true", help="由模板刷新中文离线评审页")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--verification-file", type=Path, help="仅从仓库外读取 Google HTML 标签的公开 content 值")
    mode.add_argument("--candidate", action="store_true", help="构建待确认的新网址，禁止收录且不接入统计")
    parser.add_argument("--indexnow-key-file", type=Path, help="仅正式站从仓库外读取专用的 IndexNow 验证串")
    args = parser.parse_args()
    verification = ""
    if args.verification_file:
        if ROOT in args.verification_file.resolve().parents:
            parser.error("验证文件请保存在仓库外")
        verification = args.verification_file.read_text(encoding="utf-8-sig").strip()
        if not re.fullmatch(r"[A-Za-z0-9_-]{20,128}", verification):
            parser.error("站点验证文件应只包含 HTML 标签的 content 值")
    indexnow_key = ""
    if args.indexnow_key_file:
        if args.candidate or ROOT in args.indexnow_key_file.resolve().parents:
            parser.error("仅正式站接受仓库外的 IndexNow 验证文件")
        indexnow_key = args.indexnow_key_file.read_text(encoding="ascii").strip()

    # 先在内存中校验并生成所有结果，再打开目标。失败时不回收已有目录或用户文件。
    translated = translations()
    preview = render("zh-Hans", translated["zh-Hans"], preview=True).encode()
    files = site_files(translated, verification, candidate=args.candidate, indexnow_key=indexnow_key)
    for target in (args.output, args.archive):
        if target and (target.exists() or target.is_symlink() or ROOT in target.resolve().parents):
            parser.error("输出需要使用仓库之外的新目录或新 ZIP 路径")
    if args.output and args.archive and (
        args.output.resolve() == args.archive.resolve() or args.output.resolve() in args.archive.resolve().parents
    ):
        parser.error("请将 ZIP 放在网站输出目录之外")
    if args.refresh_preview:
        PREVIEW.write_bytes(preview)
    elif PREVIEW.read_bytes().replace(b"\r\n", b"\n") != preview:
        parser.error("评审页与当前文案或模板不一致，请先用 --refresh-preview 刷新")

    if args.output:
        args.output.mkdir()
        for name, data in files.items():
            target = args.output / name
            target.parent.mkdir(parents=True, exist_ok=True)
            with target.open("xb") as fp:
                fp.write(data)
    if args.archive:
        write_archive(args.archive, files)
    print(f"官网校验通过，共 {len(LOCALES)} 种语言，{len(files)} 个公开文件。")


if __name__ == "__main__":
    main()
