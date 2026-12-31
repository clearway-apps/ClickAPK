"""Offline tests. All GitHub, Git and upload calls are mocked."""

import hashlib
import os
import plistlib
import tempfile
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path
from unittest.mock import patch

import release_ci as ci
import rehearse_macos as local


class ProductTests(unittest.TestCase):
    def test_quick_look_language_access(self):
        mac = local.ROOT / ci.RESOURCES
        for filename in ci.PLISTS:
            info = plistlib.loads((mac / filename).read_bytes())
            self.assertEqual(info["CFBundleDevelopmentRegion"], "en")
            self.assertCountEqual(info["CFBundleLocalizations"], ["en", "zh-Hans"])

        sandbox = {"com.apple.security.app-sandbox": True}
        self.assertEqual(plistlib.loads((mac / "QuickLook.entitlements").read_bytes()), sandbox)
        self.assertEqual(plistlib.loads((mac / "Preview.entitlements").read_bytes()), {
            **sandbox,
            "com.apple.security.temporary-exception.shared-preference.read-only": [
                "com.clickapk.installer.language"
            ],
        })

    def test_desktop_product_names(self):
        mac = local.ROOT / ci.RESOURCES
        app = plistlib.loads((mac / "Info.plist").read_bytes())
        for key in ("CFBundleName", "CFBundleDisplayName", "CFBundleExecutable"):
            self.assertEqual(app[key], "ClickAPK")
        self.assertEqual(app["CFBundleIdentifier"], "com.clickapk.installer")
        for extension in ("Preview", "Thumbnail"):
            info = plistlib.loads((mac / f"{extension}Extension-Info.plist").read_bytes())
            self.assertEqual(info["CFBundleIdentifier"], f"com.clickapk.installer.{extension.lower()}")
            self.assertTrue(info["CFBundleDisplayName"].startswith("ClickAPK "))
        windows = local.ROOT / "windows"
        desktop = ET.parse(windows / "src/Desktop/Desktop.csproj")
        for field in ("Product", "AssemblyName"):
            self.assertEqual(desktop.findtext(f".//{field}"), "ClickAPK")
        self.assertTrue((windows / "ClickAPK.sln").is_file())
        self.assertTrue((windows / "packaging/ClickAPK.nsi").is_file())
        self.assertTrue((windows / "assets/ClickAPK.ico").is_file())

    def test_official_release_channel(self):
        self.assertEqual(ci.REPO, "clearway-apps/ClickAPK")
        for filename in ("macos/Sources/ClickAPKCore/Services/AppUpdate.swift",
                         ".github/workflows/release.yml", "README.md", "README_zh_CN.md"):
            self.assertIn(ci.REPO, (local.ROOT / filename).read_text(encoding="utf-8"), filename)
        self.assertEqual(ci.images("1.2.3"), ["ClickAPK-1.2.3-macos-arm64.dmg",
                                              "ClickAPK-1.2.3-macos-x86_64.dmg"])


