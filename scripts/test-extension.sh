#!/bin/bash
set -euo pipefail
if [[ $# -lt 1 || $1 == --help ]]; then
    echo 'Usage: scripts/test-extension.sh PACKAGE [--run [--text TEXT | --link URL | FILE] ...]'
    echo 'Without --run only the package is validated. Only run trusted scripts.'
    exit 0
fi
root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d -t plupo-extension)
trap 'rm -rf "$work"' EXIT
(
    cd "$root"
    xcrun swiftc -parse-as-library -swift-version 5 -default-isolation MainActor \
        Plupo/{ShelfOperations,ShelfItem,PlupoTemporaryFiles,ShelfExtension,ExtensionAPI,ExtensionPackage,ExtensionRunner,ExtensionProcess,ExtensionSettings,ExtensionCatalog,ShelfUserAction}.swift \
        scripts/TestExtension.swift -o "$work/check"
)
version=$(awk '/MARKETING_VERSION = / {gsub(/;/,"",$3); print $3; exit}' "$root/Plupo.xcodeproj/project.pbxproj")
TMPDIR="$work/" "$work/check" "$version" "$@"
