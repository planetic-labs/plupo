#!/bin/bash
set -euo pipefail

destination=${1:?Destination required}
version=2.11.0
checksum=34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

url="https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-$version.tar.xz"
curl --fail --silent --show-error --location "$url" --output "$work/Sparkle.tar.xz"
printf '%s  %s\n' "$checksum" "$work/Sparkle.tar.xz" | shasum -a 256 -c
mkdir -p "$destination"
tar -xf "$work/Sparkle.tar.xz" -C "$destination"
