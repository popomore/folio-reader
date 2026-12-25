"""Select main pushes that change the shipped iOS app or its packaging."""
import os
import re
import subprocess

DIRECTORIES = (
    "apps/ios/", "apps/shared/", "crates/", "renderer/",
    "apps/macos/Resources/", "apps/macos/Themes/",
)
FILES = {
    "Cargo.toml", "Cargo.lock", "rust-toolchain.toml", ".node-version",
    "scripts/prepare-ios", "scripts/prepare-ios-share", "scripts/icloud-environment", "scripts/archive-ios-testflight",
    "scripts/testflight_sign.py", "scripts/publish_testflight.py",
}


def relevant(path):
    if path.startswith(("apps/ios/Tests/", "apps/ios/UITests/", "apps/ios/TestFixtures/")):
        return False
    return path in FILES or (path.startswith(DIRECTORIES) and not path.endswith((".md", ".mdx")))


def selected(before, head):
    if not all(re.fullmatch("[0-9a-f]{40}", sha) and int(sha, 16) for sha in [before, head]):
        raise ValueError("Expected two full push commits")
    files = subprocess.check_output(["git", "diff", "--no-renames", "--name-only", "-z", before, head])
    return any(relevant(os.fsdecode(path)) for path in files.split(b"\0"))


if __name__ == "__main__":
    print("testflight=" + str(selected(os.environ["BEFORE"], os.environ["GITHUB_SHA"])).lower())
