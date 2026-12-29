"""解析官网手动下载和正式发布记录。全程离线。

普通 DMG 使用独立的预发布标签，仅供官网手动下载和版本提示。
Sparkle 更新源只允许读取通过签名检查的正式发布清单。
"""
from __future__ import annotations

import base64
from dataclasses import dataclass
from datetime import datetime, timezone
from email.utils import format_datetime
import json
import re
import subprocess
from xml.sax.saxutils import escape

REPO = "https://github.com/bsqgm/Twinly"
SPARKLE = "http://www.andymatuschak.org/xml-namespaces/sparkle"


def check_binary(value: str, length: int):
    """限定为 Sparkle 的标准 Base64 公钥或签名格式，拒绝换行和非规范表示。"""
    if not isinstance(value, str):
        raise ValueError("公钥或签名不是文本")
    decoded = base64.b64decode(value, validate=True)
    if len(decoded) != length or base64.b64encode(decoded).decode() != value:
        raise ValueError("公钥或签名格式错误")


@dataclass(frozen=True)
class Download:
    """共用的文件信息。文件名由版本生成，清单不能指定任意站外地址。"""

    version: str
    build: int
    minimum: str
    length: int
    sha256: str

    @property
    def filename(self) -> str:
        return f"Twinly-{self.version}-universal.dmg"

    def validate_file(self, date: str):
        if not all(isinstance(x, str) for x in (self.version, self.minimum, self.sha256, date)):
            raise ValueError("版本、最低系统、摘要及日期必须是文本")
        if not re.fullmatch(r"(?:0|[1-9][0-9]{0,4})(?:\.(?:0|[1-9][0-9]{0,4})){2}", self.version):
            raise ValueError("需要三段式版本号")
        if not re.fullmatch(r"[1-9][0-9]\.[0-9]{1,2}(?:\.[0-9]{1,2})?", self.minimum):
            raise ValueError("最低系统版本号无效")
        if any(type(v) is not int or not 0 < v < 2**31 for v in (self.build, self.length)):
            raise ValueError("构建号或安装包字节数无效")
        if not re.fullmatch(r"[0-9a-f]{64}", self.sha256):
            raise ValueError("缺少安装包 SHA-256")
        if datetime.strptime(date, "%Y-%m-%d").date().isoformat() != date:
            raise ValueError("需要完整的发布日期")


@dataclass(frozen=True)
class ManualDownload(Download):
    date: str
    preview: int
    commit: str

    def __post_init__(self):
        self.validate_file(self.date)
        if type(self.preview) is not int or not 0 < self.preview < 2**31:
            raise ValueError("预发布序号必须是正整数")
        if not isinstance(self.commit, str) or not re.fullmatch(r"[0-9a-f]{40}", self.commit):
            raise ValueError("手动安装包缺少完整的源码提交号")

    @property
    def url(self) -> str:
        return f"{REPO}/releases/download/v{self.version}-preview.{self.preview}/{self.filename}"


def manual_download(data) -> ManualDownload | None:
    """空对象关闭手动下载。误用正式清单、多填或漏填字段均停止构建。"""
    if data == {}:
        return None
    try:
        return ManualDownload(**data)
    except TypeError as error:
        raise ValueError("手动下载清单字段不正确") from error


@dataclass(frozen=True)
class Release(Download):
    signature: str
    date: str
    notes: dict[str, str]

    @property
    def url(self) -> str:
        # 不接受可自由填写的下载地址。历史链接也始终绑定原标签，不能漂移到 latest。
        return f"{REPO}/releases/download/v{self.version}/{self.filename}"

    def validate(self, languages):
        self.validate_file(self.date)
        check_binary(self.signature, 64)
        if not isinstance(self.notes, dict) or set(self.notes) != set(languages):
            raise ValueError("每次发布必须提供全部语言的说明")
        for text in self.notes.values():
            if (not isinstance(text, str) or not text.strip() or len(text) > 8000 or
                    re.search(r"[\x00-\x09\x0b-\x1f\ufffe\uffff]|\{\{", text)):
                raise ValueError("更新说明应为纯文本，请用换行分隔各项")


