"""Verify release provenance without making GitHub requests."""
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch


spec = importlib.util.spec_from_file_location(
    "release_artifact", Path(__file__).resolve().parents[1] / "scripts/release-artifact.py"
)
artifact = importlib.util.module_from_spec(spec)
spec.loader.exec_module(artifact)


class ReleaseArtifactTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.directory = Path(temporary.name)
        self.repository = "planetic-labs/plupo"
        self.tag = "v0.1.12"
        self.sha = "a" * 40
        self.run_id = "25"
        self.attempt = "1"
        (self.directory / artifact.DMG).write_bytes(b"test DMG")
        checksum = artifact.digest(self.directory / artifact.DMG)
        (self.directory / artifact.CHECKSUM).write_text(f"{checksum}  {artifact.DMG}\n")
        self.metadata = artifact.expected_metadata(
            self.repository, f"refs/tags/{self.tag}", self.sha, self.tag[1:],
            self.run_id, self.attempt, checksum,
        )

    def verify(self):
        (self.directory / artifact.METADATA).write_text(json.dumps(self.metadata))
        artifact.verify(self.directory, self.repository, self.tag, self.sha, self.run_id, self.attempt)

    def test_exact_artifact_passes(self):
        self.verify()

    def test_matching_sha_with_wrong_version_fails(self):
        self.metadata["version"] = "0.0.0"
        with self.assertRaisesRegex(ValueError, "version"):
            self.verify()

    def test_matching_sha_with_branch_ref_fails(self):
        self.metadata["ref"] = "refs/heads/main"
        with self.assertRaisesRegex(ValueError, "tag"):
            self.verify()

    def test_unexpected_content_and_bad_checksum_fail(self):
        extra = self.directory / "unexpected.txt"
        extra.touch()
        with self.assertRaisesRegex(ValueError, "exactly"):
            self.verify()
        extra.unlink()
        (self.directory / artifact.DMG).write_bytes(b"changed")
        with self.assertRaisesRegex(ValueError, "checksum"):
            self.verify()

    def test_failed_release_can_reuse_earlier_successful_package_job(self):
        run = {
            "head_sha": self.sha, "head_branch": self.tag, "path": artifact.WORKFLOW,
            "event": "push", "repository": {"full_name": self.repository},
            "head_repository": {"full_name": self.repository}, "run_attempt": 2, "conclusion": "failure",
        }
        job = {
            "name": "Build Universal DMG", "head_sha": self.sha, "conclusion": "success",
            "steps": [
                {"name": "Build and package", "conclusion": "success"},
                {"name": "Save DMG and checksum", "conclusion": "success"},
            ],
        }
        with patch.object(artifact, "github", side_effect=[run, [{"jobs": []}], [{"jobs": [job]}]]):
            self.assertEqual(artifact.source_attempt(self.repository, self.tag, self.sha, self.run_id), 1)
        with patch.object(artifact, "github", side_effect=[dict(run, event="workflow_dispatch")]):
            with self.assertRaisesRegex(ValueError, "source"):
                artifact.source_attempt(self.repository, self.tag, self.sha, self.run_id)

    def test_older_release_does_not_replace_latest(self):
        release = {"tag_name": "v0.1.12", "draft": False, "prerelease": False}
        self.assertEqual(artifact.latest_flag("v0.2.0-beta.1", [release]), "--prerelease")
        self.assertEqual(artifact.latest_flag("v0.1.9", [release]), "--latest=false")
        self.assertEqual(artifact.latest_flag("v0.1.13", [release]), "--latest")

    def test_previous_release_skips_failed_tags_and_drafts(self):
        releases = [
            {"tag_name": "v0.1.11", "draft": False, "prerelease": False},
            {"tag_name": "v0.1.12", "draft": True, "prerelease": False},
        ]
        self.assertEqual(artifact.previous_published_tag("v0.1.13", releases, ["v0.1.11", "v0.1.12"]), "v0.1.11")
        self.assertEqual(artifact.previous_published_tag("v0.1.13", releases, ["v0.1.12"]), "")
