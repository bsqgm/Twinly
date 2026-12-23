"""仅下载 Package.swift 锁定的公开 Sparkle 发行包。供 Mac 端编译和签名脚本共用。"""
from __future__ import annotations

import hashlib
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]


def digest(path: Path) -> str:
    """流式计算大文件的 SHA-256，兼容系统命令行工具提供的 Python。"""
    sha = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            sha.update(chunk)
    return sha.hexdigest()


def pinned_archive() -> tuple[str, str]:
    manifest = (ROOT / "Package.swift").read_text(encoding="utf-8")
    url, = re.findall(r'url: "(https://github\.com/sparkle-project/Sparkle/releases/download/'
                      r'[0-9.]+/Sparkle-for-Swift-Package-Manager\.zip)"', manifest)
    checksum, = re.findall(r'checksum: "([a-f0-9]{64})"', manifest)
    return url, checksum


def download(folder: Path) -> Path:
    """只解压已验证的归档。不能复用未知目录或替换现有文件。"""
    url, checksum = pinned_archive()
    folder.mkdir()
    archive = folder / "Sparkle.zip"
    subprocess.run(["curl", "--proto", "=https", "--proto-redir", "=https", "-fsSL",
                    "--retry", "2", "--max-time", "180", url, "-o", archive], check=True)
    if digest(archive) != checksum:
        raise ValueError("Sparkle 下载校验失败，已停止")
    subprocess.run(["ditto", "-x", "-k", archive, folder], check=True)
    return folder / "bin"


if __name__ == "__main__":
    if sys.platform != "darwin" or len(sys.argv) != 2:
        raise SystemExit("在 Mac 上运行此工具并指定新建的解压目录")
    download(Path(sys.argv[1]))
