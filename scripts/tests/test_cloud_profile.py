import datetime
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]


class CloudProfileTests(unittest.TestCase):
    def prepare(self, grant, mode="preview", services=None):
        template = ROOT / "apps/macos/iCloud.entitlements"
        entitlements = plistlib.loads(template.read_bytes())
        entitlements.update({
            "com.apple.application-identifier": "FIXTURETEAM.org.popomore.folio.preview",
            "com.apple.developer.icloud-container-environment": grant,
        })
        if services is not None:
            entitlements["com.apple.developer.icloud-services"] = services
        profile = {
            "TeamIdentifier": ["FIXTURETEAM"],
            "ApplicationIdentifierPrefix": ["FIXTURETEAM"],
            "ExpirationDate": datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None) + datetime.timedelta(days=1),
            "Entitlements": entitlements,
        }
        script = (ROOT / "scripts/build-macos").read_text().split("<<'CLOUD'\n", 1)[1].split("\nCLOUD", 1)[0]
        with tempfile.TemporaryDirectory(prefix="folio-profile-") as temp:
            base = Path(temp)
            source, output, info = [base / name for name in ("profile.plist", "entitlements.plist", "Info.plist")]
            source.write_bytes(plistlib.dumps(profile))
            environment = subprocess.check_output(
                ["scripts/icloud-environment", "macos:" + mode], cwd=ROOT, text=True,
                env={"PATH": os.environ["PATH"]}).strip()
            info.write_bytes(plistlib.dumps({"FolioCloudEnvironment": environment}))
            run = subprocess.run([sys.executable, "-", str(source), str(template), str(output),
                                  "org.popomore.folio.preview", "Apple Development: Fixture (FIXTURETEAM)", str(info)],
                                 input=script, text=True, capture_output=True)
            return run.returncode, run.stderr, (plistlib.loads(output.read_bytes()) if output.exists() else None), plistlib.loads(info.read_bytes())

    def assert_environment(self, grant, expected, **kwargs):
        code, error, entitlements, info = self.prepare(grant, **kwargs)
        self.assertEqual(code, 0, error)
        self.assertEqual(entitlements["com.apple.developer.icloud-container-environment"], expected)
        self.assertEqual(info["FolioCloudEnvironment"], expected)

    def test_only_local_debug_uses_development(self):
        for mode in ("preview", "preview-release", "release", "qa", "testflight"):
            expected = "Development" if mode == "preview" else "Production"
            other = "Production" if mode == "preview" else "Development"
            for grant in (expected, [expected], [other, expected]):
                with self.subTest(mode=mode, grant=grant):
                    self.assert_environment(grant, expected, mode=mode)
            for grant in (other, [other]):
                code, error, entitlements, _ = self.prepare(grant, mode=mode)
                self.assertNotEqual(code, 0)
                self.assertIn("does not grant " + expected, error)
                self.assertIsNone(entitlements)

    def test_distribution_cannot_fall_back_to_ad_hoc_or_development(self):
        for mode in ("preview-release", "release"):
            feed = ("download/v1.1.0.123-abcdef0" if mode == "preview-release" else "latest/download")
            env = {"PATH": os.environ["PATH"], "FOLIO_VERSION": "1.1.0",
                   "FOLIO_APPLE_SIGNING_IDENTITY": "Developer ID Application: Fixture (FIXTURETEAM)",
                   "FOLIO_UPDATE_FEED": f"https://github.com/example/app/releases/{feed}/appcast.xml"}
            for override, message in [({}, "Production iCloud profile"),
                                      ({"FOLIO_ICLOUD_ENVIRONMENT": "Development"}, "requires Production")]:
                result = subprocess.run(["bash", "scripts/build-macos", mode], cwd=ROOT,
                                        env={**env, **override}, capture_output=True, text=True)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn(message, result.stderr)

    def test_ios_rejects_mismatched_environment(self):
        for configuration, wrong in [("Debug", "Production"), ("Release", "Development")]:
            env = {"PATH": os.environ["PATH"], "HOME": str(Path.home()),
                   "CONFIGURATION": configuration, "PLATFORM_NAME": "iphoneos",
                   "FOLIO_ICLOUD_ENVIRONMENT": wrong}
            result = subprocess.run(["bash", "scripts/prepare-ios"], cwd=ROOT, env=env, capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("CloudKit requires", result.stderr)

    def test_invalid_environment_grant_is_rejected(self):
        for grant in ([], ["Other"], ["Development", "Other"]):
            code, _, _, _ = self.prepare(grant)
            self.assertNotEqual(code, 0)

    def test_wildcard_services_preserve_the_requested_entitlements(self):
        for services in ("*", ["*"]):
            code, error, entitlements, _ = self.prepare("Development", services=services)
            self.assertEqual(code, 0, error)
            self.assertEqual(set(entitlements["com.apple.developer.icloud-services"]), {"CloudKit", "CloudDocuments"})
        code, _, _, _ = self.prepare("Development", services=["CloudDocuments"])
        self.assertNotEqual(code, 0)


if __name__ == "__main__":
    unittest.main()
