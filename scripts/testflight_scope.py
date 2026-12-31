"""Select main pushes that change a shipped app or its packaging."""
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
    "scripts/testflight_sign.py", "scripts/publish_testflight.py", "scripts/prepare-neutts",
}


def relevant(path):
    if path.startswith(("apps/ios/Tests/", "apps/ios/UITests/", "apps/ios/TestFixtures/")):
        return False
    return path in FILES or (path.startswith(DIRECTORIES) and not path.endswith((".md", ".mdx")))


def macos_relevant(path):
    if path.endswith((".md", ".mdx")):
        return False
    return path.startswith(("apps/macos/Sources/", "apps/macos/Resources/", "apps/macos/Themes/", "apps/macos/CLI/",
                            "apps/macos/QuickLook/", "apps/shared/", "crates/", "renderer/")) or path in {
        "apps/macos/Archive.h", "apps/macos/Bridge.h", "apps/macos/icon.swift", "apps/macos/Info.plist",
        "apps/macos/iCloud.entitlements", "apps/macos/TestFlight.entitlements",
        "Cargo.toml", "Cargo.lock", "rust-toolchain.toml", ".node-version",
        "scripts/build-macos", "scripts/icloud-environment", "scripts/macos-version", "scripts/prepare-neutts",
        "scripts/testflight_macos.py", "scripts/testflight_sign.py", "scripts/publish_testflight.py",
    }


def changed_paths(before, head):
    if not all(re.fullmatch("[0-9a-f]{40}", sha) and int(sha, 16) for sha in [before, head]):
        raise ValueError("Expected two full push commits")
    files = subprocess.check_output(["git", "diff", "--no-renames", "--name-only", "-z", before, head])
    return [os.fsdecode(path) for path in files.split(b"\0") if path]


if __name__ == "__main__":
    paths = changed_paths(os.environ["BEFORE"], os.environ["GITHUB_SHA"])
    print("testflight=" + str(any(map(relevant, paths))).lower())
    print("macos-testflight=" + str(any(map(macos_relevant, paths))).lower())
