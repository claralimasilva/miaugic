import copy
import unittest
from unittest.mock import patch
import json

import recover_v1_0_17 as recovery
import test_mirror_release


class RecoveryPolicyTest(unittest.TestCase):
    def source(self):
        return {"id": recovery.SOURCE_RELEASE, "tag_name": recovery.TAG, "draft": False,
                "prerelease": False, "published_at": "2026-12-25T13:42:13Z", "created_at": "2026-12-25T13:31:58Z", "assets": [
                    {"name": n, "id": i, "size": s, "digest": "sha256:" + d, "state": "uploaded"}
                    for n, (i, s, d) in recovery.ASSETS.items()]}
    def tag(self):
        return {"ref": "refs/tags/" + recovery.TAG, "object": {"type": "commit", "sha": recovery.SOURCE_SHA}}

    def test_source_identity_and_all_metadata_bound(self):
        source = self.source()
        recovery.source_metadata(source, self.tag())
        for field, value in [("id", 2), ("tag_name", "v1.0.18"), ("draft", True), ("published_at", "other")]:
            with self.subTest(field=field), self.assertRaises(ValueError):
                recovery.source_metadata({**source, field: value}, self.tag())
        for field, value in [("id", 2), ("digest", "sha256:bad"), ("state", "starter"), ("size", 1)]:
            changed = copy.deepcopy(source)
            changed["assets"][1][field] = value
            with self.subTest(field=field), self.assertRaises(ValueError):
                recovery.source_metadata(changed, self.tag())
        with self.assertRaises(ValueError):
            recovery.source_metadata(source, {**self.tag(), "object": {"type": "commit", "sha": "d" * 40}})

    def test_authorization_main_only(self):
        env = {"GITHUB_REPOSITORY": recovery.SOURCE, "GITHUB_REPOSITORY_ID": str(recovery.SOURCE_REPO_ID),
               "GITHUB_REF": "refs/heads/main", "GITHUB_EVENT_NAME": "workflow_dispatch", "GITHUB_SHA": "a" * 40}
        self.assertEqual(recovery.authorized(env), "a" * 40)
        for field, value in [("GITHUB_REPOSITORY", "other/repo"), ("GITHUB_REPOSITORY_ID", "1"),
                             ("GITHUB_REF", "refs/pull/1/merge"), ("GITHUB_EVENT_NAME", "pull_request")]:
            with self.subTest(field=field), self.assertRaises(ValueError):
                recovery.authorized({**env, field: value})

    def test_public_release_exact_complete_and_feed_monotonic(self):
        assets = [{"name": n, "size": s, "digest": d, "state": "uploaded",
                   "browser_download_url": f"https://github.com/{recovery.mirror.REPO}/releases/download/{recovery.TAG}/{n}"}
                  for n, (s, d) in recovery.PUBLIC_ASSETS.items()]
        release = {"id": recovery.DEST_RELEASE, "tag_name": recovery.TAG, "draft": False, "prerelease": False, "assets": assets}
        recovery.public_metadata(release)
        for changed in [{**release, "id": 0}, {**release, "draft": True}, {**release, "assets": assets[:-1]}]:
            with self.assertRaises(ValueError):
                recovery.public_metadata(changed)
        self.assertTrue(recovery.feed_decision(recovery.OLD, recovery.OLD))
        self.assertFalse(recovery.feed_decision(recovery.NEW, recovery.OLD))
        with self.assertRaises(ValueError):
            recovery.feed_decision({**recovery.NEW, "tag": "v1.0.18", "versionCode": 2018}, recovery.OLD)

    def test_earlier_feed_reconciles_only_with_deployed_predecessor(self):
        self.assertTrue(recovery.feed_decision(recovery.EARLIER, recovery.OLD))
        for old, deployed in [(recovery.EARLIER, recovery.EARLIER), (recovery.OLD, recovery.NEW),
                              ({}, recovery.OLD), (recovery.OLD, {})]:
            with self.assertRaises(ValueError):
                recovery.feed_decision(old, deployed)

    def test_feed_never_mutates_if_public_verification_fails(self):
        with patch.object(recovery, "require_current"), patch.object(recovery, "preflight",
                return_value=("a"*40, recovery.EARLIER, True)), \
                patch.object(recovery, "public_verified", side_effect=ValueError("bad public bytes")), \
                patch.object(recovery, "graphql") as graphql:
            with self.assertRaisesRegex(ValueError, "bad public bytes"):
                recovery.advance("b"*64)
            graphql.assert_not_called()

    def test_preflight_stops_without_permission_or_tombstone(self):
        for response in ({"repository": {"viewerPermission": "READ"}},
                         {"repository": {"viewerPermission": "WRITE", "ref": None},
                          "__type": {"inputFields": [{"name": "expectedHeadOid"}]}}):
            with patch.object(recovery, "graphql", return_value=response), \
                    patch.object(recovery, "api", return_value={"object": {"sha": "a"*40}}):
                with self.assertRaises(ValueError):
                    recovery.feed_snapshot()

    def test_feed_conflict_even_when_content_unchanged(self):
        with patch.object(recovery, "require_current"), patch.object(recovery, "preflight",
                return_value=("a"*40, recovery.EARLIER, True)), \
                patch.object(recovery, "public_verified"), patch.object(recovery, "feed_snapshot",
                return_value=("b"*40, recovery.EARLIER)), patch.object(recovery, "graphql") as graphql:
            with self.assertRaisesRegex(ValueError, "advanced concurrently"):
                recovery.advance("c"*64)
            graphql.assert_not_called()

    def test_atomic_one_file_cas_and_tombstone_rejected(self):
        parent, commit = "a"*40, "b"*40
        for result in ({"createCommitOnBranch": None},
                       {"createCommitOnBranch": {"commit": {"oid": commit, "parents": {"nodes": [{"oid": parent}]}}}}):
            with patch.object(recovery, "require_current"), patch.object(recovery, "preflight",
                    return_value=(parent, recovery.EARLIER, True)), patch.object(recovery, "public_verified"), \
                    patch.object(recovery, "feed_snapshot", side_effect=[(parent, recovery.EARLIER), (commit, recovery.NEW)]), \
                    patch.object(recovery, "deployed_feed", return_value=recovery.OLD), \
                    patch.object(recovery, "public_identity") as identity, patch.object(recovery, "graphql", return_value=result) as graphql:
                if not result["createCommitOnBranch"]:
                    with self.assertRaises(ValueError):
                        recovery.advance("c"*64)
                else:
                    recovery.advance("c"*64)
                identity.assert_called_once()
                graphql.assert_called_once()
                input = graphql.call_args.args[1]["input"]
                self.assertEqual(input["expectedHeadOid"], parent)
                self.assertEqual(input["fileChanges"]["additions"][0]["path"], "version.json")
                self.assertEqual(len(input["fileChanges"]["additions"]), 1)


