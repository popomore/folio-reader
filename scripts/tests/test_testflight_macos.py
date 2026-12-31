import hashlib
import os
import plistlib
import subprocess
import sys
import tempfile
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path
from unittest.mock import Mock, patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
import publish_testflight as delivery
import testflight_macos as mac
from testflight_scope import macos_relevant
from testflight_sign import BUNDLE, CONTAINER, TEAM


class MacTestFlightTests(unittest.TestCase):
    def test_only_shipped_mac_changes(self):
        for path in ("apps/macos/Sources/ReaderModel.swift", "apps/macos/QuickLook/Info.plist",
                     "apps/macos/TestFlight.entitlements", "apps/shared/CloudLibrary.swift", "renderer/build.mjs",
                     "scripts/testflight_macos.py", "crates/folio-core/src/workspace.rs",
                     "apps/macos/CLI/Installation.swift", "apps/macos/CLI/CommandLineTool.swift", "apps/macos/CLI/folio.zsh"):
            self.assertTrue(macos_relevant(path), path)
        for path in ("apps/ios/Info.plist", "apps/macos/TestFlightTests/WorkspaceAccessCheck.swift",
                     "scripts/tests/test_testflight.py", "docs/macos-updates.md"):
            self.assertFalse(macos_relevant(path), path)

    def test_candidate_uses_the_verified_mac_preview_and_linear_build_number(self):
        env = {"GITHUB_REPOSITORY": delivery.REPO, "GITHUB_EVENT_NAME": "push", "GITHUB_REF": "refs/heads/main",
               "GITHUB_SHA": "a" * 40, "FOLIO_TAG": "v2.3.4.1798509047-aaaaaaa", "ASC_PRIVATE_KEY": "fixture"}
        with patch.object(delivery, "git", side_effect=["a" * 40, "false", "52"]), \
                patch.object(subprocess, "run") as verify:
            self.assertEqual(delivery.candidate(env, macos=True), ("2.3.4", "52"))
            self.assertEqual(verify.call_args.args[0], ["node", "scripts/semantic-release/verify-preview.mjs"])
            self.assertNotIn("ASC_PRIVATE_KEY", verify.call_args.kwargs["env"])
        with patch.object(delivery, "git", side_effect=["a" * 40, "false", "52"]), \
                patch.object(subprocess, "run", side_effect=subprocess.CalledProcessError(1, "node")), \
                self.assertRaises(subprocess.CalledProcessError):
            delivery.candidate(env, macos=True)

    def test_same_number_on_both_platforms(self):
        for platform in ("MAC_OS", "IOS"):
            apple = delivery.Apple("key", "id", "issuer", macos=platform == "MAC_OS")
            release = {"platform": platform, "version": "1.1.0"}
            attrs = {"version": "52", "expired": False, "processingState": "VALID",
                     "buildAudienceType": "INTERNAL_ONLY"}
            relations = {"preReleaseVersion": {"data": {"id": "v"}}, "buildBetaDetail": {"data": {"id": "d"}},
                         "betaGroups": {"data": [{"id": "private"}]}}
            apple.request = Mock(return_value={
                "data": [{"id": "build", "attributes": attrs, "relationships": relations}],
                "included": [{"id": "v", "attributes": release},
                             {"id": "d", "attributes": {"internalBuildState": "IN_BETA_TESTING"}}]})
            self.assertEqual(apple.find("1.1.0", "52"), ("build", "IN_BETA_TESTING", ["private"]))
            self.assertEqual(apple.request.call_args.kwargs["filter[preReleaseVersion.platform]"], platform)
            attrs["buildAudienceType"] = "APP_STORE_ELIGIBLE"
            with self.assertRaisesRegex(ValueError, "internal-only"):
                apple.find("1.1.0", "52")
            release["platform"] = "IOS" if platform == "MAC_OS" else "MAC_OS"
            with self.assertRaisesRegex(ValueError, "different version or platform"):
                apple.find("1.1.0", "52")

    def test_mac_profiles_and_sandbox_are_bound_to_each_product(self):
        identity = hashlib.sha1(b"cert").hexdigest().upper()
        cloud = "com.apple.developer.icloud-container-environment"
        grants = {"com.apple.application-identifier": f"{TEAM}.{BUNDLE}",
                  "com.apple.developer.icloud-services": "*", cloud: ["Development", "Production"],
                  "com.apple.developer.icloud-container-identifiers": [CONTAINER],
                  "com.apple.developer.ubiquity-container-identifiers": [CONTAINER]}
        now = datetime.now(timezone.utc)
        profile = {"TeamIdentifier": [TEAM], "Platform": ["OSX"], "Entitlements": grants,
                   "ExpirationDate": now + timedelta(days=1), "DeveloperCertificates": [b"cert"]}
        ent = mac.entitlements(profile, BUNDLE, identity)
        self.assertTrue(ent["com.apple.security.app-sandbox"])
        self.assertTrue(ent["com.apple.security.files.user-selected.read-write"])
        self.assertTrue(ent["com.apple.security.files.bookmarks.app-scope"])
        self.assertEqual(ent[cloud], "Production")
        for bad in ({"TeamIdentifier": ["other"]}, {"Platform": ["iOS"]}, {"ExpirationDate": now},
                    {"ProvisionedDevices": ["mac"]}, {"ProvisionsAllDevices": True}, {"DeveloperCertificates": [b"wrong"]},
                    {"Entitlements": {**grants, cloud: "Development"}},
                    {"Entitlements": {**grants, "com.apple.security.get-task-allow": True}},
                    {"Entitlements": {**grants, "com.apple.developer.icloud-container-identifiers": ["other"]}}):
            with self.assertRaises(ValueError):
                mac.entitlements({**profile, **bad}, BUNDLE, identity)
        with self.assertRaises(ValueError):
            mac.entitlements(profile, mac.QUICKLOOK, identity)
        profile["Entitlements"] = {"com.apple.application-identifier": f"{TEAM}.{mac.QUICKLOOK}"}
        ext = mac.entitlements(profile, mac.QUICKLOOK, identity)
        self.assertTrue(ext["com.apple.security.files.user-selected.read-only"])
        self.assertNotIn("com.apple.security.files.user-selected.read-write", ext)
        self.assertNotIn(cloud, ext)

    def test_mac_metadata_excludes_other_channels(self):
        info = {"CFBundleIdentifier": BUNDLE, "CFBundleVersion": "52", "CFBundleShortVersionString": "1.1.0",
                "CFBundleSupportedPlatforms": ["MacOSX"], "DTPlatformName": "macosx", "TFInternalTestingOnly": True,
                "FolioCloudEnvironment": "Production", "ITSAppUsesNonExemptEncryption": False,
                "FolioPreviewScheme": "folio-reader-testflight"}
        with tempfile.TemporaryDirectory() as temp:
            app = Path(temp)
            contents = app / "Contents"
            contents.mkdir()
            for change in ({"SUFeedURL": "https://example.com"}, {"TFInternalTestingOnly": False},
                           {"CFBundleIdentifier": "org.popomore.folio.preview"}, {"CFBundleVersion": "51"}):
                (contents / "Info.plist").write_bytes(plistlib.dumps({**info, **change}))
                with self.assertRaises(ValueError):
                    mac.check_info(app, BUNDLE, "1.1.0", "52")
            (contents / "Info.plist").write_bytes(plistlib.dumps(info))
            with self.assertRaises(ValueError):
                mac.check_info(app, BUNDLE, "1.1.0", "52")
            launcher = contents / "Resources/folio"
            launcher.parent.mkdir()
            launcher.write_bytes((ROOT / "apps/macos/CLI/folio.zsh").read_bytes())
            launcher.chmod(0o755)
            mac.check_info(app, BUNDLE, "1.1.0", "52")
            (contents / "Frameworks/Sparkle.framework").mkdir(parents=True)
            with self.assertRaises(ValueError):
                mac.check_info(app, BUNDLE, "1.1.0", "52")

    def test_mac_installer_verified_before_upload_and_reused_on_retry(self):
        apple = delivery.Apple("key", "id", "issuer", macos=True)
        apple.group = Mock(return_value="private")
        existing = ("build", "IN_BETA_TESTING", ["private"])
        apple.find = Mock(side_effect=[None, None, existing, existing, existing])
        with tempfile.TemporaryDirectory() as temp, patch.object(mac, "verify") as verify, \
                patch.object(subprocess, "run") as upload, patch.dict(os.environ, RUNNER_TEMP=temp,
                    GITHUB_SHA="a" * 40, GITHUB_STEP_SUMMARY=temp + "/summary"):
            for _ in range(2):
                delivery.run("deliver", apple, "1.1.0", "52", Path(temp))
            package = Path(temp) / "Export/Folio.pkg"
            verify.assert_called_once_with(package, "1.1.0", "52", Path(temp) / "inspection")
            upload.assert_called_once_with(["xcrun", "altool", "--upload-package", package, *apple.auth], check=True)
            self.assertIn("/testflight/macos/build", Path(temp, "summary").read_text())
            verify.side_effect = ValueError("Wrong signing identity")
            with self.assertRaises(ValueError):
                delivery.upload(apple, package, "1.1.0", "52", Path(temp))
            upload.assert_called_once()
