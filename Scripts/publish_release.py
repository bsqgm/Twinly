#!/usr/bin/env python3
"""Mac 上人工发布 Twinly。默认仅校验，不上传、不修改网站，也不会触发云端构建。"""
from __future__ import annotations

import argparse
from contextlib import contextmanager, ExitStack
from dataclasses import asdict
from datetime import datetime, timezone
import json
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import tempfile

import releases
import signing
import sparkle_tools

ROOT = Path(__file__).resolve().parents[1]
CATALOG = ROOT / "Prototype/Website/releases.json"
INFO = plistlib.loads((ROOT / "Resources/Info.plist").read_bytes())
VERSION = INFO["CFBundleShortVersionString"]
REPOSITORY = "bsqgm/Twinly"
TAG = "v" + VERSION


def output(*args) -> str:
    return subprocess.check_output(args, cwd=ROOT, text=True, timeout=120).strip()


def run(*args):
    subprocess.run(args, cwd=ROOT, check=True)


def current_commit() -> str:
    """发布与打标签都限定在已推送的干净 main 提交，不接受本地任意工作树。"""
    head = output("git", "rev-parse", "HEAD")
    remote = output("git", "ls-remote", "--exit-code", releases.REPO + ".git", "refs/heads/main")
    if (not re.fullmatch("[a-f0-9]{40}", head) or remote.split() != [head, "refs/heads/main"]
            or output("git", "status", "--porcelain")):
        raise ValueError("GitHub main 与本地提交不一致，或存在未提交的改动")
    return head


def check_info(app_info: dict, head: str, key: str):
    """核对最终镜像内的应用，防止把目录中的同名旧包签成新版本。"""
    expected = {
        **{k: INFO[k] for k in ("CFBundleShortVersionString", "CFBundleVersion", "LSMinimumSystemVersion")},
        "CFBundleIdentifier": signing.BUNDLE_ID, "TwinlySourceRevision": head, "SUPublicEDKey": key,
        "SUFeedURL": "https://twinly-mac.pages.dev/appcast.xml", "SURequireSignedFeed": True,
        "SURequireFeedBundleIdentifier": True, "SUVerifyUpdateBeforeExtraction": True,
        "SUSignedFeedFailureExpirationInterval": 0, "SUAllowsPackageUpdates": False,
    }
    for field, value in expected.items():
        if app_info.get(field) != value:
            raise ValueError(f"安装包声明不匹配：{field}")


@contextmanager
def mounted_app(image: Path):
    """挂载点不放到将要递归清理的工作目录里。若卸载失败，保留挂载点并停止。"""
    run("hdiutil", "verify", image)
    run("codesign", "--verify", "--strict", image)
    run("xcrun", "stapler", "validate", image)
    folder = Path(tempfile.mkdtemp(prefix="twinly-verify-"))
    mounted = False
    try:
        run("hdiutil", "attach", "-readonly", "-nobrowse", "-mountpoint", folder, image)
        mounted = True
        app = folder / "Twinly.app"
        if app.is_symlink() or not (app / "Contents/Frameworks/Sparkle.framework").is_dir():
            raise ValueError("安装包缺少可更新的应用")
        run("lipo", app / "Contents/MacOS/Twinly", "-verify_arch", "arm64", "x86_64")
        run("codesign", "--verify", "--strict", "--deep", "--all-architectures", app)
        yield app
    finally:
        if mounted:
            run("hdiutil", "detach", folder)
        folder.rmdir()


def fetch_public(item: releases.Release, destination: Path):
    """匿名下载并核对原字节。只允许使用清单中由固定标签构造的 GitHub 地址。"""
    run("curl", "--proto", "=https", "--proto-redir", "=https", "-fsSL", "--max-time", "300",
        item.url, "-o", destination)
    if destination.stat().st_size != item.length or sparkle_tools.digest(destination) != item.sha256:
        raise ValueError("GitHub 公开下载与已签名的记录不一致")