class RecoveryExactDraftTest(test_mirror_release.MirrorReadBackTest):
    def test_recovery_refuses_missing_or_wrong_release_before_upload(self):
        for draft in (None, {**self.release(), "id": 777}):
            self.draft = draft
            with patch.object(recovery.mirror, "gh", side_effect=self.mock_gh), \
                    patch.object(recovery.mirror.time, "sleep"), patch.object(recovery.mirror, "assert_previous_code"):
                with self.assertRaisesRegex(ValueError, "exact existing release ID"):
                    recovery.mirror.mirror(self.directory, self.tag, 2017, "b" * 64, self.directory, required_release_id=self.identifier)
            self.assertEqual((self.creates, self.uploads, self.publishes), (0, [], 0))

    def test_recovery_resumes_exact_release_and_is_idempotent(self):
        self.draft = self.release()
        self.hidden_lists = 2 # bounded missing initial list retries, never creates
        with patch.object(recovery.mirror, "gh", side_effect=self.mock_gh), \
                patch.object(recovery.mirror.time, "sleep"), patch.object(recovery.mirror, "assert_previous_code"):
            for _ in range(2):
                recovery.mirror.mirror(self.directory, self.tag, 2017, "b" * 64, self.directory, required_release_id=self.identifier)
        self.assertEqual((self.creates, len(self.uploads), self.publishes), (0, 4, 1))


class RecoveryEnvironmentGateTest(unittest.TestCase):
    def test_environment_gate_is_first_and_fails_closed(self):
        import os
        from pathlib import Path
        import re
        import subprocess
        workflow = (Path(__file__).resolve().parents[1] / ".github/workflows/recover-v1-0-17.yml").read_text()
        first = workflow.split("    steps:\n", 1)[1].split("      - uses: actions/checkout@v4", 1)[0]
        self.assertIn("Require environment opt-in before recovery", first)
        self.assertIn("MIRROR_ENABLED: ${{ vars.MIAUGIC_PUBLIC_MIRROR_ENABLED }}", first)
        self.assertIn("RELEASE_ENABLED: ${{ vars.MIAUGIC_RELEASE_ENABLED }}", first)
        self.assertNotIn("GH_TOKEN:", first)
        self.assertNotIn("if:", first)
        guard = re.search(r"        run: \|\n((?:          .*\n)+)", first).group(1)
        guard = "\n".join(line[10:] for line in guard.splitlines())
        for mirror, release in ((None, None), ("true", None), (None, "true"),
                                ("false", "true"), ("true", "false"), ("true", "true")):
            env = {k: v for k, v in os.environ.items() if k not in ("MIRROR_ENABLED", "RELEASE_ENABLED")}
            if mirror is not None:
                env["MIRROR_ENABLED"] = mirror
            if release is not None:
                env["RELEASE_ENABLED"] = release
            result = subprocess.run(["bash", "-c", guard + "\nprintf 'MUTATION_STEP_REACHED'"], env=env,
                                    capture_output=True, text=True, check=False)
            allowed = mirror == release == "true"
            self.assertEqual(result.returncode == 0, allowed)
            self.assertEqual("MUTATION_STEP_REACHED" in result.stdout, allowed)
