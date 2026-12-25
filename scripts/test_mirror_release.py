import hashlib
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from mirror_release import ABIS, MARKER, REPO, REPO_ID, asset_plan, mirror, version


class MirrorPolicyTest(unittest.TestCase):
    expected = {"one.apk": (10, "sha256:a"), "two.apk": (20, "sha256:b")}
    asset = {"name": "one.apk", "state": "uploaded", "size": 10, "digest": "sha256:a"}
    second = {"name": "two.apk", "state": "uploaded", "size": 20, "digest": "sha256:b"}

    def release(self, *assets, **flags):
        return {"assets": list(assets), "draft": True, "prerelease": False, "body": MARKER, **flags}

    def test_complete_published_is_idempotent(self):
        self.assertEqual(asset_plan(self.release(self.asset, self.second, draft=False), self.expected), set())

    def test_known_partial_draft_uploads_only_missing(self):
        self.assertEqual(asset_plan(self.release(self.asset), self.expected), {"two.apk"})

    def test_mismatch_unowned_draft_or_partial_public_are_not_modified(self):
        for rel in (self.release(self.asset, draft=False),
                    self.release(self.asset, body="Manual"),
                    self.release(self.asset, prerelease=True),
                    self.release({**self.asset, "digest": "sha256:C"}),
                    self.release({**self.asset, "state": "starter"}),
                    self.release(self.asset, self.asset)):
            with self.subTest(release=rel), self.assertRaises(ValueError):
                asset_plan(rel, self.expected)

    def test_tags_sort_numerically_and_reject_previews(self):
        self.assertGreater(version("v1.0.14"), version("v1.0.9"))
        for invalid in ("main", "v1.0.14-preview", "v1.0.01", "../v1.0.14"):
            with self.assertRaises(ValueError):
                version(invalid)


class MirrorReadBackTest(unittest.TestCase):
    tag = "v1.0.17"
    target = "a" * 40
    identifier = 1234
    previous = {"id": 1233, "tag_name": "v1.0.16", "draft": False, "prerelease": False, "assets": []}

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.directory = Path(self.temp.name)
        for name in ("miaugic.apk", *(f"miaugic-{abi}.apk" for abi in ABIS)):
            (self.directory / name).write_bytes(name.encode())
        self.draft = None
        self.creates = 0
        self.publishes = 0
        self.uploads = []
        self.hidden_lists = 0
        self.missing_reads = 0
        self.wrong_id = False

    def release(self):
        return {"id": self.identifier, "tag_name": self.tag, "target_commitish": self.target,
                "draft": True, "prerelease": False, "body": MARKER, "assets": []}

    def mock_gh(self, *args):
        if args == ("api", f"repos/{REPO}"):
            return json.dumps({"full_name": REPO, "id": REPO_ID, "private": False, "fork": False, "default_branch": "main"})
        if args == ("api", "--paginate", "--slurp", f"repos/{REPO}/releases?per_page=100"):
            visible = self.draft
            if self.hidden_lists and self.draft is not None:
                self.hidden_lists -= 1
                visible = None
            return json.dumps([[self.previous, *([visible] if visible else [])]])
        if args[:2] == ("api", f"repos/{REPO}/git/ref/heads/main"):
            return self.target
        if args[:4] == ("api", "--method", "POST", f"repos/{REPO}/releases"):
            self.assertIsNone(self.draft)
            self.assertIn("draft=true", args)
            self.assertIn("prerelease=false", args)
            self.assertIn(f"target_commitish={self.target}", args)
            self.creates += 1
            self.draft = self.release()
            return json.dumps(self.draft)
        if args == ("api", f"repos/{REPO}/releases/{self.identifier}"):
            if self.missing_reads:
                self.missing_reads -= 1
                raise subprocess.CalledProcessError(1, args)
            if self.wrong_id:
                return json.dumps({**self.draft, "id": 4321})
            return json.dumps(self.draft)
        if args[:3] == ("release", "upload", self.tag):
            self.assertNotIn("--clobber", args)
            self.assertTrue(self.draft["draft"])
            asset = Path(args[3])
            self.assertNotIn(asset.name, {item["name"] for item in self.draft["assets"]})
            data = asset.read_bytes()
            self.uploads.append(asset.name)
            self.draft["assets"].append({"name": asset.name, "state": "uploaded", "size": len(data),
                                         "digest": "sha256:" + hashlib.sha256(data).hexdigest()})
            return ""
        if args[:4] == ("api", "--method", "PATCH", f"repos/{REPO}/releases/{self.identifier}"):
            self.assertIn("draft=false", args)
            self.assertEqual(len(self.draft["assets"]), 4)
            self.publishes += 1
            self.draft["draft"] = False
            return json.dumps(self.draft)
        self.fail(f"Unexpected command: {args}")

    def run_mirror(self):
        with patch("mirror_release.gh", side_effect=self.mock_gh), \
                patch("mirror_release.time.sleep"), \
                patch("mirror_release.assert_previous_code") as previous:
            mirror(self.directory, self.tag, 2017, "b" * 64, self.directory)
            return previous

    def test_delayed_visibility_creates_once_publishes_verified_exact_id(self):
        self.hidden_lists = 2
        self.missing_reads = 1
        previous = self.run_mirror()
        previous.assert_called_once()
        self.assertEqual((self.creates, len(self.uploads), self.publishes), (1, 4, 1))
        self.assertFalse(self.draft["draft"])
        self.run_mirror()
        self.assertEqual((self.creates, len(self.uploads), self.publishes), (1, 4, 1))

    def test_existing_owned_draft_resumes_only_missing_assets(self):
        self.draft = self.release()
        source = self.directory / "miaugic.apk"
        data = source.read_bytes()
        self.draft["assets"].append({"name": f"Miaugic-{self.tag}.apk", "state": "uploaded",
                                     "size": len(data), "digest": "sha256:" + hashlib.sha256(data).hexdigest()})
        self.run_mirror()
        self.assertEqual((self.creates, len(self.uploads), self.publishes), (0, 3, 1))

    def test_unverified_read_back_stops_without_repeating_mutations(self):
        self.hidden_lists = 100
        with self.assertRaisesRegex(ValueError, "bounded read-back"):
            self.run_mirror()
        self.assertEqual((self.creates, self.uploads, self.publishes), (1, [], 0))
        self.assertTrue(self.draft["draft"])

    def test_wrong_id_stops_before_upload_or_publish(self):
        self.wrong_id = True
        with self.assertRaisesRegex(ValueError, "ID changed"):
            self.run_mirror()
        self.assertEqual((self.creates, self.uploads, self.publishes), (1, [], 0))
