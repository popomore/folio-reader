"""Sign the sandboxed Mac app and Quick Look extension for internal TestFlight."""
import base64
import hashlib
import os
import plistlib
import re
import subprocess
import tempfile
from datetime import datetime, timezone
from pathlib import Path

from testflight_sign import BUNDLE, TEAM, security, signing_keychain

QUICKLOOK = BUNDLE + ".quicklook"
INSTALLER = r"(?:3rd Party Mac Developer Installer|Mac Installer Distribution): [^\n]+ \(" + TEAM + r"\)"


def products(app):
    return [(app / "Contents/PlugIns/FolioQuickLook.appex", QUICKLOOK), (app, BUNDLE)]


def check_info(path, bundle, version, build):
    contents = path / "Contents"
    info = plistlib.loads((contents / "Info.plist").read_bytes())
    expected = {"CFBundleIdentifier": bundle, "CFBundleVersion": build, "CFBundleShortVersionString": version,
                    "CFBundleSupportedPlatforms": ["MacOSX"], "DTPlatformName": "macosx"}
    if bundle == BUNDLE:
        expected.update(FolioCloudEnvironment="Production", TFInternalTestingOnly=True,
                        ITSAppUsesNonExemptEncryption=False, FolioPreviewScheme="folio-reader-testflight")
    for key, value in expected.items():
        if info.get(key) != value:
            raise ValueError(f"Invalid {key} for {bundle}")
    if (any(k.startswith("SU") for k in info) or (contents / "Frameworks/Sparkle.framework").exists()
            or (contents / "Helpers/folio").exists()):
        raise ValueError("TestFlight cannot include the direct distribution updater or native helper")
    if bundle == BUNDLE:
        launcher = contents / "Resources/folio"
        if not launcher.is_file() or launcher.is_symlink() or not os.access(launcher, os.X_OK):
            raise ValueError("Missing executable Folio command launcher")
        if launcher.read_bytes() != Path("apps/macos/CLI/folio.zsh").read_bytes():
            raise ValueError("Unexpected Folio command launcher")


def sandbox(bundle):
    template = "TestFlight.entitlements" if bundle == BUNDLE else "QuickLook/Entitlements.plist"
    return plistlib.loads((Path("apps/macos") / template).read_bytes())


def entitlements(profile, bundle, identity):
    grants = profile["Entitlements"]
    identifier = f"{TEAM}.{bundle}"
    expires = profile["ExpirationDate"].replace(tzinfo=timezone.utc)
    if (not set(profile["Platform"]).intersection({"OSX", "macOS"}) or profile["TeamIdentifier"] != [TEAM]
            or grants.get("com.apple.application-identifier") != identifier or "ProvisionedDevices" in profile
            or profile.get("ProvisionsAllDevices") or grants.get("com.apple.security.get-task-allow")
            or grants.get("get-task-allow") or expires <= datetime.now(timezone.utc)):
        raise ValueError(f"Expected an unexpired Mac App Store profile for {bundle}")
    if not any(hashlib.sha1(cert).hexdigest().upper() == identity for cert in profile["DeveloperCertificates"]):
        raise ValueError(f"Distribution certificate mismatch for {bundle}")
    result = sandbox(bundle)
    result.update({"com.apple.application-identifier": identifier, "com.apple.developer.team-identifier": TEAM})
    if grants.get("beta-reports-active"):
        result["beta-reports-active"] = True
    if bundle == BUNDLE:
        cloud = plistlib.loads(Path("apps/macos/iCloud.entitlements").read_bytes())
        cloud["com.apple.developer.icloud-container-environment"] = "Production"
        for key, value in cloud.items():
            allowed = grants.get(key, [])
            allowed = [allowed] if isinstance(allowed, str) else allowed
            if key == "com.apple.developer.icloud-services" and "*" in allowed:
                continue
            if not set([value] if isinstance(value, str) else value).issubset(allowed):
                raise ValueError(f"Mac App Store profile does not authorize {key}")
        result.update(cloud)
    return result


