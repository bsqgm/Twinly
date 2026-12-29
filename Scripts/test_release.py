"""本地测试人工发布边界。网络、签名工具、GitHub 和 Mac 系统命令均由隔离替身实现。"""
from __future__ import annotations

import hashlib
from pathlib import Path
from contextlib import redirect_stdout, nullcontext
from io import StringIO
import json
import subprocess
import plistlib
import tempfile
import unittest
from unittest.mock import patch

import publish_release as publisher
import releases
import sparkle_tools


class PublishTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.work = Path(folder.name)
        self.head = "3" * 40
        self.content = b"isolated stream for download verification"
        self.notes = json.loads((publisher.ROOT / f"Docs/Releases/{publisher.VERSION}.json").read_text(encoding="utf-8"))
        self.item = releases.Release(publisher.VERSION, int(publisher.INFO["CFBundleVersion"]),
                                     publisher.INFO["LSMinimumSystemVersion"], len(self.content),
                                     hashlib.sha256(self.content).hexdigest(), "A" * 86 + "==",
                                     "2026-12-23", self.notes)
        self.item.validate(publisher.INFO["CFBundleLocalizations"])

    def test_pinned_framework_and_security_settings(self):
        url, checksum = sparkle_tools.pinned_archive()
        self.assertTrue(url.endswith("Sparkle-for-Swift-Package-Manager.zip"))
        self.assertEqual(len(checksum), 64)
        info = dict(publisher.INFO)
        self.assertNotIn("SUPublicEDKey", info)
        self.assertNotIn("SUEnableAutomaticChecks", info)
        self.assertFalse(info["SUAutomaticallyUpdate"])
        self.assertFalse(info["SUEnableSystemProfiling"])
        self.assertEqual(info["SUScheduledCheckInterval"], 86400)
        info.update(TwinlySourceRevision=self.head, SUPublicEDKey="test")
        publisher.check_info(info, self.head, "test")
        for name in ("CFBundleIdentifier", "TwinlySourceRevision", "SUPublicEDKey", "CFBundleVersion",
                     "SUFeedURL", "SURequireSignedFeed", "SURequireFeedBundleIdentifier",
                     "SUSignedFeedFailureExpirationInterval", "SUAllowsPackageUpdates",
                     "SUVerifyUpdateBeforeExtraction"):
            with self.subTest(name=name), self.assertRaises(ValueError):
                publisher.check_info({**info, name: None}, self.head, "test")

    def test_stale_commits_and_dirty_tree_never_publish(self):
        for remote, status in [(self.head, ""), ("1" * 40, ""), (self.head, " M file")]:
            with patch.object(publisher, "output", side_effect=[self.head, remote + " refs/heads/main", status]):
                if remote != self.head or status:
                    with self.assertRaises(ValueError):
                        publisher.current_commit()
                else:
                    self.assertEqual(publisher.current_commit(), self.head)

    def test_compare_with_the_previous_public_build_even_on_a_clean_mac(self):
        old, new = self.work / "old.app", self.work / "new.app"
        (new / "Contents").mkdir(parents=True)
        info = {**publisher.INFO, "TwinlySourceRevision": self.head, "SUPublicEDKey": "example"}
        (new / "Contents/Info.plist").write_bytes(plistlib.dumps(info))
        with patch.object(publisher, "fetch_public") as fetch, \
                patch.object(publisher, "mounted_app", side_effect=[nullcontext(old), nullcontext(new)]), \
                patch.object(publisher.signing, "verify_continuity", return_value="ABCDEFGHIJ") as check:
            team = publisher.verify_image(self.work / "image", self.head, "example", self.item, self.work)
            self.assertEqual(team, "ABCDEFGHIJ")
            fetch.assert_called_once_with(self.item, self.work / "previous.dmg")
            check.assert_called_once_with(new, old, distribution=True)

    def test_existing_tag_or_draft_blocks_creation(self):
        for refs, tags in [("tag", ""), ("", "v0.1.0\n" + publisher.TAG), ("", "")]:
            with patch.object(publisher, "output", side_effect=[refs, tags]):
                if refs or tags:
                    with self.assertRaises(ValueError):
                        publisher.ensure_new_tag()
                else:
                    publisher.ensure_new_tag()

    def test_anonymous_download_gate(self):
        asset = {"name": self.item.filename, "state": "uploaded", "size": self.item.length,
                 "browser_download_url": self.item.url}
        release = {"tag_name": publisher.TAG, "draft": False, "prerelease": False,
                   "assets": [asset, {"name": self.item.filename + ".sha256", "state": "uploaded"}]}
        checksum = f"{self.item.sha256}  {self.item.filename}"
        tag = self.head + " refs/tags/" + publisher.TAG

        def verify(record, body=self.content, sha=checksum, revision=tag):
            def download(*command):
                # 只接收固定的 HTTPS 公开地址，不允许下载任意发布说明中提供的链接。
                self.assertEqual(command[0], "curl")
                self.assertEqual(command[-3], self.item.url)
                self.assertEqual(command[-1].parent, self.work)
                command[-1].write_bytes(body)
            with patch.object(publisher, "run", side_effect=download), patch.object(
                publisher, "output", side_effect=[revision, json.dumps(record), sha]
            ):
                publisher.verify_remote(self.item, self.head, self.work)

        verify(release)
        for fields in ({"draft": True}, {"prerelease": True}, {"assets": []}, {"tag_name": "v1.0.0"},
                       {"assets": [{**asset, "size": 90}, release["assets"][1]]}):
            with self.subTest(fields=fields), self.assertRaises(ValueError):
                verify({**release, **fields})
        for change in ({"body": b"changed"}, {"sha": "wrong"}, {"revision": "wrong"}):
            with self.assertRaises(ValueError):
                verify(release, **change)

    def test_signed_feed_roundtrip_with_an_isolated_key(self):
        # 用一次性密钥模拟 Sparkle 的命令行输出。私钥只在 Node 进程内存在。
        # 网站仍使用实际的验证逻辑，字节数、XML、签名块或语言顺序偏差都会失败。
        tools = self.work / "bin"
        image = self.work / self.item.filename
        image.write_bytes(self.content)
        team = "ABCDEFGHIJ"
        unsigned = releases.unsigned_feed([self.item], publisher.INFO, team)
        key = json.loads(subprocess.check_output(["node", "-e", """
const crypto = require('node:crypto');
const {publicKey, privateKey} = crypto.generateKeyPairSync('ed25519');
const payload = require('node:fs').readFileSync(0);
process.stdout.write(JSON.stringify({
    publicKey: Buffer.from(publicKey.export({format:'jwk'}).x, 'base64url').toString('base64'),
    signature: crypto.sign(null,payload,privateKey).toString('base64')
}));
"""], input=unsigned, timeout=15))

        def read(*args):
            self.assertEqual(args[1:3], ("--account", publisher.signing.BUNDLE_ID))
            return key["publicKey"] if args[0].name == "generate_keys" else self.item.signature

        def command(*args):
            self.assertEqual(args[1:3], ("--account", publisher.signing.BUNDLE_ID))
            if "--disable-signing-warning" in args:
                self.assertEqual(args[-1].read_bytes(), unsigned)
                args[-1].write_bytes(unsigned + (
                    f"<!-- sparkle-signatures:\nedSignature: {key['signature']}\nlength: {len(unsigned)}\n-->\n"
                ).encode())

        with patch.object(publisher, "verify_image", return_value=team), \
                patch.object(publisher.sparkle_tools, "download", return_value=tools), \
                patch.object(publisher, "output", side_effect=read), patch.object(publisher, "run", side_effect=command):
            data, item = publisher.prepare(image, self.notes, self.head, {"releases": []}, self.work, self.item.date)
            self.assertEqual(item, self.item)
            self.assertEqual(data["signature"], key["signature"])
            records, feed = releases.catalog(data, publisher.INFO)
            self.assertEqual(records, [self.item])
            self.assertEqual(feed, (self.work / "appcast.xml").read_bytes())
            # 即使预览包构建号更高，正式摘要与已验签的更新源也必须保持一致。
            preview = releases.ManualDownload("9.9.9", self.item.build + 1, "13.0", self.item.length,
                                              self.item.sha256, self.item.date, 1, self.head)
            for manual in (None, preview):
                files = releases.update_files(records, feed, manual)
                self.assertEqual(files["appcast.xml"], feed)
                self.assertLessEqual(len(files["latest.json"]), 1024)
                self.assertEqual(json.loads(files["latest.json"]),
                                 {"version": self.item.version, "build": self.item.build})
            with patch.object(publisher, "verify_image", return_value="1234567890"), self.assertRaisesRegex(ValueError, "公钥"):
                publisher.prepare(image, self.notes, self.head, data, self.work, self.item.date)

    def test_no_signed_feed_for_empty_or_manual_catalog(self):
        self.assertEqual(releases.update_files([], None), {"latest.json": b"null\n"})
        preview = releases.ManualDownload("0.3.3", 8, "13.0", self.item.length,
                                          self.item.sha256, self.item.date, 1, self.head)
        files = releases.update_files([], None, preview)
        self.assertEqual(set(files), {"latest.json"})
        self.assertLessEqual(len(files["latest.json"]), 1024)
        self.assertEqual(json.loads(files["latest.json"]), {"version": "0.3.3", "build": 8, "channel": "manual"})
        # 不允许借手动安装包绕过正式记录和已签名更新源的配对检查。
        for items, feed, manual in (([], b"invalid", preview), ([self.item], None, preview), ([], None, self.item)):
            with self.assertRaises(ValueError):
                releases.update_files(items, feed, manual)

    def test_unverified_release_never_enables_downloads(self):
        # 失败后保留原清单且不重复创建。测试从未触碰仓库中的正式文件。
        target = self.work / "releases.json"
        previous = b'{"releases": []}'
        target.write_bytes(previous)
        notes = self.work / "notes.json"
        notes.write_text(json.dumps(self.notes), encoding="utf-8")
        image = self.work / "dist" / self.item.filename
        image.parent.mkdir()
        image.write_bytes(self.content)
        for flag in ("--publish", "--sync", ""):
            args = ["publish_release.py", "--notes", str(notes)] + ([flag] if flag else [])
            with patch.multiple(publisher, CATALOG=target, ROOT=self.work), \
                    patch.object(publisher.sys, "argv", args), patch.object(publisher.sys, "platform", "darwin"), \
                    patch.object(publisher, "current_commit", return_value=self.head), \
                    patch.object(publisher, "prepare", return_value=({"releases": [1]}, self.item)), \
                    patch.object(publisher, "verify_remote", side_effect=ValueError("验证失败")), \
                    patch.object(publisher, "run") as runner, patch.object(publisher, "output", return_value=""):
                if flag:
                    with self.assertRaisesRegex(ValueError, "验证失败"):
                        publisher.main()
                else:
                    with redirect_stdout(StringIO()):
                        publisher.main()
                self.assertEqual(runner.call_count, int(flag == "--publish"))
                if flag == "--publish":
                    self.assertEqual(runner.call_args.args[:4], ("gh", "release", "create", publisher.TAG))
                self.assertEqual(target.read_bytes(), previous)


if __name__ == "__main__":
    unittest.main()
