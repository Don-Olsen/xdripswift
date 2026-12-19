"""Offline source backup checks with disposable Git repositories and a simulated cloud."""
import contextlib
import hashlib
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest import mock

import build_lock as locks
import release_source_backup as b


class FakeCloud:
    def __init__(self, root):
        self.root = root
        self.dataless = False
        self.tamper = False
        self.events = []

    def status(self, path):
        self.events.append("status")
        return {"isUbiquitous": True, "isUploaded": True, "isUploading": False,
                "dataless": self.dataless, "downloaded": not self.dataless, "hasConflicts": False}

    def evict(self, path):
        self.events.append("evict")
        self.dataless = True

    def download(self, path):
        self.events.append("download")
        self.dataless = False
        if self.tamper:
            path = Path(path).resolve()
            if self.root not in path.parents or path.stat().st_nlink != 1:
                raise AssertionError("Unexpected path outside test cloud or linked file")
            data = bytearray(path.read_bytes())
            data[-1] ^= 1  # Same length, wrong checksum.
            path.write_bytes(data)


class SourceBackupTests(unittest.TestCase):
    branch = "integration/upstream-7.1.1"
    extra = "local/work"
    tag = "testflight-7.1.1-4399"

    def setUp(self):
        stack = contextlib.ExitStack()
        self.addCleanup(stack.close)
        self.base = Path(stack.enter_context(tempfile.TemporaryDirectory())).resolve()
        self.root = self.base / "repo"
        self.root.mkdir()
        self.cloud = FakeCloud(self.base / "cloud")
        self.cloud.root.mkdir()
        env = {k: v for k, v in os.environ.items()
               if not k.startswith(("GIT_", "XDRIP_", "APP_STORE_CONNECT_", "ASC_"))}
        env.update(HOME=str(self.base), GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1",
                   GIT_ALLOW_PROTOCOL="file", GIT_OPTIONAL_LOCKS="0")
        stack.enter_context(mock.patch.dict(os.environ, env, clear=True))
        stack.enter_context(mock.patch.object(locks, "lock_path", return_value=self.base / "lock"))
        stack.enter_context(mock.patch.object(b.archive, "DEFAULT_CLOUD_ROOT", self.cloud.root))
        stack.enter_context(mock.patch.object(b.archive, "CloudBackend", side_effect=AssertionError("real cloud")))
        self.check_private = stack.enter_context(mock.patch.object(b, "check_private"))
        stack.enter_context(mock.patch.object(b.guard, "idle"))
        stack.enter_context(mock.patch.object(b.guard, "ensure_unopened"))

        self.git("init", "-q", "-b", self.branch)
        self.git("config", "user.name", "Fixture")
        self.git("config", "user.email", "fixture@example.invalid")
        self.git("config", "core.hooksPath", os.devnull)
        (self.root / ".gitignore").write_text("build/\n")
        self.source = self.root / "source.swift"
        self.source.write_text("committed source\n")
        self.git("add", ".gitignore", "source.swift")
        self.git("commit", "-qm", "release")
        self.git("tag", "-a", self.tag, "-m", "annotated release")
        checkpoint = self.git("rev-parse", "HEAD")
        tree = self.git("rev-parse", "HEAD^{tree}")
        (self.root / "status.md").write_text("internal testing\n")
        self.git("add", "status.md")
        self.git("commit", "-qm", "record status")
        self.state = {"step": "status-recorded", "appleStatus": "internal-testing",
                      "tag": self.tag, "version": "7.1.1", "build": "4399", "branch": self.branch,
                      "checkpoint": checkpoint, "tree": tree, "statusCommit": self.git("rev-parse", "HEAD")}
        for branch in (self.extra, "private/unrelated"):
            tip = self.git("commit-tree", tree, "-p", checkpoint, "-m", branch)
            self.git("branch", branch, tip)
        self.git("tag", "unrelated-tag", "private/unrelated")

        config = self.root / "build/release-automation"
        self.opt_in = config / "source-backup/config.json"
        self.archive_config = config / "archive/config.json"
        b.archive.save_json(self.archive_config, {"enabled": True, "icloudRoot": str(self.cloud.root),
                                                 "waitSeconds": 0.01})
        b.archive.save_json(self.opt_in, {"enabled": True})
        self.evidence = self.root / "build/test.log"
        self.evidence.write_text("local evidence\n")

    def git(self, *args, cwd=None):
        return subprocess.check_output(["git", *args], cwd=cwd or self.root, text=True).strip()

    def backup(self, extra=(), **changes):
        return b.automatic_backup(self.root, dict(self.state, **changes), extra_branches=extra, cloud=self.cloud)

    def bundle(self):
        files = list(self.cloud.root.rglob("*.gitbundle"))
        self.assertEqual(len(files), 1)
        self.assertEqual(files[0].suffix, ".gitbundle")
        return files[0]

    def test_disabled_or_missing_opt_in_does_not_contact_cloud(self):
        b.archive.save_json(self.opt_in, {"enabled": False})
        self.assertIsNone(self.backup())
        self.opt_in.unlink()
        self.assertIsNone(self.backup())
        self.assertEqual(self.cloud.events, [])
        self.assertEqual(list(self.cloud.root.iterdir()), [])

    def test_source_opt_in_requires_enabled_archive(self):
        b.archive.save_json(self.archive_config, {"enabled": False})
        self.assertIsNone(self.backup())
        self.assertEqual(self.cloud.events, [])

    def test_only_named_local_work_branches_can_be_added(self):
        for branch in ("private/unrelated", "local/missing"):
            with self.subTest(branch=branch), self.assertRaises(b.archive.ArchiveBlocked):
                self.backup(extra=(branch,))
        self.assertEqual(self.cloud.events, [])

    def test_unconfirmed_private_folder_blocks_copy(self):
        self.check_private.side_effect = b.archive.ArchiveBlocked("shared folder")
        with self.assertRaises(b.archive.ArchiveBlocked):
            self.backup()
        self.assertEqual(list(self.cloud.root.rglob("*.gitbundle")), [])
        self.assertEqual(self.cloud.events, [])

    def test_incomplete_or_inconsistent_release_cannot_create_a_bundle(self):
        for change in ({"step": "uploaded"}, {"appleStatus": "processing"}, {"build": "4400"},
                       {"checkpoint": self.state["statusCommit"]}, {"tree": self.git("rev-parse", "HEAD^{tree}")},
                       {"statusCommit": self.git("rev-parse", "private/unrelated")}):
            with self.subTest(change=change), self.assertRaises(b.archive.ArchiveBlocked):
                self.backup(**change)
        self.assertEqual(self.cloud.events, [])
        self.assertEqual(list(self.cloud.root.rglob("*.gitbundle")), [])

    def test_roundtrip_restores_only_selected_refs_and_preserves_local_work(self):
        self.source.write_text("uncommitted source\n")
        before = b.guard.git_snapshot(self.root)
        with locks.build_lock():
            receipt = self.backup(extra=(self.extra,))
        self.assertEqual(b.guard.git_snapshot(self.root), before)
        self.assertEqual(self.source.read_text(), "uncommitted source\n")
        self.assertEqual(self.evidence.read_text(), "local evidence\n")
        self.assertLess(self.cloud.events.index("evict"), self.cloud.events.index("download"))
        bundle = self.bundle()
        self.assertEqual(receipt["sha256"], hashlib.sha256(bundle.read_bytes()).hexdigest())
        self.assertTrue(receipt["verifiedAt"])

        # A fresh repository has no source objects to fill gaps in a partial bundle.
        restored = self.base / "restored.git"
        self.git("init", "-q", "--bare", str(restored))
        heads = self.git("bundle", "unbundle", str(bundle), cwd=restored)
        refs = {name: oid for oid, name in (line.split() for line in heads.splitlines())}
        self.assertEqual(refs, {"refs/heads/" + self.branch: self.state["statusCommit"],
                                "refs/heads/" + self.extra: self.git("rev-parse", self.extra),
                                "refs/tags/" + self.tag: self.git("rev-parse", self.tag)})
        tag_object = refs["refs/tags/" + self.tag]
        self.assertEqual(self.git("rev-parse", tag_object + "^{commit}", cwd=restored), self.state["checkpoint"])
        self.assertEqual(self.git("show", tag_object + ":source.swift", cwd=restored), "committed source")
        self.assertEqual(self.git("show", self.state["statusCommit"] + ":status.md", cwd=restored), "internal testing")
        for oid in (self.git("rev-parse", "private/unrelated"), self.git("hash-object", "source.swift"),
                    self.git("hash-object", "build/test.log")):
            result = subprocess.run(["git", "cat-file", "-e", oid], cwd=restored, capture_output=True)
            self.assertNotEqual(result.returncode, 0)

    def test_default_refs_and_retry_do_not_duplicate_or_redownload(self):
        first = self.backup()
        bundle = self.bundle()
        names = {line.split()[1] for line in self.git("bundle", "list-heads", str(bundle)).splitlines()}
        self.assertEqual(names, {"refs/heads/" + self.branch, "refs/tags/" + self.tag})
        downloads = self.cloud.events.count("download")
        self.assertGreater(downloads, 0)
        # A later status refresh can create another documentation commit for the same tag.
        self.assertEqual(self.backup(), first)
        (self.root / "status.md").write_text("status refreshed\n")
        self.git("commit", "-qam", "refresh status")
        self.assertEqual(self.backup(statusCommit=self.git("rev-parse", "HEAD")), first)
        self.assertEqual(self.bundle(), bundle)
        self.assertEqual(self.cloud.events.count("download"), downloads)

    def test_interrupted_publication_retries_without_partial_cloud_file(self):
        with mock.patch.object(b, "publish", side_effect=OSError("interrupted")), self.assertRaises(OSError):
            self.backup()
        self.assertFalse(list(self.cloud.root.rglob("*.gitbundle")))
        receipt = self.backup()
        guide = self.bundle().with_name("Gendan.txt").read_text()
        self.assertIn(receipt["sha256"], guide)
        self.assertIn(self.branch, guide)
        self.assertTrue(receipt["guideUploadedAt"])

    def test_concurrent_file_never_overwritten(self):
        real_publish = b.publish
        def conflict(source, target):
            target.write_bytes(b"existing file")
            real_publish(source, target)
        with mock.patch.object(b, "publish", side_effect=conflict), self.assertRaises(FileExistsError):
            self.backup()
        self.assertEqual(self.bundle().read_bytes(), b"existing file")
        with self.assertRaises(b.archive.ArchiveBlocked):
            self.backup()
        self.assertEqual(self.bundle().read_bytes(), b"existing file")

    def test_retry_rejects_changed_local_copy_of_same_size(self):
        self.backup()
        self.cloud.dataless = False
        path = self.bundle()
        path.write_bytes(b"x" * path.stat().st_size)
        with self.assertRaisesRegex(b.archive.ArchiveBlocked, "checksum"):
            self.backup()

    def test_tampered_download_blocks_verification_and_preserves_originals(self):
        self.cloud.tamper = True
        before = b.guard.git_snapshot(self.root)
        with self.assertRaisesRegex(b.archive.ArchiveBlocked, "checksum"):
            self.backup()
        self.assertIn("download", self.cloud.events)
        record = self.opt_in.with_name(self.tag + ".json")
        self.assertFalse(b.archive.read_json(record).get("verifiedAt"))
        self.assertEqual(b.guard.git_snapshot(self.root), before)
        self.assertEqual(self.source.read_text(), "committed source\n")
        self.assertEqual(self.evidence.read_text(), "local evidence\n")


if __name__ == "__main__":
    unittest.main()
