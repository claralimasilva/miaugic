import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
import zipfile

from verify_release_apks import APK_LAYOUTS, verify_apks


class VerifyReleaseApksTest(unittest.TestCase):
    cert = "a" * 64

    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.path = Path(work.name)
        for name, abis in APK_LAYOUTS.items():
            self.apk(name, abis)

    def apk(self, name, abis):
        with zipfile.ZipFile(self.path / name, "w") as apk:
            for abi in abis:
                for lib in ("libapp.so", "libflutter.so"):
                    apk.writestr(f"lib/{abi}/{lib}", b"fixture")

    def verify(self, code="123", signer=None):
        def commands(args, **kwargs):
            if args[0].endswith("apksigner"):
                return f"Signer #1 certificate SHA-256 digest: {signer or self.cert}\n"
            return f"package: name='com.example.app' versionCode='{code}' versionName='1.2.3'\n"
        with patch("verify_release_apks.subprocess.check_output", side_effect=commands):
            return verify_apks(self.path, self.path, "com.example.app", "1.2.3", "123", self.cert)

    def test_strict_family_and_hash_metadata(self):
        metadata = self.verify()
        self.assertEqual(set(metadata["apks"]), set(APK_LAYOUTS))
        self.assertEqual(metadata["versionCode"], 123)
        self.assertEqual(metadata["apks"]["miaugic-arm64-v8a.apk"]["abis"], ["arm64-v8a"])
        for apk in metadata["apks"].values():
            self.assertRegex(apk["sha256"], r"^[0-9a-f]{64}$")
            self.assertGreater(apk["size"], 0)

    def test_reject_flutter_split_version_offsets_or_wrong_signers(self):
        with self.assertRaisesRegex(ValueError, "package or version"):
            self.verify(code="20123")
        with self.assertRaisesRegex(ValueError, "signer"):
            self.verify(signer="b" * 64)

    def test_reject_stray_plugin_native_library(self):
        with zipfile.ZipFile(self.path / "miaugic-arm64-v8a.apk", "a") as apk:
            apk.writestr("lib/x86_64/plugin.so", b"fixture")
        with self.assertRaisesRegex(ValueError, "native ABIs"):
            self.verify()

    def test_reject_missing_flutter_engine(self):
        with zipfile.ZipFile(self.path / "miaugic-arm64-v8a.apk", "w") as apk:
            apk.writestr("lib/arm64-v8a/libapp.so", b"fixture")
        with self.assertRaisesRegex(ValueError, "Flutter library"):
            self.verify()