def check_app(app, version, build, distribution=False):
    subprocess.run(["codesign", "--verify", "--deep", "--strict", app], check=True)
    for path, bundle in products(app):
        check_info(path, bundle, version, build)
        signed = subprocess.check_output(["codesign", "-d", "--entitlements", ":-", path], stderr=subprocess.DEVNULL)
        expected = sandbox(bundle)
        if distribution:
            signature = subprocess.run(["codesign", "-dv", "--verbose=4", path], check=True,
                                       capture_output=True, text=True).stderr
            if not re.search(r"^Authority=Apple Distribution: .+ \(" + TEAM + r"\)$", signature, re.MULTILINE):
                raise ValueError("Expected Folio's Apple Distribution signature")
            profile = path / "Contents/embedded.provisionprofile"
            # Read the leaf from the signature, not the certificate named by the profile.
            with tempfile.TemporaryDirectory() as temp:
                subprocess.run(["codesign", "-d", "--extract-certificates", path.resolve()], cwd=temp, check=True)
                identity = hashlib.sha1((Path(temp) / "codesign0").read_bytes()).hexdigest().upper()
            expected = entitlements(plistlib.loads(security("cms", "-D", "-i", profile)), bundle, identity)
        if plistlib.loads(signed) != expected:
            raise ValueError(f"Incorrect sandbox or signing entitlements for {bundle}")


def sign(app, output, version, build):
    certificates = [(base64.b64decode(os.environ.pop(prefix + "_P12"), validate=True),
                     os.environ.pop(prefix + "_PASSWORD"), tool)
                    for prefix, tool in (("MACOS_DISTRIBUTION", "/usr/bin/codesign"),
                                         ("MACOS_INSTALLER", "/usr/bin/productbuild"))]
    profiles = {BUNDLE: os.environ.pop("MACOS_APP_PROFILE"), QUICKLOOK: os.environ.pop("MACOS_QUICKLOOK_PROFILE")}
    check_app(app, version, build)
    output.parent.mkdir(parents=True, exist_ok=True)
    with signing_keychain(certificates) as (keychain, identity):
        listing = security("find-identity", "-v", keychain).decode()
        installers = re.findall(r'([A-F0-9]{40}) "' + INSTALLER + '"', listing)
        if len(installers) != 1:
            raise ValueError("Expected one Mac Installer Distribution identity for Folio")
        subprocess.run(["codesign", "--force", "--sign", identity, "--keychain", keychain, "--timestamp",
                        app / "Contents/Frameworks/NeuTTS.framework"], check=True)
        for path, bundle in products(app):
            profile = path / "Contents/embedded.provisionprofile"
            profile.write_bytes(base64.b64decode(profiles[bundle], validate=True))
            grants = entitlements(plistlib.loads(security("cms", "-D", "-i", profile)), bundle, identity)
            file = keychain.parent / "entitlements.plist"
            file.write_bytes(plistlib.dumps(grants))
            subprocess.run(["codesign", "--force", "--sign", identity, "--keychain", keychain, "--timestamp",
                            "--entitlements", file, "--generate-entitlement-der", path], check=True)
        check_app(app, version, build, distribution=True)
        subprocess.run(["productbuild", "--component", app, "/Applications", "--keychain", keychain,
                        "--sign", installers[0], output], check=True)


def verify(package, version, build, directory):
    signature = subprocess.check_output(["pkgutil", "--check-signature", package], text=True)
    if not re.search(r"^\s*1\. " + INSTALLER + "$", signature, re.MULTILINE):
        raise ValueError("Expected a package signed with Folio's Mac Installer Distribution certificate")
    subprocess.run(["pkgutil", "--expand-full", package, directory], check=True)
    apps = list(directory.glob("*/Payload/*.app"))
    if len(apps) != 1 or apps[0].name != "Folio.app":
        raise ValueError("Expected one Folio application in the installer")
    check_app(apps[0], version, build, distribution=True)
