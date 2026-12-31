"""Exercise the Windows release path offline using temporary artifacts."""

import os
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import release_ci as ci
import plistlib


class WindowsReleaseTests(unittest.TestCase):
    version = "1.3.0"
    tag = "v1.3.0"
    sha = "a" * 40
    setup = "ClickAPK-1.3.0-windows-x64-setup.exe"
    portable = "ClickAPK-1.3.0-windows-x64-portable.zip"
    kit = "ClickAPK-Windows-Tests.zip"

    def mock(self, target, attribute):
        mock = patch.object(target, attribute)
        self.addCleanup(mock.stop)
        return mock.start()

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.addCleanup(os.chdir, os.getcwd())
        os.chdir(tmp.name)
        self.api = self.mock(ci, "api")
        self.source = self.mock(ci, "source")
        self.rehearsal = self.mock(ci, "rehearsal")
        self.rehearsal.return_value = "candidate-2"
        self.upload = self.mock(subprocess, "run")
        self.dist = Path("dist/windows")
        self.dist.mkdir(parents=True)
        lines = []
        for name in ("ClickAPK-Portable-x64.zip", "ClickAPK-Setup-x64.exe", self.kit):
            path = self.dist / name
            path.write_bytes(name.encode())
            lines.append(f"{ci.digest(path)}  {name}\r\n")
        (self.dist / "SHA256SUMS.txt").write_bytes("".join(lines).encode())

    def assemble(self):
        ci.stage_windows(self.version, self.dist, ci.DIR)
        self.assertEqual({p.name for p in ci.DIR.iterdir()}, {self.setup, self.portable})
        for image in ci.images(self.version):
            (ci.DIR / image).write_bytes(image.encode())
        return ci.candidate(self.version, assemble=True)

    def prepare(self):
        hashes = self.assemble()
        self.source.return_value = self.sha, "12", hashes[ci.SUMS]
        self.assets = [dict(name=n, state="uploaded", size=(ci.DIR / n).stat().st_size,
                            digest="sha256:" + h) for n, h in hashes.items()]
        self.draft = dict(id=9, tag_name=self.tag, draft=True, assets=[], prerelease=False,
                          name="ClickAPK 1.3.0", body=ci.release_notes(self.version, "notes"))
        self.staged = dict(self.draft, assets=self.assets)
        self.public = dict(self.staged, draft=False, html_url="release")

    def test_versions_and_changelogs_must_agree(self):
        ci.RESOURCES.mkdir(parents=True)
        for name in ci.PLISTS:
            (ci.RESOURCES / name).write_bytes(plistlib.dumps(dict(CFBundleVersion="4",
                                                                 CFBundleShortVersionString=self.version)))
        Path("CHANGELOG.md").write_text("## [1.3.0]\nMac notes")
        project = Path("windows/src/Desktop/Desktop.csproj")
        project.parent.mkdir(parents=True)
        project.write_text("<Project><PropertyGroup><Version>1.3.0</Version></PropertyGroup></Project>")
        manifest = project.with_name("app.manifest")
        manifest.write_text('<assembly><assemblyIdentity version="1.3.0.0"/></assembly>')
        notes = Path("windows/CHANGELOG.md")
        notes.write_text("## [1.3.0]\nWindows notes")
        version, build, changes = ci.release_metadata()
        self.assertEqual((version, build), (self.version, 4))
        for text in ("Mac notes", "Windows notes"):
            self.assertIn(text, changes)
        for path in (project, manifest, notes, Path("CHANGELOG.md")):
            original = path.read_text()
            path.write_text(original.replace("1.3.0", "1.3.1"))
            with self.subTest(path=path), self.assertRaises(ValueError):
                ci.release_metadata()
            path.write_text(original)

    def test_summary_binds_all_four_packages_to_one_tag(self):
        hashes = self.assemble()
        with patch.dict(os.environ, GITHUB_RUN_ID="12", GITHUB_SHA=self.sha,
                        CANDIDATE_URL="link", GITHUB_STEP_SUMMARY="summary"):
            ci.summary(self.version, "notes")
        text = Path("summary").read_text(encoding="utf-8")
        self.assertIn(f"git tag -a {self.tag} {self.sha} -m 'Rehearsal: 12' "
                      f"-m 'SHA256SUMS: {hashes[ci.SUMS]}'", text)
        self.assertIn(f"git push origin refs/tags/{self.tag}", text)

    def test_downloads_share_one_tag_and_checksum_file(self):
        notes = ci.release_notes(self.version, "Windows changes")
        for name in (*ci.images(self.version), self.setup, self.portable, ci.SUMS):
            self.assertIn(f"/releases/download/{self.tag}/{name}", notes)
        for phrase in ("Windows changes", "未签名", "Unsigned", "Get-FileHash"):
            self.assertIn(phrase, notes)
        for phrase in (self.kit, "releases/latest", "SHA256SUMS.txt", "v1.3.0-windows"):
            self.assertNotIn(phrase, notes)

    def test_only_relabel_verified_public_files(self):
        hashes = self.assemble()
        self.assertEqual(set(hashes), {*ci.images(self.version), self.setup, self.portable, ci.SUMS})
        self.assertEqual({p.name for p in ci.DIR.iterdir()}, set(hashes))
        self.assertEqual((ci.DIR / self.setup).read_bytes(), b"ClickAPK-Setup-x64.exe")
        self.assertEqual((ci.DIR / self.portable).read_bytes(), b"ClickAPK-Portable-x64.zip")
        manifest = ci.checksums({name: ci.digest(ci.DIR / name) for name in ci.packages(self.version)})
        self.assertEqual((ci.DIR / ci.SUMS).read_bytes(), manifest)
        self.assertEqual(ci.candidate(self.version), hashes)
        extra = ci.DIR / self.kit
        extra.write_bytes(b"internal")
        with self.assertRaises(ValueError):
            ci.candidate(self.version)
        extra.unlink()
        (ci.DIR / self.setup).write_bytes(b"replacement")
        with self.assertRaises(ValueError):
            ci.candidate(self.version)

    def test_corrupt_local_package(self):
        (self.dist / "ClickAPK-Portable-x64.zip").write_bytes(b"replacement")
        with self.assertRaises(ValueError):
            self.assemble()

    def test_plan_uses_unified_rehearsal(self):
        self.source.return_value = self.sha, "12", "b" * 64
        self.api.return_value = [[dict(tag_name="v1.0.0-windows", draft=False, prerelease=True)]]
        with patch.dict(os.environ, GITHUB_OUTPUT="output"):
            ci.promote("plan", self.version, 4, "notes")
        self.source.assert_called_once_with(self.tag)
        self.rehearsal.assert_called_once_with("12", self.sha)
        self.assertIn("candidate=candidate-2", Path("output").read_text())
        self.upload.assert_not_called()

    def test_unreviewed_hash_never_creates_a_draft(self):
        self.prepare()
        self.source.return_value = self.sha, "12", "0" * 64
        self.api.return_value = [[]]
        with self.assertRaises(ValueError):
            ci.promote("publish", self.version, 4, "notes")
        self.api.assert_called_once_with("releases?per_page=100", paginate=True)
        self.upload.assert_not_called()

    def test_reject_older_windows_version(self):
        self.api.return_value = [[dict(tag_name="v1.3.1-windows", draft=False, prerelease=True)]]
        with self.assertRaises(ValueError):
            ci.current(self.version, 4, "0" * 64)

    def test_publish_as_latest_and_replay_without_touching_latest(self):
        self.prepare()
        self.api.side_effect = [[[]], self.draft, self.staged, self.public, self.public, [[self.public]]]
        ci.promote("publish", self.version, 4, "notes")
        ci.promote("publish", self.version, 4, "notes")
        calls = self.api.call_args_list
        self.assertEqual([c.args[0] for c in calls], ["releases?per_page=100", "releases",
                           "releases/9", "releases/9", "releases/latest", "releases?per_page=100"])
        self.assertEqual(calls[1].kwargs["method"], "POST")
        draft = calls[1].kwargs["data"]
        for key in ("draft", "prerelease", "tag_name", "name", "body"):
            self.assertEqual(draft[key], self.draft[key])
        self.assertEqual(calls[3].kwargs["method"], "PATCH")
        public = calls[3].kwargs["data"]
        self.assertFalse(public["draft"])
        self.assertFalse(public["prerelease"])
        self.assertEqual(public["make_latest"], "true")
        self.upload.assert_called_once()
        args = self.upload.call_args.args[0]
        self.assertEqual(args[:4], ["gh", "release", "upload", self.tag])
        self.assertCountEqual(args[4:], [str(ci.DIR / n) for n in (*ci.packages(self.version), ci.SUMS)]
                              + ["--repo", ci.REPO])
        self.rehearsal.assert_called_once()

    def test_only_resume_a_matching_draft(self):
        self.prepare()
        for change in (dict(prerelease=True), dict(body="changed"),
                       dict(assets=[dict(self.assets[0], name=self.kit)]),
                       dict(assets=[dict(self.assets[0], digest="sha256:" + "0" * 64)])):
            self.api.side_effect = [[[dict(self.draft, **change)]]]
            with self.subTest(change=change), self.assertRaises(ValueError):
                ci.promote("publish", self.version, 4, "notes")
        self.upload.assert_not_called()
        partial = dict(self.draft, assets=self.assets[:1])
        self.api.side_effect = [[[partial]], self.staged, self.public, self.public]
        ci.promote("publish", self.version, 4, "notes")
        args = self.upload.call_args.args[0]
        self.assertNotIn(str(ci.DIR / self.assets[0]["name"]), args)
        self.assertNotIn("--clobber", args)
        for asset in self.assets[1:]:
            self.assertIn(str(ci.DIR / asset["name"]), args)

    def test_remote_mismatch_never_publishes(self):
        self.prepare()
        for change in (dict(state="starter"), dict(digest="sha256:" + "0" * 64), dict(size=1)):
            assets = [dict(self.assets[0], **change), *self.assets[1:]]
            self.api.side_effect = [[[self.draft]], dict(self.staged, assets=assets)]
            with self.subTest(change=change), self.assertRaises(ValueError):
                ci.promote("publish", self.version, 4, "notes")
        self.assertTrue(all(c.kwargs.get("method", "GET") == "GET" for c in self.api.call_args_list))


if __name__ == "__main__":
    unittest.main()