def verify_image(image: Path, head: str, public_key: str, prior: releases.Release | None, work: Path) -> str:
    """正式分发也必须与用户实际收到的前一版交叉比对，不能只依赖发布机恰好安装的版本。"""
    with ExitStack() as stack:
        previous = None
        if prior:
            old_image = work / "previous.dmg"
            fetch_public(prior, old_image)
            previous = stack.enter_context(mounted_app(old_image))
        app = stack.enter_context(mounted_app(image))
        check_info(plistlib.loads((app / "Contents/Info.plist").read_bytes()), head, public_key)
        return signing.verify_continuity(app, previous, distribution=True)


def prepare(image: Path, notes: dict, head: str, previous: dict, work: Path,
            date: str) -> tuple[dict, releases.Release]:
    """先在临时目录完成 DMG 签名、清单签名和重建比对。只访问钥匙串中的已有身份。"""
    old, _ = releases.catalog(previous, INFO)
    tools = sparkle_tools.download(work / "Sparkle")
    # 按应用隔离签名账户。即使发布机还为其他产品构建，也不能误用默认密钥。
    account = ("--account", signing.BUNDLE_ID)
    public_key = output(tools / "generate_keys", *account, "-p")
    releases.check_binary(public_key, 32)
    team = verify_image(image, head, public_key, old[0] if old else None, work)
    if old and (team != previous["team"] or public_key != previous["publicKey"]):
        raise ValueError("开发团队或 Sparkle 公钥已改变，请先完成独立的身份迁移检查")
    signer = tools / "sign_update"
    signature = output(signer, *account, "-p", image)
    run(signer, *account, "--verify", image, signature)
    item = releases.Release(VERSION, int(INFO["CFBundleVersion"]), INFO["LSMinimumSystemVersion"],
                            image.stat().st_size, sparkle_tools.digest(image), signature,
                            date, notes)
    entries = [item, *old]
    unsigned = releases.unsigned_feed(entries, INFO, team)
    xml = work / "appcast.xml"
    xml.write_bytes(unsigned)
    run(signer, *account, "--disable-signing-warning", xml)
    run(signer, *account, "--verify", xml)
    signed = xml.read_bytes()
    match = re.search(rb"\nedSignature: ([A-Za-z0-9+/=]+)\n", signed[len(unsigned):])
    if not match:
        raise ValueError("无法提取 Sparkle 更新源签名")
    data = {"team": team, "publicKey": public_key, "signature": match[1].decode("ascii"),
            "releases": [asdict(entry) for entry in entries]}
    _, reproduced = releases.catalog(data, INFO)
    if signed != reproduced or item.filename != image.name:
        raise ValueError("网站无法逐字节重建已签名更新源，或安装包名称不匹配")
    return data, item


def verify_remote(item: releases.Release, head: str, work: Path):
    """确认正式发布、标签提交、实际公开下载和本地安装包完全相同。失败时不改官网。"""
    tag_ref = "refs/tags/" + TAG
    if output("git", "ls-remote", "--exit-code", releases.REPO + ".git", tag_ref).split() != [head, tag_ref]:
        raise ValueError("GitHub 标签与构建提交不一致")
    release = json.loads(output("gh", "api", f"repos/{REPOSITORY}/releases/tags/{TAG}"))
    if release["draft"] or release["prerelease"] or release["tag_name"] != TAG:
        raise ValueError("GitHub 尚未公开该正式版")
    assets = {asset["name"]: asset for asset in release["assets"]}
    for name in (item.filename, item.filename + ".sha256"):
        if name not in assets or assets[name]["state"] != "uploaded":
            raise ValueError("GitHub 缺少发布文件")
    if assets[item.filename]["browser_download_url"] != item.url or assets[item.filename]["size"] != item.length:
        raise ValueError("GitHub 下载地址或文件大小不匹配")
    # 使用匿名下载，不能用维护者的登录状态掩盖分享链接不可用的问题。
    fetch_public(item, work / "public.dmg")
    checksum = output("curl", "--proto", "=https", "--proto-redir", "=https", "-fsSL", "--max-time",
                      "60", item.url + ".sha256")
    if checksum != f"{item.sha256}  {item.filename}":
        raise ValueError("GitHub 公开下载与已验证的本地包不一致")


