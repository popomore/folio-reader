"""Deliver a tested Folio main commit to the existing Internal group."""
from http.client import HTTPException
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time
from urllib.error import HTTPError
from urllib.parse import urlencode
from urllib.request import Request, urlopen

from testflight_sign import BUNDLE, sign, verify

APP = "6840876015"
REPO = "popomore/folio-reader"


def git(*args):
    return subprocess.check_output(["git", *args], text=True).strip()


def candidate(env):
    sha = env.get("FOLIO_SOURCE_SHA") or env["GITHUB_SHA"]
    ref = env.get("GITHUB_REF", "")
    valid_ref = ref == "refs/heads/main" or ref.startswith("refs/tags/v")
    if (env.get("GITHUB_REPOSITORY") != REPO or env.get("GITHUB_EVENT_NAME") != "push"
            or not valid_ref or git("rev-parse", "HEAD") != sha
            or git("rev-parse", "--is-shallow-repository") != "false"):
        raise ValueError("Expected a full checkout of the tested main or tag push")
    folio_version = (env.get("FOLIO_VERSION") or "").strip()
    if folio_version:
        match = re.match(r"^([0-9]+\.[0-9]+\.[0-9]+)(?:[-+].*)?$", folio_version)
        if not match:
            raise ValueError(f"Invalid FOLIO_VERSION: {folio_version}")
        version = match.group(1)
    else:
        project = json.loads(subprocess.check_output([
            "plutil", "-convert", "json", "-o", "-", "apps/ios/Folio.xcodeproj/project.pbxproj"]))
        settings = [item.get("buildSettings", {}) for item in project["objects"].values()]
        versions = [s["MARKETING_VERSION"] for s in settings if "MARKETING_VERSION" in s]
        if len(set(versions)) != 1 or not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", versions[0]):
            raise ValueError("Use one numeric iOS marketing version")
        version = versions[0]
    return version, git("rev-list", "--first-parent", "--count", sha)


class Apple:
    def __init__(self, key, key_id, issuer):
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
                                 text=True, capture_output=True)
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
        if (release["version"], release["platform"]) != (version, "IOS"):
            raise ValueError("Existing build has a different version or platform")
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


def upload(apple, ipa, version, build, directory):
    verify(ipa, version, build, directory / "inspection")
    if apple.find(version, build) is None:
        subprocess.run(["xcrun", "altool", "--upload-package", ipa, *apple.auth], check=True)


def run(stage, apple, version, build, directory):
    group = apple.group()
    existing = apple.find(version, build)
    print(f"Folio iOS {version} ({build}) for {os.environ['GITHUB_SHA']}")
    if stage == "plan":
        with open(os.environ["GITHUB_OUTPUT"], "a") as output:
            print(f"version={version}", file=output)
            print(f"build={build}", file=output)
            print("archive=" + str(existing is None).lower(), file=output)
        return
    if stage == "wait-internal":
        identifier = wait_for_internal(apple, version, build, group)
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as summary:
            print(f"[Folio {version} ({build})](https://appstoreconnect.apple.com/apps/{APP}/testflight/ios/{identifier})"
                  f" is available to Internal for `{os.environ['GITHUB_SHA']}`.", file=summary)
        return
    if stage != "deliver":
        raise ValueError("Expected plan, deliver, or wait-internal")
    if existing is None:
        upload(apple, Path(os.environ["RUNNER_TEMP"]) / "Export/Folio.ipa", version, build, directory)
    identifier = wait_for_internal(apple, version, build, group)
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as summary:
        print(f"[Folio {version} ({build})](https://appstoreconnect.apple.com/apps/{APP}/testflight/ios/{identifier})"
              f" is available to Internal for `{os.environ['GITHUB_SHA']}`.", file=summary)


if __name__ == "__main__":
    if sys.argv[1] == "sign":
        version, build = candidate(os.environ)
        root = Path(os.environ["RUNNER_TEMP"])
        internal_only = os.environ.get("FOLIO_CHANNEL", "prerelease") != "stable"
        sign(root / "Folio.xcarchive", root / "Export", version, build, internal_only=internal_only)
        sys.exit(0)
    private = os.environ.pop("ASC_PRIVATE_KEY", "")
    key_id = os.environ.pop("ASC_KEY_ID", "")
    issuer = os.environ.pop("ASC_ISSUER_ID", "")
    if not private or not key_id or not issuer:
        raise SystemExit("Missing App Store Connect credentials")
    version, build = candidate(os.environ)
    with tempfile.TemporaryDirectory() as temp:
        directory = Path(temp)
        key = directory / "AuthKey.p8"
        key.write_text(private)
        key.chmod(0o600)
        run(sys.argv[1], Apple(key, key_id, issuer), version, build, directory)