def unsigned_feed(items: list[Release], info, team: str) -> bytes:
    """固定语言、版本和字段顺序，逐字节重现发布时交给 sign_update 的 XML。"""
    if not re.fullmatch(r"[A-Z0-9]{10}", team):
        raise ValueError("缺少正式签名团队")
    rows = ['<?xml version="1.0" encoding="utf-8"?>',
            f'<rss version="2.0" xmlns:sparkle="{SPARKLE}" xmlns:twinly="urn:twinly:release">',
            '<channel>', '<title>Twinly</title>',
            f'<sparkle:bundleIdentifier>{escape(info["CFBundleIdentifier"])}</sparkle:bundleIdentifier>',
            f'<twinly:team>{team}</twinly:team>']
    last = None
    for item in items:
        item.validate(info["CFBundleLocalizations"])
        version = tuple(map(int, item.version.split(".")))
        if last and (last.build <= item.build or tuple(map(int, last.version.split("."))) <= version):
            raise ValueError("版本和构建号必须严格递增，最新记录放在最前")
        last = item
        date = datetime.strptime(item.date, "%Y-%m-%d").replace(tzinfo=timezone.utc)
        rows.extend(["<item>", f"<title>Twinly {item.version}</title>",
                     f"<pubDate>{format_datetime(date, usegmt=True)}</pubDate>",
                     f"<sparkle:version>{item.build}</sparkle:version>",
                     f"<sparkle:shortVersionString>{item.version}</sparkle:shortVersionString>",
                     f"<sparkle:minimumSystemVersion>{item.minimum}</sparkle:minimumSystemVersion>",
                     f"<twinly:sha256>{item.sha256}</twinly:sha256>"])
        for lang in info["CFBundleLocalizations"]:
            rows.append(f'<description xml:lang="{lang}" sparkle:format="plain-text">'
                        f'{escape(item.notes[lang])}</description>')
        rows.append(f'<enclosure url="{item.url}" length="{item.length}" type="application/octet-stream" '
                    f'sparkle:edSignature="{item.signature}"/>')
        rows.append("</item>")
    return ("\n".join(rows) + "\n</channel>\n</rss>\n").encode()


def catalog(data, info) -> tuple[list[Release], bytes | None]:
    """用 Node 内置的 Ed25519 验签。构建机无需私钥、钥匙串、安装包或网络。"""
    if data == {"releases": []}:
        return [], None
    if set(data) != {"releases", "team", "publicKey", "signature"} or not data["releases"]:
        raise ValueError("正式发布清单不完整")
    items = [Release(**row) for row in data["releases"]]
    content = unsigned_feed(items, info, data["team"])
    key, signature = data["publicKey"], data["signature"]
    check_binary(key, 32)
    check_binary(signature, 64)
    # 与 Sparkle 2.11 的 sign_update 一致。验签失败直接中止网站构建，
    # 避免官网已换版本，而应用仍只能识别旧版本。只通过 stdin 传入被签名的数据。
    verify = """
const {createPublicKey, verify} = require("node:crypto");
const key = createPublicKey({key: {kty: "OKP", crv: "Ed25519",
    x: Buffer.from(process.argv[1], "base64").toString("base64url")}, format: "jwk"});
if (!verify(null, require("node:fs").readFileSync(0), key, Buffer.from(process.argv[2], "base64"))) {
    process.exitCode = 1;
}
"""
    if subprocess.run(["node", "-e", verify, key, signature], input=content, timeout=15).returncode:
        raise ValueError("发布清单签名不匹配，禁止生成安装链接")
    block = f"<!-- sparkle-signatures:\nedSignature: {signature}\nlength: {len(content)}\n-->\n"
    return items, content + block.encode()


def update_files(items: list[Release], feed: bytes | None, manual: ManualDownload | None = None) -> dict[str, bytes]:
    """版本摘要与官网的下载优先级一致。只有两种安装包均不可用时才返回 null。"""
    if bool(items) != bool(feed) or any(not isinstance(item, Release) for item in items):
        raise ValueError("官网版本与更新源状态不一致")
    if manual is not None and not isinstance(manual, ManualDownload):
        raise ValueError("手动安装包记录无效")
    brief = None
    if items:
        brief = {"version": items[0].version, "build": items[0].build}
    elif manual:
        brief = {"version": manual.version, "build": manual.build, "channel": "manual"}
    # 与原生 PublishedVersion.maximumBytes 一致，只公开白名单字段，旧版会忽略 channel。
    summary = (json.dumps(brief) + "\n").encode()
    if len(summary) > 1024:
        raise ValueError("版本摘要超过客户端读取上限")
    files = {"latest.json": summary}
    if feed:
        files["appcast.xml"] = feed
    return files
