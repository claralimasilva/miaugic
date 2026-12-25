import hashlib
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from mirror_release import ABIS, MARKER, REPO, REPO_ID, asset_plan, mirror, version
from urllib.parse import parse_qs, urlsplit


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
        self.main = self.target
        self.tag_ref = None
        self.annotated = None
        self.ancestor = True
        self.swap_tag = False
        self.pending_reads = 0
        self.pending_digest_reads = 0
        self.timeout_reads = 0

    def release(self):
        return {"id": self.identifier, "tag_name": self.tag, "target_commitish": self.target,
                "draft": True, "prerelease": False, "body": MARKER, "assets": [],
                "upload_url": f"https://uploads.github.com/repos/{REPO}/releases/{self.identifier}/assets{{?name,label}}"}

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
            return self.main
        if args == ("api", f"repos/{REPO}/compare/{self.target}...{self.main}"):
            return json.dumps({"status": "ahead" if self.ancestor else "diverged",
                               "behind_by": 0 if self.ancestor else 1,
                               "base_commit": {"sha": self.target},
                               "merge_base_commit": {"sha": self.target}})
        if args == ("api", f"repos/{REPO}/git/ref/tags/{self.tag}"):
            if self.tag_ref is None:
                raise subprocess.CalledProcessError(1, args, stderr="gh: Not Found (HTTP 404)")
            return json.dumps({"ref": f"refs/tags/{self.tag}", "object": self.tag_ref})
        if self.annotated and args == ("api", f"repos/{REPO}/git/tags/{self.annotated['sha']}"):
            return json.dumps(self.annotated)
        if args[:4] == ("api", "--method", "POST", f"repos/{REPO}/releases"):
            self.assertIsNone(self.draft)
            self.assertIn("draft=true", args)
            self.assertIn("prerelease=false", args)
            self.assertIn(f"target_commitish={self.target}", args)
            self.creates += 1
            self.draft = self.release()
            return json.dumps(self.draft)
        if args == ("api", f"repos/{REPO}/releases/{self.identifier}"):
            if self.timeout_reads:
                self.timeout_reads -= 1
                raise subprocess.TimeoutExpired(args, 30)
            if self.missing_reads:
                self.missing_reads -= 1
                raise subprocess.CalledProcessError(1, args)
            if self.wrong_id:
                return json.dumps({**self.draft, "id": 4321})
            if self.pending_reads and self.draft["assets"]:
                self.pending_reads -= 1
                snapshot = {**self.draft, "assets": [*self.draft["assets"]]}
                latest = snapshot["assets"][-1]
                snapshot["assets"][-1] = {**latest, "state": "starter", "size": 0, "digest": None}
                return json.dumps(snapshot)
            if self.pending_digest_reads and self.draft["assets"]:
                self.pending_digest_reads -= 1
                snapshot = {**self.draft, "assets": [*self.draft["assets"]]}
                snapshot["assets"][-1] = {**snapshot["assets"][-1], "digest": None}
                return json.dumps(snapshot)
            return json.dumps(self.draft)
        if args[:3] == ("api", "--method", "POST") and args[3].startswith("https://"):

            endpoint = urlsplit(args[3])
            self.assertEqual(endpoint.scheme, "https")
            self.assertEqual(endpoint.netloc, "uploads.github.com")
            self.assertEqual(endpoint.path, f"/repos/{REPO}/releases/{self.identifier}/assets")
            self.assertTrue(self.draft["draft"])
            name = parse_qs(endpoint.query)["name"][0]
            asset = Path(args[args.index("--input") + 1])
            self.assertEqual(name, asset.name)
            self.assertIn("Content-Type: application/vnd.android.package-archive", args)
            self.assertNotIn(name, {item["name"] for item in self.draft["assets"]})
            data = asset.read_bytes()
            self.assertIn(f"Content-Length: {len(data)}", args)
            self.uploads.append(name)
            item = {"name": name, "state": "uploaded", "size": len(data),
                    "digest": "sha256:" + hashlib.sha256(data).hexdigest()}
            self.draft["assets"].append(item)
            if self.swap_tag:
                self.tag_ref = {"type": "commit", "sha": "e" * 40}
            return json.dumps(item)
        if args[:4] == ("api", "--method", "PATCH", f"repos/{REPO}/releases/{self.identifier}"):
            self.assertIn("draft=false", args)
            self.assertEqual(len(self.draft["assets"]), 4)
            self.publishes += 1
            self.draft["draft"] = False
            if self.tag_ref is None:
                self.tag_ref = {"type": "commit", "sha": self.draft["target_commitish"]}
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
        with self.assertRaisesRegex(ValueError, "ID or target changed"):
            self.run_mirror()
        self.assertEqual((self.creates, self.uploads, self.publishes), (1, [], 0))

    def test_resume_ancestor_draft_when_main_advanced_and_tag_is_annotated(self):
        self.draft = self.release()
        self.main = "c" * 40
        self.tag_ref = {"type": "tag", "sha": "d" * 40}
        self.annotated = {"sha": "d" * 40, "tag": self.tag,
                          "object": {"type": "commit", "sha": self.target}}
        self.run_mirror()
        self.assertEqual((self.creates, len(self.uploads), self.publishes), (0, 4, 1))

    def test_invalid_or_unrelated_resume_target_refuses_before_mutation(self):
        self.draft = self.release()
        self.draft["target_commitish"] = "main"
        with self.assertRaisesRegex(ValueError, "exact Git commit SHA"):
            self.run_mirror()
        self.draft["target_commitish"] = self.target
        self.main = "c" * 40
        self.ancestor = False
        with self.assertRaisesRegex(ValueError, "verified ancestor"):
            self.run_mirror()
        self.assertEqual((self.creates, self.uploads, self.publishes), (0, [], 0))

    def test_wrong_annotated_tag_target_refuses_before_mutation(self):
        self.draft = self.release()
        self.tag_ref = {"type": "tag", "sha": "d" * 40}
        self.annotated = {"sha": "d" * 40, "tag": self.tag,
                          "object": {"type": "commit", "sha": "e" * 40}}
        with self.assertRaisesRegex(ValueError, "different commit"):
            self.run_mirror()
        self.assertEqual((self.creates, self.uploads, self.publishes), (0, [], 0))

    def test_tag_swap_after_get_upload_is_id_bound_and_stops_before_publish(self):
        self.draft = self.release()
        self.swap_tag = True
        with self.assertRaisesRegex(ValueError, "different commit"):
            self.run_mirror()
        self.assertEqual((self.creates, len(self.uploads), self.publishes), (0, 1, 0))

    def test_unknown_upload_endpoint_stops_before_upload(self):
        self.draft = self.release()
        self.draft["upload_url"] = f"https://uploads.github.com.example.com/repos/{REPO}/releases/{self.identifier}/assets{{?name,label}}"
        with self.assertRaisesRegex(ValueError, "Unexpected upload endpoint"):
            self.run_mirror()
        self.assertEqual((self.creates, self.uploads, self.publishes), (0, [], 0))

    def test_transient_starter_settles_without_reupload(self):
        self.pending_reads = 2
        self.run_mirror()
        self.assertEqual((self.creates, len(self.uploads), self.publishes), (1, 4, 1))

    def test_persistent_starter_stops_without_reupload_or_publish(self):
        self.pending_reads = 100
        with self.assertRaisesRegex(ValueError, "bounded read-back"):
            self.run_mirror()
        self.assertEqual((self.creates, len(self.uploads), self.publishes), (1, 1, 0))


    def test_get_timeout_and_missing_digest_settle_without_reupload(self):
        self.timeout_reads = 1
        self.pending_digest_reads = 2
        self.run_mirror()
        self.assertEqual((self.creates, len(self.uploads), self.publishes), (1, 4, 1))
