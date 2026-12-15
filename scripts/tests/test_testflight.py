import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
import publish_testflight as delivery
from testflight_scope import relevant
from testflight_sign import BUNDLE, CONTAINER, TEAM, check_entitlements


class TestFlightTests(unittest.TestCase):
    def test_scope(self):
        for path in ["apps/ios/Info.plist", "apps/ios/ShareExtension/Info.plist",
                     "apps/shared/CloudModels.swift", "renderer/src/reader.ts", "crates/core/lib.rs"]:
            self.assertTrue(relevant(path))
        for path in ["docs/ios.md", "apps/ios/Tests/T.swift", "apps/ios/UITests/T.swift",
                     "apps/macos/Sources/Settings.swift", "site/index.html"]:
            self.assertFalse(relevant(path))

    def test_version_settings_are_shared(self):
        project = (ROOT / "apps/ios/Folio.xcodeproj/project.pbxproj").read_text()
        self.assertEqual(project.count('"MARKETING_VERSION" = "1.1.0";'), 2)
        for path in ["Info.plist", "ShareExtension/Info.plist"]:
            info = (ROOT / "apps/ios" / path).read_text()
            self.assertIn("$(MARKETING_VERSION)", info)
            self.assertIn("$(CURRENT_PROJECT_VERSION)", info)

    def test_rejects_non_main_source(self):
        env = dict(GITHUB_REPOSITORY=delivery.REPO, GITHUB_EVENT_NAME="push",
                   GITHUB_REF="refs/heads/main", GITHUB_SHA="a" * 40)
        for bad in [dict(GITHUB_EVENT_NAME="pull_request"), dict(GITHUB_EVENT_NAME="workflow_dispatch"),
                    dict(GITHUB_REF="refs/heads/other"), dict(GITHUB_REPOSITORY="other/folio")]:
            with self.assertRaises(ValueError):
                delivery.candidate({**env, **bad})
        with patch.object(delivery, "git", return_value="b" * 40), self.assertRaises(ValueError):
            delivery.candidate(env)

    def test_rejects_development_entitlements(self):
        ent = {"application-identifier": TEAM + "." + BUNDLE,
               "com.apple.developer.team-identifier": TEAM, "get-task-allow": False,
               "com.apple.security.application-groups": ["group." + BUNDLE], "beta-reports-active": True,
               "com.apple.developer.icloud-container-identifiers": [CONTAINER],
               "com.apple.developer.ubiquity-container-identifiers": [CONTAINER],
               "com.apple.developer.icloud-services": ["CloudDocuments", "CloudKit"],
               "com.apple.developer.icloud-container-environment": "Production"}
        check_entitlements(ent, BUNDLE)
        ent["com.apple.developer.icloud-container-environment"] = "Development"
        with self.assertRaises(ValueError):
            check_entitlements(ent, BUNDLE)

    def test_waits_for_confirmed_internal_access_and_attaches_once(self):
        apple = Mock()
        ready = ("build", "READY_FOR_BETA_TESTING", [])
        apple.find.side_effect = [None, ("build", "PROCESSING", []), ready, ready,
                                  ("build", "IN_BETA_TESTING", ["group"])]
        identifier = delivery.wait_for_internal(apple, "1.1.0", "34", "group", sleep=Mock())
        self.assertEqual(identifier, "build")
        apple.request.assert_called_once_with("builds/build/relationships/betaGroups",
                                              data={"data": [{"type": "betaGroups", "id": "group"}]})

    def test_existing_build_is_not_reuploaded(self):
        apple = Mock()
        apple.group.return_value = "group"
        apple.find.return_value = ("build", "IN_BETA_TESTING", ["group"])
        with tempfile.TemporaryDirectory() as temp, patch.object(delivery, "upload") as upload, \
                patch.dict(os.environ, GITHUB_SHA="a" * 40, GITHUB_STEP_SUMMARY=temp + "/summary"):
            delivery.run("deliver", apple, "1.1.0", "34", Path(temp))
            upload.assert_not_called()
            apple.request.assert_not_called()

    def test_wrong_group_or_state_fails_closed(self):
        apple = delivery.Apple("key", "id", "issuer")
        apple.request = Mock(side_effect=[{"data": {"attributes": {"bundleId": BUNDLE}}},
                                           {"data": [{"id": "group", "attributes": {
                                               "name": "Internal", "isInternalGroup": False}}]}])
        with self.assertRaises(ValueError):
            apple.group()
        apple = Mock()
        apple.find.return_value = ("build", "MISSING_EXPORT_COMPLIANCE", [])
        with self.assertRaises(ValueError):
            delivery.wait_for_internal(apple, "1.1.0", "34", "group", attempts=1)
        apple.request.assert_not_called()

    def test_new_build_is_uploaded_once_before_polling(self):
        apple = Mock()
        apple.group.return_value = "group"
        apple.find.side_effect = [None, ("build", "IN_BETA_TESTING", ["group"])]
        with tempfile.TemporaryDirectory() as temp, patch.object(delivery, "upload") as upload, \
                patch.dict(os.environ, GITHUB_SHA="a" * 40, GITHUB_STEP_SUMMARY=temp + "/summary",
                           RUNNER_TEMP=temp):
            delivery.run("deliver", apple, "1.1.0", "35", Path(temp))
            upload.assert_called_once()
            self.assertIn("1.1.0 (35)", Path(temp, "summary").read_text())

    def test_delivery_rejects_wrong_version(self):
        apple = delivery.Apple("key", "id", "issuer")
        apple.request = Mock(return_value={
            "data": [{"id": "id", "attributes": {"version": "35", "expired": False,
                                                  "processingState": "VALID"},
                      "relationships": {"preReleaseVersion": {"data": {"id": "v"}}}}],
            "included": [{"id": "v", "attributes": {"version": "0.1.0", "platform": "IOS"}}]})
        with self.assertRaisesRegex(ValueError, "different version"):
            apple.find("1.1.0", "35")

    def test_profiles_are_bound_to_the_bundle_team_and_certificate(self):
        import hashlib
        from testflight_sign import profile_id
        identity = hashlib.sha1(b"cert").hexdigest().upper()
        profile = {"Entitlements": {"application-identifier": TEAM + "." + BUNDLE,
                                    "get-task-allow": False, "beta-reports-active": True},
                   "TeamIdentifier": [TEAM], "DeveloperCertificates": [b"cert"],
                   "UUID": "9B977705-8E54-450F-823F-9094F95587A0"}
        for identifier in (profile["UUID"], profile["UUID"].lower()):
            self.assertEqual(profile_id({**profile, "UUID": identifier}, BUNDLE, identity), identifier)
        with self.assertRaises(ValueError):
            profile_id(profile, BUNDLE + ".share", identity)
        for override in [{"DeveloperCertificates": [b"other"]}, {"TeamIdentifier": ["other"]},
                         {"ProvisionedDevices": ["device"]}, {"UUID": "../bad"}]:
            with self.assertRaises(ValueError):
                profile_id({**profile, **override}, BUNDLE, identity)

    @patch("publish_testflight.time.sleep")
    def test_apple_retries_reads_and_refreshes_unauthorized_tokens(self, sleep):
        apple = delivery.Apple("key", "id", "issuer")
        apple.refresh = 999
        apple._request = Mock(side_effect=[delivery.HTTPError("url", 401, "", {}, None),
                                           ConnectionResetError(), "ok"])
        self.assertEqual(apple.request("builds"), "ok")
        self.assertEqual(apple.refresh, 0)
        sleep.assert_called_once()
        apple._request = Mock(side_effect=ConnectionResetError())
        with self.assertRaises(ConnectionResetError):
            apple.request("group", data={"data": []})
        apple._request.assert_called_once()

    def test_only_uploads_verified_exports(self):
        with patch.object(delivery, "verify", side_effect=ValueError), patch.object(delivery.subprocess, "run") as run:
            with self.assertRaises(ValueError):
                delivery.upload(Mock(), Path("Folio.ipa"), "1.1.0", "37", Path("temp"))
            run.assert_not_called()

    @patch("publish_testflight.time.sleep")
    def test_renewal_after_a_transient_retry_is_bounded(self, sleep):
        apple = delivery.Apple("key", "id", "issuer")
        unavailable = delivery.HTTPError("url", 503, "", {}, None)
        unauthorized = delivery.HTTPError("url", 401, "", {}, None)
        apple._request = Mock(side_effect=[unavailable, unauthorized, "ok"])
        self.assertEqual(apple.request("builds"), "ok")
        sleep.assert_called_once()
        apple._request = Mock(side_effect=[unauthorized, unauthorized, "unexpected"])
        with self.assertRaises(delivery.HTTPError):
            apple.request("builds")
        self.assertEqual(apple._request.call_count, 2)
