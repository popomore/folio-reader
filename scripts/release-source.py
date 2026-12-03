#!/usr/bin/env python3
"""Reuse successful main push CI for the exact stable release source."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess


def gh(path):
    return json.loads(subprocess.check_output(["gh", "api", path], text=True))


def validate(run, workflow_id, repository, tip, selected_branch=None, retry=False):
    sha = run.get("head_sha", "")
    if (run.get("workflow_id") != workflow_id
            or run.get("path") != ".github/workflows/ci.yml"
            or run.get("event") != "push" or run.get("status") != "completed"
            or run.get("conclusion") != "success" or run.get("head_branch") != "main"
            or run.get("repository", {}).get("full_name") != repository
            or run.get("head_repository", {}).get("full_name") != repository
            or not re.fullmatch("[0-9a-f]{40}", sha)):
        raise ValueError("Release requires successful main push CI from the official repository")
    if sha != tip and not retry:
        raise ValueError("The tested SHA is no longer the release branch tip")
    if selected_branch is not None and selected_branch != "release":
        raise ValueError("Dispatch the workflow on the release branch")
    return sha


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ci_run_id", nargs="?")
    parser.add_argument("--dispatch", action="store_true")
    parser.add_argument("--source-sha")
    args = parser.parse_args()
    if args.ci_run_id is not None and not re.fullmatch(r"[1-9]\d*", args.ci_run_id):
        parser.error("A numeric CI run ID is required")
    if args.source_sha is not None and not re.fullmatch("[0-9a-f]{40}", args.source_sha):
        parser.error("An exact source SHA is required")
    if args.ci_run_id is None and not (args.dispatch and args.source_sha):
        parser.error("Supply a CI run ID, or --dispatch with --source-sha")
    repo = os.environ["GITHUB_REPOSITORY"]
    if args.ci_run_id is None:
        tip = gh(f"repos/{repo}/git/ref/heads/release")["object"]["sha"]
        if tip != args.source_sha:
            raise ValueError("The release branch advanced after this promotion")
        workflow = gh(f"repos/{repo}/actions/workflows/ci.yml")
        runs = gh(f"repos/{repo}/actions/workflows/ci.yml/runs?head_sha={tip}&event=push&branch=main&per_page=100")
        for candidate in runs.get("workflow_runs", []):
            try:
                validate(candidate, workflow["id"], repo, tip)
            except ValueError:
                continue
            run_id = candidate.get("id")
            if type(run_id) is int and run_id > 0:
                args.ci_run_id = str(run_id)
                break
        else:
            raise ValueError("No successful main push CI was found for the promoted source")
    run = gh(f"repos/{repo}/actions/runs/{args.ci_run_id}")
    if str(run.get("id")) != args.ci_run_id:
        raise ValueError("CI run ID mismatch")
    workflow = gh(f"repos/{repo}/actions/workflows/ci.yml")
    tip = gh(f"repos/{repo}/git/ref/heads/release")["object"]["sha"]
    sha = validate(run, workflow["id"], repo, tip,
                   selected_branch=None if args.dispatch else os.environ["GITHUB_REF_NAME"],
                   retry=not args.dispatch and int(os.environ.get("GITHUB_RUN_ATTEMPT", "1")) > 1)
    if args.source_sha is not None and sha != args.source_sha:
        raise ValueError("The tested SHA does not match this promotion")
    if args.dispatch:
        subprocess.run(["gh", "workflow", "run", "release-stable.yml", "--repo", repo,
                        "--ref", "release", "--field", "ci-run-id=" + args.ci_run_id], check=True)
    else:
        if os.environ["GITHUB_REF"] != "refs/heads/release":
            raise ValueError("A release branch dispatch is required")
        with Path(os.environ["GITHUB_OUTPUT"]).open("a") as output:
            output.write(f"source-sha={sha}\nci-run-id={args.ci_run_id}\n")


if __name__ == "__main__":
    main()
