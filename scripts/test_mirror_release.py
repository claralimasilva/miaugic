import unittest

from mirror_release import MARKER, asset_plan, version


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
