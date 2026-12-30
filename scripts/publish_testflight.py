"""Deliver a tested Folio main commit to the existing Internal group."""
import argparse
import json
import os
import re
import subprocess
import sys
import tempfile
import time
from http.client import HTTPException
from pathlib import Path
from urllib.error import HTTPError
from urllib.parse import urlencode
from urllib.request import Request, urlopen

import testflight_macos
from testflight_sign import BUNDLE, sign, verify

APP = "6840876015"
REPO = "popomore/folio-reader"


def git(*args):
    return subprocess.check_output(["git", *args], text=True).strip()


def candidate(env, macos=False):
    sha = env["GITHUB_SHA"]
    if (env.get("GITHUB_REPOSITORY") != REPO or env.get("GITHUB_EVENT_NAME") != "push"
            or env.get("GITHUB_REF") != "refs/heads/main" or git("rev-parse", "HEAD") != sha
            or git("rev-parse", "--is-shallow-repository") != "false"):
        raise ValueError("Expected a full checkout of the tested main push")
    build = git("rev-list", "--first-parent", "--count", sha)
    if macos:
        plan_env = {k: v for k, v in env.items() if k.startswith("GITHUB_") or k in
                    ("PATH", "HOME", "FOLIO_TAG", "FOLIO_PLAN_SHA256")}
        subprocess.run(["node", "scripts/semantic-release/verify-preview.mjs"], env=plan_env, check=True)
        return env["FOLIO_TAG"][1:].rsplit(".", 1)[0], build
    project = json.loads(subprocess.check_output([
        "plutil", "-convert", "json", "-o", "-", "apps/ios/Folio.xcodeproj/project.pbxproj"]))
    settings = [item.get("buildSettings", {}) for item in project["objects"].values()]
    versions = [s["MARKETING_VERSION"] for s in settings if "MARKETING_VERSION" in s]
    if len(set(versions)) != 1 or not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", versions[0]):
        raise ValueError("Use one numeric iOS marketing version")
    return versions[0], build


class Apple:
    def __init__(self, key, key_id, issuer, macos=False):
        self.platform = "MAC_OS" if macos else "IOS"
        self.auth = ["--apiKey", key_id, "--apiIssuer", issuer, "--p8-file-path", str(key)]
        self.refresh = 0

    def request(self, path, data=None, **query):
        renewed = False
        for attempt in range(4):
            try:
                return self._request(path, data, query)
            except HTTPError as error:
                if error.code == 401 and not renewed and attempt < 3:
                    renewed = True
                    self.refresh = 0
                    continue
                if data is not None or attempt == 3 or error.code not in (429, 500, 502, 503, 504):
                    raise
            except (OSError, HTTPException):
                if data is not None or attempt == 3:
                    raise
            time.sleep(2 ** attempt)

    def _request(self, path, data, query):
        if time.monotonic() >= self.refresh:
            jwt = subprocess.run(["xcrun", "altool", "--generate-jwt", *self.auth],
                                 check=False, text=True, capture_output=True)
            match = re.search(r"eyJ[\w-]+\.[\w-]+\.[\w-]+", jwt.stdout + jwt.stderr)
            if jwt.returncode or not match:
                raise ValueError("Unable to authenticate with App Store Connect")
            self.token = match[0]
            self.refresh = time.monotonic() + 180
        url = "https://api.appstoreconnect.apple.com/v1/" + path
        if query:
            url += "?" + urlencode(query)
        request = Request(url, data=json.dumps(data).encode() if data else None,
                          headers={"Authorization": "Bearer " + self.token, "Content-Type": "application/json"})
        with urlopen(request, timeout=45) as response:
            return None if response.status == 204 else json.load(response)

    def group(self):
        if self.request(f"apps/{APP}")["data"]["attributes"]["bundleId"] != BUNDLE:
            raise ValueError("Folio application identity mismatch")
        groups = self.request(f"apps/{APP}/betaGroups", limit=200)["data"]
        matches = [g["id"] for g in groups if g["attributes"]["name"] == "Internal"
                   and g["attributes"]["isInternalGroup"] and not g["attributes"].get("publicLinkEnabled")]
        if len(matches) != 1:
            raise ValueError("Expected the existing private Internal group")
        return matches[0]

    def find(self, version, build):
        result = self.request("builds", **{"filter[app]": APP, "filter[version]": build,
                              "filter[preReleaseVersion.platform]": self.platform,
                              "include": "buildBetaDetail,preReleaseVersion,betaGroups"})
        rows = result["data"]
        if not rows:
            return None
        if len(rows) != 1:
            raise ValueError("Ambiguous build number")
        row = rows[0]
        attrs = row["attributes"]
        if attrs["version"] != build or attrs["expired"] or attrs["processingState"] not in ("PROCESSING", "VALID"):
            raise ValueError("Build is invalid, expired or failed processing")
        if attrs["processingState"] == "PROCESSING":
            return (row["id"], "PROCESSING", [])
        relations = row["relationships"]
        records = {x["id"]: x["attributes"] for x in result["included"]}
        release = records[relations["preReleaseVersion"]["data"]["id"]]
        if (release["version"], release["platform"]) != (version, self.platform):
            raise ValueError("Existing build has a different version or platform")
        if attrs.get("buildAudienceType") != "INTERNAL_ONLY":
            raise ValueError("Expected an internal-only build")
        state = records[relations["buildBetaDetail"]["data"]["id"]]["internalBuildState"]
        groups = [g["id"] for g in relations["betaGroups"]["data"]]
        return row["id"], state, groups