class ReleaseTests(unittest.TestCase):
    version = "1.1.0"
    sha = "a" * 40

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.addCleanup(os.chdir, os.getcwd())
        os.chdir(tmp.name)
        self.api = self.mock(ci, "api")
        self.git = self.mock(ci, "git")
        self.upload = self.mock(ci.subprocess, "run")
        self.output = self.mock(ci.subprocess, "check_output")
        ci.DIR.mkdir(parents=True)
        for name in ci.packages(self.version):
            (ci.DIR / name).write_bytes(name.encode())
        self.hashes = ci.candidate(self.version, assemble=True)
        self.assets = [dict(name=n, state="uploaded", size=(ci.DIR / n).stat().st_size,
                            digest="sha256:" + h) for n, h in self.hashes.items()]
        self.draft = dict(id=9, tag_name="v1.1.0", draft=True, assets=[], name="ClickAPK 1.1.0",
                          body=ci.release_notes(self.version, "notes"), prerelease=False)
        self.public = dict(self.draft, draft=False, prerelease=False, assets=self.assets, html_url="release")
        self.checksum = self.hashes[ci.SUMS]

    def mock(self, target, attribute):
        mock = patch.object(target, attribute)
        self.addCleanup(mock.stop)
        return mock.start()

    def test_release_fits_updater_limits(self):
        with patch.object(ci, "MAX_PACKAGE_BYTES", 8), self.assertRaisesRegex(ValueError, "updater"):
            ci.candidate(self.version)
        with patch.object(ci, "MAX_SUMS_BYTES", 8), self.assertRaisesRegex(ValueError, "updater"):
            ci.candidate(self.version)
        (ci.DIR / ci.SUMS).unlink()
        with patch.object(ci, "MAX_SUMS_BYTES", 8), self.assertRaisesRegex(ValueError, "updater"):
            ci.candidate(self.version, assemble=True)
        self.assertFalse((ci.DIR / ci.SUMS).exists())

    def test_metadata(self):
        Path("macos/Resources").mkdir(parents=True)
        for name in ci.PLISTS:
            path = Path("macos/Resources") / name
            path.write_bytes(plistlib.dumps(dict(CFBundleVersion="3", CFBundleShortVersionString="1.1.1")))
        changelog = Path("CHANGELOG.md")
        for header in ("## [1.1.1]", "## [1.1.1] - 2026-05-01"):
            changelog.write_text(f"## [Unreleased]\n{header}\nFixes\n## [1.0.0]\nEarlier")
            self.assertEqual(ci.metadata(), ("1.1.1", 3, "Fixes"))
        for text in ("## [1.1.2]\nFixes", "## [1.1.1]\n", "## [1.1.1]\nFixes\n## [1.1.1]\nOld"):
            changelog.write_text(text)
            with self.assertRaises(ValueError):
                ci.metadata()
        changelog.write_text("## [1.1.1]\nFixes")
        path.write_bytes(plistlib.dumps(dict(CFBundleVersion="4", CFBundleShortVersionString="1.1.1")))
        with self.assertRaises(ValueError):
            ci.metadata()

    def test_initial_release_exceeds_pre_github_distribution(self):
        ci.RESOURCES.mkdir(parents=True)
        for version, build in (("1.1.0", "2"), ("1.1.0", "3"), ("1.1.1", "2"), ("1.0.9", "4")):
            with self.subTest(version=version, build=build):
                for name in ci.PLISTS:
                    (ci.RESOURCES / name).write_bytes(plistlib.dumps(
                        dict(CFBundleVersion=build, CFBundleShortVersionString=version)))
                Path("CHANGELOG.md").write_text(f"## [{version}]\nFirst public build")
                for allow in (False, True):
                    with self.assertRaisesRegex(ValueError, "must exceed"):
                        ci.metadata(allow_unreleased=allow)
                Path("CHANGELOG.md").write_text("## [Unreleased]\nLocal build")
                self.assertEqual(ci.metadata(allow_unreleased=True), (version, int(build), None))
        self.api.assert_not_called()
        self.upload.assert_not_called()

    def test_unreleased_is_rehearsal_only(self):
        Path("macos/Resources").mkdir(parents=True)
        for name in ci.PLISTS:
            (Path("macos/Resources") / name).write_bytes(plistlib.dumps(
                dict(CFBundleVersion="3", CFBundleShortVersionString=self.version)))
        changelog = Path("CHANGELOG.md")
        changelog.write_text("## [Unreleased]\nPreview only\n## [1.0.0]\nOld")
        self.assertEqual(ci.metadata(allow_unreleased=True), (self.version, 3, None))
        with self.assertRaises(ValueError):
            ci.metadata()
        with patch.dict(os.environ, GITHUB_SHA=self.sha, GITHUB_RUN_ID="24",
                        CANDIDATE_URL="link", GITHUB_STEP_SUMMARY="out"):
            ci.summary(self.version, None)
            self.assertNotIn("git tag", Path("out").read_text())
            self.assertNotIn("git push", Path("out").read_text())
            ci.summary(self.version, "Reviewed")
            self.assertIn(f"git tag -a v{self.version} {self.sha}", Path("out").read_text())

    def test_incomplete_or_modified_bundle(self):
        self.assertEqual(ci.candidate(self.version), self.hashes)
        path = ci.DIR / ci.images(self.version)[1]
        path.write_bytes(b"replacement")
        with self.assertRaises(ValueError):
            ci.candidate(self.version)
        path.unlink()
        with self.assertRaises(ValueError):
            ci.candidate(self.version)

    def test_assembly_needs_exactly_four_packages(self):
        manifest = ci.DIR / ci.SUMS
        manifest.unlink()
        for name in ci.packages(self.version):
            image = ci.DIR / name
            original = image.read_bytes()
            image.unlink()
            for contents in (None, b""):
                if contents is not None:
                    image.write_bytes(contents)
                with self.assertRaises(ValueError):
                    ci.candidate(self.version, assemble=True)
                self.assertFalse(manifest.exists())
            image.write_bytes(original)
        extra = ci.DIR / "ClickAPK-Setup-x64.exe"
        extra.write_bytes(b"separate Windows release")
        with self.assertRaises(ValueError):
            ci.candidate(self.version, assemble=True)
        self.assertFalse(manifest.exists())
        extra.unlink()
        self.assertEqual(ci.candidate(self.version, assemble=True), self.hashes)
        self.api.assert_not_called()
        self.upload.assert_not_called()

    def test_source_review_rejects_private_files_without_showing_the_content(self):
        for name in ("adbkey", "backup.p12", "platform-tools.zip", "personal.apk", "personal.xapk",
                     "test.app/Contents/Resources/adb", "dist/notes.md", "windows/obj/cache.json"):
            path = Path(name)
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(b"sample")
            with self.assertRaises(ValueError):
                local.check_file(path)
        sample = Path("notes.md")
        for value in ("-----BEGIN " + "PRIVATE KEY-----", "ghp_" + "x" * 36,
                      "/Users/" + "sample/Desktop", "C:\\Users\\" + "sample\\Desktop"):
            sample.write_text(value)
            with self.assertRaises(ValueError) as error:
                local.check_file(sample)
            self.assertNotIn(value, str(error.exception))
        sample.write_text("Share the release notes.")
        local.check_file(sample)
        link = Path("link.md")
        link.symlink_to(sample)
        with self.assertRaises(ValueError):
            local.check_file(link)

    def test_offline_rehearsal_rejects_missing_or_corrupt_adb_before_building(self):
        Path("macos/scripts").mkdir(parents=True)
        Path("macos/scripts/adb.lock").write_text("ADB_VERSION=1.0.0\nADB_ARCHIVE_SHA256=" + "0" * 64)
        with patch.dict(os.environ, CLICKAPK_ADB_ARCHIVE="test.zip"):
            with self.assertRaisesRegex(ValueError, "Offline rehearsal"):
                local.rehearse([])
            Path("test.zip").write_bytes(b"broken")
            with self.assertRaisesRegex(ValueError, "SHA-256 mismatch"):
                local.rehearse([])
        self.upload.assert_not_called()
        self.api.assert_not_called()

    def test_only_annotated_tag_push(self):
        env = dict(GITHUB_ACTIONS="true", GITHUB_EVENT_NAME="push", GITHUB_REF="refs/tags/v1.1.0",
                   GITHUB_REPOSITORY=ci.REPO, GITHUB_SHA=self.sha)
        for change in (dict(GITHUB_EVENT_NAME="workflow_dispatch"), dict(GITHUB_REF="refs/tags/v1.1.1"),
                       dict(GITHUB_REPOSITORY="fork/ClickAPK")):
            with patch.dict(os.environ, {**env, **change}), self.assertRaises(ValueError):
                ci.source("v1.1.0")
        self.api.assert_not_called()
        with patch.dict(os.environ, env):
            self.git.side_effect = [self.sha, "tag-id", ""]
            self.api.side_effect = [
                {"object": dict(type="tag", sha="tag-id")},
                dict(tag="v1.1.0", object=dict(type="commit", sha=self.sha),
                     message=f"Rehearsal: 12\n\nSHA256SUMS: {self.checksum}\n"),
            ]
            self.assertEqual(ci.source("v1.1.0"), (self.sha, "12", self.checksum))
            self.git.assert_called_with("merge-base", "--is-ancestor", self.sha, "refs/remotes/origin/main")
        for bad in ("", "Rehearsal: 1\nSHA256SUMS: xx",
                    f"Rehearsal: 1\nRehearsal: 2\nSHA256SUMS: {self.checksum}"):
            with self.assertRaises(ValueError):
                ci.annotation(bad)

    def test_only_trusted_successful_rehearsals(self):
        run = dict(event="workflow_dispatch", path=ci.WORKFLOW, head_repository={"full_name": ci.REPO},
                   head_branch="main", head_sha=self.sha, status="completed", conclusion="success", run_attempt=2)
        for change in (dict(event="push"), dict(path="other"), dict(head_branch="other"),
                       dict(head_sha="other"), dict(conclusion="failure")):
            self.api.return_value = dict(run, **change)
            with self.assertRaises(ValueError):
                ci.rehearsal("12", self.sha)
        for item in ([], [dict(name="candidate-1", expired=False)], [dict(name="candidate-2", expired=True)],
                     [dict(name="candidate-2", expired=False)] * 2):
            self.api.side_effect = [run, {"artifacts": item}]
            with self.assertRaises(ValueError):
                ci.rehearsal("12", self.sha)
        self.api.side_effect = [run, {"artifacts": [dict(name="candidate-2", expired=False)]}]
        self.assertEqual(ci.rehearsal("12", self.sha), "candidate-2")

    def test_first_release_is_pinned_to_the_reviewed_build(self):
        args = (ci.ARM_ONLY, 3, self.sha, ci.ARM_RUN, ci.ARM_RELEASE_SUMS)
        self.git.side_effect = [ci.ARM_SOURCE, "README.md\nscripts/release_ci.py"]
        self.assertEqual(ci.build_commit(*args), ci.ARM_SOURCE)
        for build, run, checksum in [(4, ci.ARM_RUN, ci.ARM_RELEASE_SUMS),
                                     (3, "1", ci.ARM_RELEASE_SUMS), (3, ci.ARM_RUN, "0" * 64)]:
            with self.assertRaises(ValueError):
                ci.build_commit(ci.ARM_ONLY, build, self.sha, run, checksum)
        for parent, changed in [(self.sha, ""), (ci.ARM_SOURCE, "macos/Resources/Info.plist"),
                                (ci.ARM_SOURCE, ".github/workflows/release.yml")]:
            self.git.side_effect = [parent, changed]
            with self.assertRaises(ValueError):
                ci.build_commit(*args)
        self.assertEqual(ci.build_commit("1.2.1", 4, self.sha, "99", "other"), self.sha)

    def test_arm64_only_upload_preserves_original_candidate(self):
        version = ci.ARM_ONLY
        arm, intel = ci.images(version)
        self.assertEqual(ci.release_files(version), [arm])
        self.assertNotIn(intel, ci.release_notes(version, "Highlights"))
        for name in self.hashes:
            (ci.DIR / name).unlink()
        for name in (arm, intel):
            (ci.DIR / name).write_bytes(name.encode())
        full = ci.candidate(version, assemble=True)
        manifest = ci.checksums({arm: full[arm]})
        expected = hashlib.sha256(manifest).hexdigest()
        self.mock(ci, "source").return_value = self.sha, ci.ARM_RUN, expected
        check = self.mock(ci, "rehearsal")
        self.git.side_effect = [ci.ARM_SOURCE, "README.md"] * 2
        assets = [dict(name=n, digest="sha256:" + h, size=size, state="uploaded")
                  for n, h, size in [(arm, full[arm], len(arm)), (ci.SUMS, expected, len(manifest))]]
        draft = dict(self.draft, tag_name=f"v{version}", name=f"ClickAPK {version}",
                     body=ci.release_notes(version, "notes"))
        public = dict(draft, draft=False, assets=assets, html_url="release")
        self.api.side_effect = [[[]], draft, dict(draft, assets=assets), public, public, [[public]]]

        def verify_upload(args, check):
            files = [Path(arg) for arg in args if arg.endswith((".dmg", ci.SUMS))]
            self.assertEqual({p.name: p.read_bytes() for p in files}, {arm: arm.encode(), ci.SUMS: manifest})

        self.upload.side_effect = verify_upload
        with patch.object(ci, "ARM_CANDIDATE_SUMS", full[ci.SUMS]), patch.object(ci, "ARM_RELEASE_SUMS", expected):
            ci.promote("publish", version, 3, "notes")
            ci.promote("publish", version, 3, "notes")
        check.assert_called_once_with(ci.ARM_RUN, ci.ARM_SOURCE)
        self.upload.assert_called_once()
        self.assertEqual(ci.candidate(version), full)
        with self.assertRaises(ValueError):
            ci.remote_files({"assets": [dict(assets[0], name=intel)]}, version, expected, complete=False)

    def test_previous_build_handles_both_tag_layouts(self):
        path = "macos/Resources/Info.plist"
        self.output.return_value = plistlib.dumps(dict(CFBundleVersion="3"))
        for listed, source in ((path, path), ("", "Resources/Info.plist")):
            self.git.return_value = listed
            self.assertEqual(ci.previous_build("1.1.0"), 3)
            self.git.assert_called_with("ls-tree", "--name-only", "refs/tags/v1.1.0", "--", path)
            self.output.assert_called_with(["git", "show", f"refs/tags/v1.1.0:{source}"])

    def test_replay_and_stale_versions(self):
        self.api.return_value = [[self.public]]
        self.assertEqual(ci.current("1.1.0", 3, self.checksum), self.public)
        with self.assertRaises(ValueError):
            ci.current("1.1.0", 3, "b" * 64)
        with self.assertRaises(ValueError):
            ci.current("1.0.9", 4, self.checksum)
        self.output.return_value = plistlib.dumps(dict(CFBundleVersion="3"))
        with self.assertRaises(ValueError):
            ci.current("1.2.0", 3, self.checksum)
        self.assertIsNone(ci.current("1.2.0", 4, self.checksum))
        self.upload.assert_not_called()

    def test_review_digest_must_match_before_first_draft(self):
        source = self.mock(ci, "source")
        source.return_value = (self.sha, "12", "0" * 64)
        self.mock(ci, "rehearsal").return_value = "candidate-1"
        self.api.return_value = [[]]
        with self.assertRaises(ValueError):
            ci.promote("publish", self.version, 3, "notes")
        self.api.assert_called_once_with("releases?per_page=100", paginate=True)
        self.upload.assert_not_called()

    def test_first_publication_starts_as_a_draft(self):
        self.api.side_effect = [self.draft, dict(self.draft, assets=self.assets), self.public, self.public]
        ci.publish(self.version, "notes", None, self.hashes)
        self.assertEqual(self.api.call_args_list[0].kwargs["method"], "POST")
        self.assertTrue(self.api.call_args_list[0].kwargs["data"]["draft"])
        self.assertEqual(self.api.call_args_list[1].args, ("releases/9",))
        self.assertEqual(self.api.call_args_list[2].kwargs["method"], "PATCH")
        for name in self.hashes:
            self.assertIn(str(ci.DIR / name), self.upload.call_args.args[0])

    def test_no_publication_on_remote_mismatch(self):
        for change in (dict(state="starter"), dict(digest="sha256:" + "0" * 64), dict(size=1)):
            assets = [dict(self.assets[0], **change), *self.assets[1:]]
            self.api.return_value = dict(self.draft, assets=assets)
            with self.assertRaises(ValueError):
                ci.publish(self.version, "notes", self.draft, self.hashes)
        self.assertTrue(all("method" not in c.kwargs for c in self.api.call_args_list))

    def test_conflicting_draft_is_not_promoted(self):
        for change in (dict(prerelease=True), dict(name="Another draft"), dict(body="Other notes")):
            with self.assertRaises(ValueError):
                ci.publish(self.version, "notes", dict(self.draft, **change), self.hashes)
        self.api.assert_not_called()
        self.upload.assert_not_called()

    def test_notes_identify_exact_downloads_and_sources(self):
        notes = ci.release_notes(self.version, "Highlights")
        self.assertTrue(notes.startswith("Highlights"))
        for item in [*ci.images(self.version), "not notarized", "tree/v1.1.0/macos", "tree/v1.1.0/windows", ci.SUMS]:
            self.assertIn(item, notes)
        self.assertIn("blob/v1.1.0/README_zh_CN.md#下载", notes)

    def test_latest_mismatch_does_not_republish_on_retry(self):
        self.api.side_effect = [dict(self.draft, assets=self.assets), self.public, {"id": 8}]
        with self.assertRaisesRegex(ValueError, "Latest"):
            ci.publish(self.version, "notes", self.draft, self.hashes)
        self.api.reset_mock()
        self.upload.reset_mock()
        self.mock(ci, "source").return_value = (self.sha, "12", self.checksum)
        self.api.side_effect = [[[self.public]]]
        ci.promote("publish", self.version, 3, "notes")
        self.api.assert_called_once_with("releases?per_page=100", paginate=True)
        self.upload.assert_not_called()

    def test_resume_only_missing_assets_then_publish(self):
        self.api.side_effect = [dict(self.draft, assets=self.assets), self.public, self.public]
        partial = dict(self.draft, assets=self.assets[:1])
        ci.publish(self.version, "notes", partial, self.hashes)
        args = self.upload.call_args.args[0]
        self.assertNotIn(str(ci.DIR / ci.images(self.version)[0]), args)
        self.assertIn(str(ci.DIR / ci.SUMS), args)
        self.assertNotIn("--clobber", args)
        self.assertEqual([c.kwargs.get("method") for c in self.api.call_args_list], [None, "PATCH", None])
        self.assertEqual(self.api.call_args_list[1].kwargs["data"], dict(
            draft=False, prerelease=False, make_latest="true", body=self.draft["body"]))


if __name__ == "__main__":
    unittest.main()
