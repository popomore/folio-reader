"""Prepare a Release archive for Xcode distribution without a registered device."""
import plistlib
import subprocess
from pathlib import Path

TEAM = "7Y9NJ45G78"
BUNDLE = "org.popomore.folio.ios.dev"
CONTAINER = "iCloud.org.popomore.folio"


def products(root):
    return [(root / "PlugIns/FolioShare.appex", BUNDLE + ".share", "ShareExtension/FolioShare.entitlements"),
            (root, BUNDLE, "Folio.entitlements")]


def check_info(path, bundle, version, build):
    info = plistlib.loads((path / "Info.plist").read_bytes())
    values = {"CFBundleIdentifier": bundle, "CFBundleVersion": build, "CFBundleShortVersionString": version}
    if bundle == BUNDLE:
        values.update(FolioCloudEnvironment="Production", ITSAppUsesNonExemptEncryption=False)
    for key, value in values.items():
        if info.get(key) != value:
            raise ValueError(f"Invalid {key} in {bundle}")


def prepare(archive, version, build):
    root = archive / "Products/Applications/Folio.app"
    for path, bundle, template in products(root):
        check_info(path, bundle, version, build)
        ent = plistlib.loads((Path("apps/ios") / template).read_bytes().replace(
            b"$(FOLIO_ICLOUD_ENVIRONMENT)", b"Production"))
        identifier = TEAM + "." + bundle
        ent.update({"application-identifier": identifier, "com.apple.developer.team-identifier": TEAM,
                    "keychain-access-groups": [identifier]})
        file = archive.parent / (bundle + ".plist")
        file.write_bytes(plistlib.dumps(ent))
        subprocess.run(["codesign", "--force", "--sign", "-", "--entitlements", file,
                        "--generate-entitlement-der", path], check=True)
    options = dict(method="app-store-connect", destination="export", signingStyle="automatic",
                   teamID=TEAM, manageAppVersionAndBuildNumber=False, iCloudContainerEnvironment="Production",
                   testFlightInternalTestingOnly=True, uploadSymbols=True)
    (archive.parent / "ExportOptions.plist").write_bytes(plistlib.dumps(options))


def check_entitlements(ent, bundle):
    expected = {"application-identifier": TEAM + "." + bundle,
                "com.apple.developer.team-identifier": TEAM,
                "com.apple.security.application-groups": ["group." + BUNDLE],
                "get-task-allow": False, "beta-reports-active": True}
    if bundle == BUNDLE:
        expected.update({"com.apple.developer.icloud-container-environment": "Production",
                         "com.apple.developer.icloud-container-identifiers": [CONTAINER],
                         "com.apple.developer.ubiquity-container-identifiers": [CONTAINER]})
        if set(ent.get("com.apple.developer.icloud-services", [])) != {"CloudDocuments", "CloudKit"}:
            raise ValueError("Missing iCloud services")
    for key, value in expected.items():
        if ent.get(key) != value:
            raise ValueError(f"Invalid {key} in {bundle}")


def verify(ipa, version, build, directory):
    subprocess.run(["ditto", "-xk", ipa, directory], check=True)
    root = directory / "Payload/Folio.app"
    subprocess.run(["codesign", "--verify", "--deep", "--strict", root], check=True)
    if plistlib.loads((root / "Info.plist").read_bytes()).get("TFInternalTestingOnly") is not True:
        raise ValueError("Expected an internal-only TestFlight package")
    for path, bundle, _ in products(root):
        check_info(path, bundle, version, build)
        data = subprocess.check_output(["codesign", "-d", "--entitlements", ":-", path],
                                       stderr=subprocess.DEVNULL)
        check_entitlements(plistlib.loads(data), bundle)
