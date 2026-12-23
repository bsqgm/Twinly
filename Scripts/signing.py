"""在 Mac 上检查 Twinly 的应用身份，避免重装时无意丢失“文件与文件夹”授权。

只读应用声明和 codesign 的公开信息。既不复制系统隐私数据库，也不尝试申请任何权限。
签名证书及私钥留在钥匙串，配置文件只允许一行由用户选定的签名标识。
"""

from __future__ import annotations

import argparse
import os
import plistlib
import re
import subprocess
import sys
from pathlib import Path

BUNDLE_ID = "io.github.bsqgm.Twinly"
CONFIG = Path.home() / ".config/twinly/signing-identity"


def signing_identity(environment, config: Path) -> str:
    """明确指定的证书找不到时让 codesign 报错，不降级成临时签名，也不随意选择团队。"""
    if "TWINLY_SIGN_IDENTITY" in environment:
        choice = environment["TWINLY_SIGN_IDENTITY"]
    elif config.exists() or config.is_symlink():
        choice = config.read_text(encoding="utf-8")
    else:
        return "-"
    name = choice.strip()
    if not name or name.startswith("-") or len(name.splitlines()) != 1:
        raise ValueError("请提供一个有效的钥匙串签名身份，不能留空或使用临时签名")
    return name


def remember_development_identity(config: Path, selected: str, identities: str):
    """只在人工执行 --remember 时选一次开发证书。多个身份不猜测，不保存密钥或证书本身。"""
    choices = re.findall(r'^\s*\d+\)\s+([0-9A-Fa-f]{40})\s+"Apple Development: ', identities, re.M)
    if selected:
        choices = [value for value in choices if value.lower() == selected.lower()]
    if len(choices) != 1:
        raise ValueError("需要唯一有效的 Apple Development 证书。若有多个，请在 --remember 后指定证书指纹")
    config.parent.mkdir(parents=True, exist_ok=True)
    # 只允许首次登记。换证需要人工核对，绝不覆盖已有配置。
    with config.open("x", encoding="ascii") as out:
        out.write(choices[0] + "\n")


def codesign(*arguments) -> str:
    # -d 的说明可能在标准错误流。仅在进程内读取，不把证书信息写入仓库或构建产物。
    return subprocess.check_output(["/usr/bin/codesign", *arguments], text=True,
                                   stderr=subprocess.STDOUT, timeout=90)


def inspect(app: Path) -> tuple[str, str]:
    """返回指定要求和团队。临时签名的要求绑定单个二进制，不能跨构建复用。"""
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    if info.get("CFBundleIdentifier") != BUNDLE_ID or info.get("CFBundleExecutable") != "Twinly":
        raise ValueError("应用标识或可执行文件名与 Twinly 不一致")
    codesign("--verify", "--strict", "--all-architectures", app)
    details = codesign("-d", "--verbose=4", app)
    if f"Identifier={BUNDLE_ID}" not in details.splitlines():
        raise ValueError("签名中的应用标识已改变")
    if "Signature=adhoc" in details.splitlines():
        return "", ""
    rule = re.search(r"^designated => (.+)$", codesign("-d", "-r-", app), re.M)
    team = re.search(r"^TeamIdentifier=([A-Z0-9]{10})$", details, re.M)
    if not rule:
        raise ValueError("无法确认应用的签名要求")
    return rule[1], team[1] if team else ""


def verify_continuity(app: Path, previous: Path | None, *, distribution: bool = False) -> str:
    """按 Apple TN3127 双向检查新旧应用，允许满足相同指定要求的证书续期。"""
    rule, team = inspect(app)
    if distribution:
        if not rule or not team:
            raise ValueError("正式版需要有效的 Developer ID Application 签名")
        # 同时核对 Apple 签发链和 Developer ID Application 证书用途。
        codesign("--verify", "--all-architectures",
                 "-R=anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists "
                 "and certificate leaf[field.1.2.840.113635.100.6.1.13] exists", app)
    if previous is not None:
        prior_rule, prior_team = inspect(previous)
        if prior_rule:
            if not rule or team != prior_team:
                raise ValueError("签名团队改变或退回临时签名，已停止以保护现有授权")
            try:
                codesign("--verify", "--all-architectures", "-R=" + prior_rule, app)
                codesign("--verify", "--all-architectures", "-R=" + rule, previous)
            except subprocess.CalledProcessError as error:
                raise ValueError("新旧签名无法相互识别，重装可能要求再次授权，已停止") from error
        elif rule:
            print("旧版为临时签名。首次改用稳定签名时，macOS 可能重新询问文件夹访问权限。", file=sys.stderr)
    if not rule:
        print("本次为临时签名，重新构建可能需要再次授权。可先配置固定的 Apple Development 身份。", file=sys.stderr)
    return team


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    choice = parser.add_mutually_exclusive_group()
    choice.add_argument("--identity", action="store_true", help="供打包脚本读取本机配置")
    choice.add_argument("--remember", nargs="?", const="", metavar="指纹",
                        help="登记本机开发签名。有多个证书时指定所选的 SHA-1 指纹")
    parser.add_argument("--distribution", action="store_true", help="额外验证正式分发签名")
    parser.add_argument("app", nargs="?", type=Path)
    parser.add_argument("--previous", type=Path, help="明确指定要比较的上一版应用")
    args = parser.parse_args()
    if args.remember is not None:
        identities = subprocess.check_output(["/usr/bin/security", "find-identity", "-v", "-p", "codesigning"],
                                             text=True, timeout=30)
        remember_development_identity(CONFIG, args.remember, identities)
        print("已登记本机开发签名。后续构建复用该身份。")
        return
    if args.identity:
        print(signing_identity(os.environ, CONFIG))
        return
    if not args.app:
        parser.error("需要提供 Twinly.app 的路径")
    # 日常构建默认与用户实际安装的版本核对。正式发布机可以指定解包的上一版应用。
    previous = args.previous
    if previous is None:
        candidates = [Path("/Applications/Twinly.app"), Path.home() / "Applications/Twinly.app",
                      Path(__file__).resolve().parents[1] / "dist/Twinly.app"]
        previous = next((p for p in candidates if p.exists() or p.is_symlink()), None)
    verify_continuity(args.app, previous, distribution=args.distribution)


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, subprocess.SubprocessError) as error:
        raise SystemExit(f"无法核对签名身份，保留现有应用。{error}") from error
