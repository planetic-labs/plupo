#!/usr/bin/env python3
"""Verify the effective App Sandbox policy in both packaged architectures."""

import plistlib
from pathlib import Path
import subprocess
import sys


app = Path(sys.argv[1])
for bundle, policy in (
    (app, Path("scripts/distribution.entitlements")),
    (app / "Contents/PlugIns/PlupoShare.appex", Path("scripts/share.entitlements")),
):
    with policy.open("rb") as stream:
        expected = plistlib.load(stream)
    if bundle == app:
        info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
        if info.get("SUEnableInstallerLauncherService") is True:
            identifier = info["CFBundleIdentifier"]
            expected["com.apple.security.temporary-exception.mach-lookup.global-name"] = [
                identifier + "-spks", identifier + "-spki",
            ]
    for architecture in ("arm64", "x86_64"):
        encoded = subprocess.check_output(
            ["codesign", "-d", "--xml", "--arch", architecture, "--entitlements", "-", str(bundle)]
        )
        actual = {
            key: value for key, value in plistlib.loads(encoded).items()
            if key.startswith("com.apple.security.")
        }
        if actual != expected:
            missing = sorted(key for key, value in expected.items() if actual.get(key) != value)
            extra = sorted(actual.keys() - expected.keys())
            raise SystemExit(f"{bundle.name} ({architecture}): missing or changed: {missing}; unexpected: {extra}")
print("Verified signed sandbox entitlements for Plupo and PlupoShare.")
