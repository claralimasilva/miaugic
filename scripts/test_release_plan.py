import hashlib
import json
import unittest

from release_plan import LIMIT, plan, tracked_version, verified_previous


OLD = ("v1.0.3", 2003, "a" * 40)
NEW = "b" * 40


class ReleasePlanTest(unittest.TestCase):
    def test_next_patch_and_code_after_merge(self):
        self.assertEqual(plan(("v1.0.3", 2003), OLD, NEW, True), ("v1.0.4", 2004))
        self.assertEqual(plan(("v1.0.2", 2002), OLD, NEW, True, 2020), ("v1.0.4", 2021))

    def test_no_apk_for_workflow_or_doc_only(self):
        self.assertIsNone(plan(("v1.0.3", 2003), OLD, NEW, False))

    def test_explicit_bump_and_build_code_floor(self):
        self.assertEqual(plan(("v2.0.0", 2010), OLD, NEW, False), ("v2.0.0", 2010))
        self.assertEqual(plan(("v2.0.0", 2002), OLD, NEW, True), ("v2.0.0", 2004))
        with self.assertRaises(ValueError):
            plan(("v1.0.3", 2003), OLD, NEW, True, LIMIT)

    def test_rerun_keeps_same_tag_for_feed_recovery(self):
        self.assertEqual(plan(("v1.0.2", 2002), OLD, OLD[2], False), ("v1.0.3", 2003))

    def test_single_tracked_version(self):
        self.assertEqual(tracked_version("name: miaugic\nversion: 1.0.3+2003\n"), ("v1.0.3", 2003))
        with self.assertRaises(ValueError):
            tracked_version("version: 1.0.2+2002\nversion: 1.0.3+2003\n")

    def test_previous_manifest_is_bound_to_signer_and_commit(self):
        repo, cert = "claralimasilva/miaugic", "1" * 64
        payload = json.dumps({
            "version": "1.0.3", "versionCode": 2003, "sourceCommit": OLD[2],
            "signingCertificateSha256": cert,
            "apkUrl": f"https://github.com/{repo}/releases/download/v1.0.3/miaugic.apk",
        }).encode()
        names = ("miaugic.apk", "miaugic.apk.sha256", "version.json")
        release = {"tag_name": OLD[0], "assets": [
            {"name": name, "state": "uploaded", "size": 5,
             "digest": "sha256:" + hashlib.sha256(payload).hexdigest()}
            for name in names
        ]}
        self.assertEqual(verified_previous(release, payload, OLD[2], repo, cert), OLD)
        for invalid, commit, signer in ((payload + b" ", OLD[2], cert), (payload, NEW, cert),
                                        (payload, OLD[2], "2" * 64)):
            with self.assertRaises(ValueError):
                verified_previous(release, invalid, commit, repo, signer)
