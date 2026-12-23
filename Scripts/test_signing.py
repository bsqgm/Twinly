"""隔离验证重装前的身份检查。在 Windows 上运行时也不会调用钥匙串或读取真实应用。"""
from contextlib import redirect_stderr
from io import StringIO
from pathlib import Path
import plistlib
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import signing


class SigningTests(unittest.TestCase):
    def setUp(self):
        root = tempfile.TemporaryDirectory()
        self.addCleanup(root.cleanup)
        self.root = Path(root.name)
        self.old, self.new = [self.root / name for name in ("old.app", "new.app")]
        for app in (self.old, self.new):
            folder = app / "Contents"
            folder.mkdir(parents=True)
            (folder / "Info.plist").write_bytes(plistlib.dumps({
                "CFBundleIdentifier": signing.BUNDLE_ID, "CFBundleExecutable": "Twinly",
            }))

    def test_explicit_identity_and_missing_configuration(self):
        config = self.root / "identity"
        self.assertEqual(signing.signing_identity({}, config), "-")
        config.write_text("Apple Development: Example\n", encoding="utf-8")
        self.assertEqual(signing.signing_identity({}, config), "Apple Development: Example")
        self.assertEqual(signing.signing_identity({"TWINLY_SIGN_IDENTITY": "identity"}, config), "identity")
        for value in ("", "   ", "one\ntwo", "-"):
            with self.assertRaises(ValueError):
                signing.signing_identity({"TWINLY_SIGN_IDENTITY": value}, config)

    def test_remember_an_explicit_development_identity_once(self):
        config = self.root / "local/signing-identity"
        first, second = "A" * 40, "B" * 40
        production = f' 1) {first} "Developer ID Application: Example"\n'
        identity = f' 2) {first} "Apple Development: Example"\n'
        names = production + identity + f' 3) {second} "Apple Development: Other"\n'
        for invalid in (names, production, ""):
            with self.assertRaises(ValueError):
                signing.remember_development_identity(config, "", invalid)
        self.assertFalse(config.exists())
        signing.remember_development_identity(config, second.lower(), names)
        with self.assertRaises(FileExistsError):
            signing.remember_development_identity(config, "", production + identity)
        self.assertEqual(signing.signing_identity({}, config), second)
        self.assertEqual(config.read_text().strip(), second)

    @staticmethod
    def details(app, team="ABCDEFGHIJ"):
        # 新旧证书的文本不必相同。最终兼容性要由 codesign 逐一判定。
        return (f"Identifier={signing.BUNDLE_ID}\nTeamIdentifier={team}\n"
                f"designated => requirement-for-{app.name}\n")

    def test_same_team_runs_both_designated_requirements(self):
        with patch.object(signing, "codesign", side_effect=lambda *args: self.details(args[-1])) as signer:
            self.assertEqual(signing.verify_continuity(self.new, self.old, distribution=True), "ABCDEFGHIJ")
            signer.assert_any_call("--verify", "--all-architectures", "-R=requirement-for-old.app", self.new)
            signer.assert_any_call("--verify", "--all-architectures", "-R=requirement-for-new.app", self.old)
            self.assertTrue(any("1.2.840.113635.100.6.1.13" in str(c) for c in signer.call_args_list))

    def test_adhoc_never_replaces_signed_or_goes_public(self):
        def result(*args):
            if args[-1] == self.old:
                return self.details(self.old)
            return f"Identifier={signing.BUNDLE_ID}\nSignature=adhoc\n"
        with patch.object(signing, "codesign", side_effect=result):
            with self.assertRaises(ValueError):
                signing.verify_continuity(self.new, self.old)
            with self.assertRaises(ValueError):
                signing.verify_continuity(self.new, None, distribution=True)
            message = StringIO()
            with redirect_stderr(message):
                signing.verify_continuity(self.old, self.new)
            self.assertIn("重新询问", message.getvalue())

    def test_different_team_and_incompatible_rules_fail_closed(self):
        def other_team(*args):
            app = args[-1]
            return self.details(app, "ABCDEFGHIJ" if app == self.old else "0123456789")
        with patch.object(signing, "codesign", side_effect=other_team), self.assertRaises(ValueError):
            signing.verify_continuity(self.new, self.old)

        for name in ("new.app", "old.app"):
            def reject(*args):
                if "-R=requirement-for-" + name in args:
                    raise subprocess.CalledProcessError(1, "codesign")
                return self.details(args[-1])
            with patch.object(signing, "codesign", side_effect=reject), self.assertRaises(ValueError):
                signing.verify_continuity(self.new, self.old)

    def test_identity_is_stable_across_resources_and_signing(self):
        info = plistlib.loads((Path(__file__).resolve().parents[1] / "Resources/Info.plist").read_bytes())
        self.assertEqual(info["CFBundleIdentifier"], signing.BUNDLE_ID)
        self.assertEqual(info["CFBundleExecutable"], "Twinly")
        with patch.object(signing, "codesign", return_value="Identifier=other\nSignature=adhoc\n"):
            with self.assertRaises(ValueError):
                signing.inspect(self.new)


if __name__ == "__main__":
    unittest.main()
