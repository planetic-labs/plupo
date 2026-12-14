#!/bin/bash
set -euo pipefail

app=${1:?App path required}
feed=${2:?Appcast URL required}
public_key=${3:?Public Sparkle key required}
if [[ ! "$public_key" =~ ^[A-Za-z0-9+/]{43}=$ ]]; then
  echo 'Invalid Sparkle public key.' >&2
  exit 2
fi
if [[ ! "$feed" =~ ^https://[^[:space:]]+$ && ! "$feed" =~ ^http://127\.0\.0\.1:[0-9]+/[^[:space:]]+$ ]]; then
  echo 'Use an HTTPS appcast URL or a loopback URL for local testing.' >&2
  exit 2
fi
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
if [[ ! -d "$app/Contents/Frameworks/Sparkle.framework" ]]; then
  echo 'The Xcode build does not contain Sparkle.framework.' >&2
  exit 1
fi
python3 - "$app" "$work/entitlements.plist" "$feed" "$public_key" <<'PY'
from pathlib import Path
import plistlib
import sys
from urllib.parse import urlparse

app, output, feed, public_key = sys.argv[1:]
plist = Path(app) / "Contents/Info.plist"
info = plistlib.loads(plist.read_bytes())
bundle_id = info["CFBundleIdentifier"]
# Sparkle compares build versions. Plupo's public version is already monotonic.
info.update(CFBundleVersion=info["CFBundleShortVersionString"], SUFeedURL=feed,
            SUPublicEDKey=public_key, SUEnableInstallerLauncherService=True,
            SUEnableAutomaticChecks=False, SUAllowsAutomaticUpdates=False,
            SUAllowsPackageUpdates=False, SUVerifyUpdateBeforeExtraction=True)
if urlparse(feed).scheme == "http":
    info["NSAppTransportSecurity"] = {"NSAllowsLocalNetworking": True}
plist.write_bytes(plistlib.dumps(info))

entitlements = plistlib.loads(Path("scripts/distribution.entitlements").read_bytes())
entitlements["com.apple.security.temporary-exception.mach-lookup.global-name"] = [
    bundle_id + "-spks", bundle_id + "-spki",
]
Path(output).write_bytes(plistlib.dumps(entitlements))
PY
codesign --force --sign - --entitlements "$work/entitlements.plist" "$app"
codesign --verify --deep --strict "$app"