def ensure_new_tag():
    """上传中断可能只留下草稿。公开标签和维护者可见的草稿都要核对。"""
    refs = output("git", "ls-remote", releases.REPO + ".git", "refs/tags/" + TAG)
    tags = output("gh", "api", "--paginate", f"repos/{REPOSITORY}/releases?per_page=100",
                  "--jq", ".[].tag_name").splitlines()
    if refs or TAG in tags:
        raise ValueError("GitHub 已有同名标签或发布草稿，禁止覆盖或重复创建")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    actions = parser.add_mutually_exclusive_group()
    actions.add_argument("--publish", action="store_true", help="创建新的 GitHub Release，验收后更新本地官网清单")
    actions.add_argument("--sync", action="store_true", help="核对已发布的同一提交，恢复清单，不重复上传")
    parser.add_argument("--build", action="store_true", help="在本机运行原生测试并构建、公证新的正式 DMG")
    parser.add_argument("--notes", type=Path, default=ROOT / f"Docs/Releases/{VERSION}.json",
                        help="按应用语言代码索引的八语纯文本说明")
    args = parser.parse_args()
    if sys.platform != "darwin" or args.sync and args.build:
        parser.error("请在 Mac 执行，恢复已发布版本时不能重新构建")
    head = current_commit()
    original = CATALOG.read_bytes()
    previous = json.loads(original)
    notes = json.loads(args.notes.read_text(encoding="utf-8"))
    if args.publish:
        ensure_new_tag()
    image = ROOT / f"dist/Twinly-{VERSION}-universal.dmg"
    if args.build:
        run(sys.executable, "-B", "Scripts/sync_prototype.py")
        run("swift", "test")
        run("bash", "Scripts/package.sh", "--release")
    with tempfile.TemporaryDirectory(prefix="twinly-release-") as directory:
        work = Path(directory)
        date = datetime.now(timezone.utc).date().isoformat()
        if args.sync:
            # 恢复可能隔天执行。沿用 GitHub 的实际发布日期，不能把旧版伪装成当天更新。
            date = output("gh", "api", f"repos/{REPOSITORY}/releases/tags/{TAG}", "--jq", ".published_at")[:10]
        data, item = prepare(image, notes, head, previous, work, date)
        if not args.publish and not args.sync:
            print("安装包、签名和版本清单校验通过，未发布。")
            return
        if args.publish:
            note = work / "release.md"
            note.write_text("\n\n".join(f"## {lang}\n\n{text}" for lang, text in notes.items()), encoding="utf-8")
            checksum = work / (item.filename + ".sha256")
            checksum.write_text(f"{item.sha256}  {item.filename}\n", encoding="ascii")
            ensure_new_tag()
            if current_commit() != head or sparkle_tools.digest(image) != item.sha256:
                raise ValueError("提交或镜像在发布前发生了变化")
            # 只提交两个明确的文件，不遍历 dist。失败后切勿自动重试创建，先在 GitHub 核实。
            run("gh", "release", "create", TAG, image, checksum, "--repo", REPOSITORY,
                "--target", head, "--title", "Twinly " + item.version, "--notes-file", note, "--latest")
        verify_remote(item, head, work)
        if current_commit() != head or CATALOG.read_bytes() != original:
            raise ValueError("远端或本地版本已变化，保留已发布的安装包并停止网站修改")
        # 保留原有所有版本，原子更新指定的清单。网页发布仍由独立的锁和主分支流程处理。
        with tempfile.NamedTemporaryFile(dir=CATALOG.parent, delete=False) as new:
            new.write((json.dumps(data, ensure_ascii=False, indent=2) + "\n").encode())
        Path(new.name).replace(CATALOG)
        run(sys.executable, "-B", "Scripts/build_website.py", "--refresh-preview")
        run(sys.executable, "-B", "Scripts/test_website.py")
        run("node", "Scripts/test_analytics.mjs")
        print("GitHub 下载已验收，网站清单和评审页已更新。按官网发布约定持锁同步并上线。")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        raise SystemExit(f"已停止。请先核实 GitHub 发布状态，不要重复发布。{error}") from error
