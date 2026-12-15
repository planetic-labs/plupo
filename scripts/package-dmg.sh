#!/bin/bash
set -euo pipefail

# Builds a public universal preview using ad-hoc signing, without Apple credentials.
version=${1:-0.0.0}
if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-beta\.[1-9][0-9]{0,2})?$ ]]; then
  echo 'Version must have the form 0.1.0.' >&2
  exit 1
fi
cd "$(dirname "$0")/.."
output_dir="$PWD/build/distribution"
derived_dir="$PWD/build/DerivedData"
working_dir=$(mktemp -d "${TMPDIR:-/tmp}/plupo-dmg.XXXXXX")
trap 'rm -rf "$working_dir"' EXIT
staging_dir="$working_dir/staging"
mkdir -p "$staging_dir" "$output_dir"
sparkle_key=${PLUPO_SPARKLE_PUBLIC_KEY:-}
sparkle_private_key=${PLUPO_SPARKLE_PRIVATE_KEY:-}
unset PLUPO_SPARKLE_PRIVATE_KEY
# Avoid reusing assets from a previous package when building without Sparkle.
rm -f "$output_dir/Plupo-update.zip" "$output_dir/appcast.xml"
if [[ "${GITHUB_REF:-}" == refs/tags/* && -z "$sparkle_key" ]]; then
  echo 'Tagged releases require Sparkle signing keys.' >&2
  exit 1
fi
if [[ -n "$sparkle_key" || -n "$sparkle_private_key" ]]; then
  : "${PLUPO_SPARKLE_PUBLIC_KEY:?A public key and matching private key are required}"
  : "${sparkle_private_key:?A public key and matching private key are required}"
  : "${GITHUB_REPOSITORY:?GitHub repository required for the release feed}"
  [[ "${GITHUB_REF:-}" == "refs/tags/v$version" ]]
  kit=${PLUPO_SPARKLE_KIT:-"$working_dir/sparkle"}
  if [[ -z "${PLUPO_SPARKLE_KIT:-}" ]]; then
    bash scripts/fetch-sparkle.sh "$kit"
  fi

fi

xcodebuild -project Plupo.xcodeproj -scheme Plupo \
  -configuration Release -destination 'generic/platform=macOS' \
  -derivedDataPath "$derived_dir" \
  ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= \
  CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=YES \
  CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
  MARKETING_VERSION="${version%%-*}" CURRENT_PROJECT_VERSION="${version/-beta./b}" \
  DEBUG_INFORMATION_FORMAT=dwarf SWIFT_SERIALIZE_DEBUGGING_OPTIONS=NO \
  build

app="$derived_dir/Build/Products/Release/Plupo.app"
codesign --verify --deep --strict "$app"
# Shipping only the app avoids Xcode logs, debug symbols and local configuration.
ditto "$app" "$staging_dir/Plupo.app"
if [[ -n "$sparkle_key" ]]; then
  releases="https://github.com/$GITHUB_REPOSITORY/releases"
  owner=$(printf '%s' "${GITHUB_REPOSITORY%%/*}" | tr '[:upper:]' '[:lower:]')
  repository=${GITHUB_REPOSITORY#*/}
  feed="https://${owner}.github.io/$repository/appcast.xml"
  bash scripts/configure-sparkle.sh "$staging_dir/Plupo.app" "$feed" "$sparkle_key"
  updates="$working_dir/updates"
  mkdir -p "$updates"
  ditto -c -k --sequesterRsrc --keepParent "$staging_dir/Plupo.app" "$updates/Plupo-update.zip"
  python3 scripts/changelog.py "$version" < CHANGELOG.md > "$updates/Plupo-update.md"
  if ! grep -q '[^[:space:]]' "$updates/Plupo-update.md"; then
    rm "$updates/Plupo-update.md"
  fi
  printf '%s' "$sparkle_private_key" |
    "$kit/bin/generate_appcast" --ed-key-file - --embed-release-notes --download-url-prefix "$releases/download/v$version/" "$updates"
  if [[ "$version" == *-beta.* ]]; then
    python3 scripts/publish-appcast.py --preview-entry "$version" "$updates/appcast.xml"
  fi
  mv "$updates/Plupo-update.zip" "$updates/appcast.xml" "$output_dir/"
fi
python3 scripts/check-entitlements.py "$staging_dir/Plupo.app"
python3 scripts/release-artifact.py bundle "$staging_dir/Plupo.app" "$version"
cp LICENSE "$staging_dir/LICENSE.txt"
cat > "$staging_dir/Read Me.txt" <<'NOTES'
Plupo — Drag. Drop. Keep moving.

Requires macOS 14.0 or later and an Apple Silicon or Intel Mac.
Drag Plupo into Applications, eject this disk image, then open Plupo.

This early preview has an ad-hoc signature, not an Apple Developer ID
signature, and has not been notarized by Apple. macOS may block first launch.
If you trust this download, try opening it once, then go to System Settings
> Privacy & Security > Open Anyway and confirm.
Do not disable Gatekeeper or other system-wide security protections.

Plupo is in early development. Features and behavior may change.
Source, known limitations and issue reports:
https://github.com/planetic-labs/plupo

Released under the MIT License; see LICENSE.txt.
NOTES

# Use only the recorded wheels in a disposable packaging environment.
packaging_dir="$working_dir/venv"
python3 -m venv "$packaging_dir"
PIP_CONFIG_FILE=/dev/null "$packaging_dir/bin/python" -I -m pip --isolated install \
  --disable-pip-version-check --no-cache-dir --require-hashes --only-binary=:all: \
  --index-url https://pypi.org/simple -r scripts/dmg/requirements.txt
"$packaging_dir/bin/python" -m dmgbuild -s scripts/dmg/settings.py \
  -D "staging=$staging_dir" Plupo "$output_dir/Plupo-universal.dmg"
hdiutil verify "$output_dir/Plupo-universal.dmg"
bash scripts/verify-dmg-bundle.sh "$output_dir/Plupo-universal.dmg" "$version"
python3 scripts/release-artifact.py record "$output_dir" "$version"
echo "Created $output_dir/Plupo-universal.dmg"
