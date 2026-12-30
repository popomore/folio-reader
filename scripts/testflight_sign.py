"""Prepare a Release archive for Xcode distribution without a registered device."""
import base64
import hashlib
import os
import plistlib
import re
import secrets
import shlex
import subprocess
import tempfile
import uuid
from contextlib import ExitStack, contextmanager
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


def prepare(archive, version, build, identity, profiles):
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
    options = {"method": "app-store-connect", "destination": "export", "signingStyle": "manual",
                   "signingCertificate": identity, "provisioningProfiles": profiles,
                   "teamID": TEAM, "manageAppVersionAndBuildNumber": False, "iCloudContainerEnvironment": "Production",
                   "testFlightInternalTestingOnly": True, "uploadSymbols": True}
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


def profile_id(profile, bundle, identity):
    ent = profile["Entitlements"]
    if (ent.get("application-identifier") != f"{TEAM}.{bundle}" or ent.get("get-task-allow") is not False
            or ent.get("beta-reports-active") is not True or profile.get("ProvisionedDevices")
            or profile.get("ProvisionsAllDevices") or profile["TeamIdentifier"] != [TEAM]):
        raise ValueError(f"Expected an App Store profile for {bundle}")
    if not any(hashlib.sha1(cert).hexdigest().upper() == identity for cert in profile["DeveloperCertificates"]):
        raise ValueError(f"Distribution certificate mismatch for {bundle}")
    # Xcode matches the UUID exactly, including the case used by Apple.
    identifier = profile["UUID"]
    if str(uuid.UUID(identifier)) != identifier.lower():
        raise ValueError("Expected a canonical profile UUID")
    return identifier


def security(*args):
    result = subprocess.run(["security", *args], check=False, capture_output=True)
    if result.returncode:
        # CalledProcessError would include the import password.
        raise RuntimeError(f"security {args[0]} failed with status {result.returncode}")
    return result.stdout


@contextmanager
def signing_keychain(certificates):
    with tempfile.TemporaryDirectory() as temp, ExitStack() as cleanup:
        keychain = Path(temp) / "distribution.keychain-db"
        secret = secrets.token_hex(32)
        previous = shlex.split(security("list-keychains", "-d", "user").decode())
        security("create-keychain", "-p", secret, keychain)
        cleanup.callback(security, "delete-keychain", keychain)
        cleanup.callback(security, "list-keychains", "-d", "user", "-s", *previous)
        security("unlock-keychain", "-p", secret, keychain)
        security("list-keychains", "-d", "user", "-s", keychain, *previous)
        for index, (certificate, password, tool) in enumerate(certificates):
            p12 = Path(temp) / f"distribution-{index}.p12"
            p12.write_bytes(certificate)
            security("import", p12, "-f", "pkcs12", "-k", keychain, "-P", password,
                     "-T", tool)
        security("set-key-partition-list", "-S", "apple-tool:,apple:,codesign:", "-s", "-k", secret, keychain)
        listing = security("find-identity", "-v", "-p", "codesigning", keychain).decode()
        matches = re.findall(r'([A-F0-9]{40}) "Apple Distribution: .*? \(' + TEAM + r'\)"', listing)
        if len(matches) != 1:
            raise ValueError("Expected one valid Apple Distribution identity for Folio")
        identity = matches[0]
        yield keychain, identity


def sign(archive, output, version, build):
    certificate = base64.b64decode(os.environ.pop("IOS_DISTRIBUTION_P12"), validate=True)
    password = os.environ.pop("IOS_DISTRIBUTION_PASSWORD")
    profiles = {BUNDLE: os.environ.pop("IOS_APP_PROFILE"), BUNDLE + ".share": os.environ.pop("IOS_SHARE_PROFILE")}
    installed = Path.home() / "Library/Developer/Xcode/UserData/Provisioning Profiles"
    installed.mkdir(parents=True, exist_ok=True)
    with signing_keychain([(certificate, password, "/usr/bin/codesign")]) as (keychain, identity), ExitStack() as cleanup:
        mapping = {}
        for bundle, encoded in profiles.items():
            source = keychain.parent / (bundle + ".mobileprovision")
            source.write_bytes(base64.b64decode(encoded, validate=True))
            profile = plistlib.loads(security("cms", "-D", "-i", source))
            identifier = profile_id(profile, bundle, identity)
            target = installed / (identifier + ".mobileprovision")
            with target.open("xb") as handle:
                cleanup.callback(target.unlink, missing_ok=True)
                handle.write(source.read_bytes())
            mapping[bundle] = identifier
        prepare(archive, version, build, identity, mapping)
        subprocess.run(["xcodebuild", "-exportArchive", "-archivePath", archive,
                        "-exportOptionsPlist", archive.parent / "ExportOptions.plist",
                        "-exportPath", output], check=True)