def wait_for_internal(apple, version, build, group, attempts=100, sleep=time.sleep):
    attached = False
    for attempt in range(attempts):
        if attempt:
            sleep(20)
        result = apple.find(version, build)
        if result is None:
            continue
        identifier, state, groups = result
        print(f"TestFlight {version} ({build}) {state}", flush=True)
        if state == "IN_BETA_TESTING" and group in groups:
            return identifier
        if state in ("READY_FOR_BETA_TESTING", "IN_BETA_TESTING") and group not in groups and not attached:
            apple.request(f"builds/{identifier}/relationships/betaGroups",
                          data={"data": [{"type": "betaGroups", "id": group}]})
            attached = True
        elif state not in ("READY_FOR_BETA_TESTING", "IN_BETA_TESTING", "PROCESSING"):
            raise ValueError(f"Internal testing unavailable: {state}")
    raise TimeoutError("Apple did not confirm Internal access. Check the existing build before retrying.")


def upload(apple, package, version, build, directory):
    inspect = testflight_macos.verify if apple.platform == "MAC_OS" else verify
    inspect(package, version, build, directory / "inspection")
    if apple.find(version, build) is None:
        subprocess.run(["xcrun", "altool", "--upload-package", package, *apple.auth], check=True)


def run(stage, apple, version, build, directory):
    group = apple.group()
    existing = apple.find(version, build)
    platform = "macOS" if apple.platform == "MAC_OS" else "iOS"
    print(f"Folio {platform} {version} ({build}) for {os.environ['GITHUB_SHA']}")
    if stage == "plan":
        with open(os.environ["GITHUB_OUTPUT"], "a") as output:
            print(f"version={version}", file=output)
            print(f"build={build}", file=output)
            print("archive=" + str(existing is None).lower(), file=output)
        return
    if stage != "deliver":
        raise ValueError("Expected plan or deliver")
    if existing is None:
        name = "Folio.pkg" if apple.platform == "MAC_OS" else "Folio.ipa"
        upload(apple, Path(os.environ["RUNNER_TEMP"]) / "Export" / name, version, build, directory)
    identifier = wait_for_internal(apple, version, build, group)
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as summary:
        print(f"[Folio {platform} {version} ({build})](https://appstoreconnect.apple.com/apps/{APP}/testflight/{platform.lower()}/{identifier})"
              f" is available to Internal for `{os.environ['GITHUB_SHA']}`.", file=summary)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stage", choices=("plan", "sign", "deliver"))
    parser.add_argument("--macos", action="store_true")
    args = parser.parse_args()
    version, build = candidate(os.environ, args.macos)
    if args.stage == "sign":
        root = Path(os.environ["RUNNER_TEMP"])
        if args.macos:
            testflight_macos.sign(Path(".build/testflight/Folio.app"), root / "Export/Folio.pkg", version, build)
        else:
            sign(root / "Folio.xcarchive", root / "Export", version, build)
        sys.exit(0)
    private = os.environ.pop("ASC_PRIVATE_KEY", "")
    key_id = os.environ.pop("ASC_KEY_ID", "")
    issuer = os.environ.pop("ASC_ISSUER_ID", "")
    if not private or not key_id or not issuer:
        raise SystemExit("Missing App Store Connect credentials")
    with tempfile.TemporaryDirectory() as temp:
        directory = Path(temp)
        key = directory / "AuthKey.p8"
        key.write_text(private)
        key.chmod(0o600)
        run(args.stage, Apple(key, key_id, issuer, args.macos), version, build, directory)
