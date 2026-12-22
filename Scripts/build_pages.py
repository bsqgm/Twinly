#!/usr/bin/env python3
"""Cloudflare Pages 的 Git 构建入口。只验证和生成静态目录，上传由 Pages 统一负责。"""

import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

import build_website as web


def check_source(env, head: str) -> None:
    """拒绝在普通工作树、预览分支或与触发提交不符的检出目录中生成站点。"""
    if env.get("CF_PAGES") != "1" or env.get("CF_PAGES_BRANCH") != "main":
        raise ValueError("此入口只供 Pages 构建 main，普通预览请用 build_website.py")
    if not re.fullmatch(r"[0-9a-f]{40}", head) or env.get("CF_PAGES_COMMIT_SHA") != head:
        raise ValueError("实际检出提交与 Cloudflare 触发提交不一致")


def git(*args: str) -> str:
    return subprocess.check_output(
        ["git", *args], cwd=web.ROOT, timeout=45, text=True,
        env={**os.environ, "GIT_TERMINAL_PROMPT": "0"},
    ).strip()


def main() -> None:
    head = git("rev-parse", "HEAD")
    check_source(os.environ, head)
    output = web.ROOT / "_site"
    if output.exists() or output.is_symlink():
        raise ValueError("输出路径已存在，保留原内容并停止")

    def run(script: str, *args: str) -> None:
        subprocess.run([sys.executable, "-B", "Scripts/" + script, *args], cwd=web.ROOT, check=True)

    # 先在仓库外构建。新网址确认前沿用现有官网规范地址，不复制旧站验证值或统计脚本。
    with tempfile.TemporaryDirectory(prefix="twinly-pages-") as work:
        stage = Path(work) / "public"
        run("sync_prototype.py")
        run("test_website.py")
        run("build_website.py", "--candidate", "--output", str(stage))

        # 队列等待或测试期间若已有新提交，旧任务不能再交付。只查询公开仓库，无需 GitHub 密钥。
        current = git("ls-remote", "--exit-code", web.REPO + ".git", "refs/heads/main")
        if current.split() != [head, "refs/heads/main"]:
            raise ValueError("GitHub main 已变化，停止发布旧提交")
        shutil.copytree(stage, output)
    print(f"已核对 GitHub main 和 Pages 构建提交 {head}，输出目录为 _site")


if __name__ == "__main__":
    main()
