#!/bin/bash
set -euo pipefail

image=${1:?DMG path required}
version=${2:?Bundle version required}
script_dir="$(cd "$(dirname "$0")" && pwd)"
mount_dir="$(mktemp -d)"
trap 'hdiutil detach "$mount_dir" >/dev/null 2>&1 || true; rmdir "$mount_dir" 2>/dev/null || true' EXIT

hdiutil attach -readonly -nobrowse -mountpoint "$mount_dir" "$image"
app="$mount_dir/Plupo.app"
python3 "$script_dir/release-artifact.py" bundle "$app" "$version"
codesign --verify --deep --strict --verbose=2 "$app"
python3 "$script_dir/check-entitlements.py" "$app"
