"""Exercise the Windows release path offline using temporary artifacts."""

import os
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import release_ci as ci
import windows_release as win


class WindowsReleaseTests(unittest.TestCase):
    version = "1.0.0"
    tag = "v1.0.0-windows"
    sha = "a" * 40
    setup = "ClickAPK-1.0.0-windows-x64-setup.exe"
    portable = "ClickAPK-1.0.0-windows-x64-portable.zip"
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
        win.DIST.mkdir(parents=True)
        lines = []
        for name in ("ClickAPK-Portable-x64.zip", "ClickAPK-Setup-x64.exe", self.kit):
            path = win.DIST / name
            path.write_bytes(name.encode())
            lines.append(f"{ci.digest(path)}  {name}\r\n")
        (win.DIST / "SHA256SUMS.txt").write_bytes("".join(lines).encode())

    def prepare(self):
        hashes = win.assemble(self.version)
        self.source.return_value = self.sha, "12", hashes[win.SUMS]
        self.assets = [dict(name=n, state="uploaded", size=(win.DIR / n).stat().st_size,
                            digest="sha256:" + h) for n, h in hashes.items()]
        self.draft = dict(id=9, tag_name=self.tag, draft=True, assets=[], prerelease=True,
                          name="ClickAPK 1.0.0 for Windows (x64)", body=win.release_notes(self.version, "notes"))
        self.staged = dict(self.draft, assets=self.assets)
        self.public = dict(self.staged, draft=False, html_url="release")

    def test_tag_tracks_windows_project_and_changelog(self):
        project = Path("windows/src/Desktop/Desktop.csproj")
        project.parent.mkdir(parents=True)
        project.write_text("<Project><PropertyGroup><Version>1.0.0</Version></PropertyGroup></Project>")
        notes = Path("windows/CHANGELOG.md")
        notes.write_text("## [1.0.0]\nWindows notes")
        version, changes = win.metadata()
        self.assertEqual((win.tag(version), changes), (self.tag, "Windows notes"))
        notes.write_text("## [1.0.1]\nNext")
        with self.assertRaises(ValueError):
            win.metadata()

    def test_summary_binds_the_unsigned_candidate_to_the_reviewed_tag(self):
        hashes = win.assemble(self.version)
        with patch.dict(os.environ, GITHUB_RUN_ID="12", GITHUB_SHA=self.sha,
                        CANDIDATE_URL="link", GITHUB_STEP_SUMMARY="summary"):
            win.summary(self.version)
        text = Path("summary").read_text(encoding="utf-8")
        self.assertIn("unsigned", text.lower())
        self.assertIn(f"git tag -a {self.tag} {self.sha} -m 'Rehearsal: 12' "
                      f"-m 'SHA256SUMS: {hashes[win.SUMS]}'", text)
        self.assertIn(f"git push origin refs/tags/{self.tag}", text)

    def test_release_notes_link_only_the_windows_downloads_and_warn_about_signing(self):
        notes = win.release_notes(self.version, "Windows changes")
        for name in (self.setup, self.portable, win.SUMS):
            self.assertIn(f"/releases/download/{self.tag}/{name}", notes)
        for phrase in ("Windows changes", "未签名", "Unsigned", "Get-FileHash"):
            self.assertIn(phrase, notes)
        for phrase in (self.kit, "releases/latest", ".dmg"):
            self.assertNotIn(phrase, notes)

    def test_only_relabel_verified_public_files(self):
        hashes = win.assemble(self.version)
        self.assertEqual(set(hashes), {self.setup, self.portable, "SHA256SUMS.txt"})
        self.assertEqual({p.name for p in win.DIR.iterdir()}, set(hashes))
        self.assertEqual((win.DIR / self.setup).read_bytes(), b"ClickAPK-Setup-x64.exe")
        self.assertEqual((win.DIR / self.portable).read_bytes(), b"ClickAPK-Portable-x64.zip")
        manifest = ci.checksums({name: ci.digest(win.DIR / name) for name in (self.setup, self.portable)})
        self.assertEqual((win.DIR / win.SUMS).read_bytes(), manifest)
        self.assertEqual(win.candidate(self.version), hashes)
        extra = win.DIR / self.kit
        extra.write_bytes(b"internal")
        with self.assertRaises(ValueError):
            win.candidate(self.version)
        extra.unlink()
        (win.DIR / self.setup).write_bytes(b"replacement")
        with self.assertRaises(ValueError):
            win.candidate(self.version)

    def test_corrupt_local_package(self):
        (win.DIST / "ClickAPK-Portable-x64.zip").write_bytes(b"replacement")
        with self.assertRaises(ValueError):
            win.assemble(self.version)

    def test_plan_is_read_only_and_uses_windows_rehearsal(self):
        self.source.return_value = self.sha, "12", "b" * 64
        self.api.return_value = [[dict(tag_name="v1.2.0", draft=False, prerelease=False)]]
        with patch.dict(os.environ, GITHUB_OUTPUT="output"):
            win.promote("plan", self.version, "notes")
        self.source.assert_called_once_with(self.tag)
        self.rehearsal.assert_called_once_with("12", self.sha, workflow=".github/workflows/windows-release.yml")
        self.assertIn("candidate=candidate-2", Path("output").read_text())
        self.api.assert_called_once_with("releases?per_page=100", paginate=True)
        self.upload.assert_not_called()

    def test_unreviewed_hash_never_creates_a_draft(self):
        self.prepare()
        self.source.return_value = self.sha, "12", "0" * 64
        self.api.return_value = [[]]
        with self.assertRaises(ValueError):
            win.promote("publish", self.version, "notes")
        self.api.assert_called_once_with("releases?per_page=100", paginate=True)
        self.upload.assert_not_called()

    def test_reject_older_windows_version(self):
        self.api.return_value = [[dict(tag_name="v1.0.1-windows", draft=False, prerelease=True)]]
        with self.assertRaises(ValueError):
            win.current(self.version, "0" * 64)

    def test_publish_as_prerelease_and_replay_without_touching_latest(self):
        self.prepare()
        self.api.side_effect = [[[]], self.draft, self.staged, self.public, [[self.public]]]
        win.promote("publish", self.version, "notes")
        win.promote("publish", self.version, "notes")
        calls = self.api.call_args_list
        self.assertEqual([c.args[0] for c in calls], ["releases?per_page=100", "releases",
                                                      "releases/9", "releases/9", "releases?per_page=100"])
        self.assertEqual(calls[1].kwargs["method"], "POST")
        draft = calls[1].kwargs["data"]
        for key in ("draft", "prerelease", "tag_name", "name", "body"):
            self.assertEqual(draft[key], self.draft[key])
        self.assertEqual(calls[3].kwargs["method"], "PATCH")
        public = calls[3].kwargs["data"]
        self.assertFalse(public["draft"])
        self.assertTrue(public["prerelease"])
        self.assertEqual(public["make_latest"], "false")
        self.upload.assert_called_once()
        args = self.upload.call_args.args[0]
        self.assertEqual(args[:4], ["gh", "release", "upload", self.tag])
        self.assertCountEqual(args[4:], [str(win.DIR / n) for n in (self.setup, self.portable, win.SUMS)]
                              + ["--repo", ci.REPO])
        self.rehearsal.assert_called_once()

    def test_only_resume_a_matching_draft(self):
        self.prepare()
        for change in (dict(prerelease=False), dict(body="changed"),
                       dict(assets=[dict(self.assets[0], name=self.kit)]),
                       dict(assets=[dict(self.assets[0], digest="sha256:" + "0" * 64)])):
            self.api.side_effect = [[[dict(self.draft, **change)]]]
            with self.subTest(change=change), self.assertRaises(ValueError):
                win.promote("publish", self.version, "notes")
        self.upload.assert_not_called()
        partial = dict(self.draft, assets=self.assets[:1])
        self.api.side_effect = [[[partial]], self.staged, self.public]
        win.promote("publish", self.version, "notes")
        args = self.upload.call_args.args[0]
        self.assertNotIn(str(win.DIR / self.assets[0]["name"]), args)
        self.assertNotIn("--clobber", args)
        for asset in self.assets[1:]:
            self.assertIn(str(win.DIR / asset["name"]), args)

    def test_remote_mismatch_never_publishes(self):
        self.prepare()
        for change in (dict(state="starter"), dict(digest="sha256:" + "0" * 64), dict(size=1)):
            assets = [dict(self.assets[0], **change), *self.assets[1:]]
            self.api.side_effect = [[[self.draft]], dict(self.staged, assets=assets)]
            with self.subTest(change=change), self.assertRaises(ValueError):
                win.promote("publish", self.version, "notes")
        self.assertTrue(all(c.kwargs.get("method", "GET") == "GET" for c in self.api.call_args_list))


if __name__ == "__main__":
    unittest.main()
