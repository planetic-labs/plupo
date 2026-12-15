#!/bin/bash
# Prepare and publish a release from committed main. GitHub Actions builds the DMG.
set -euo pipefail

usage() {
  echo 'Usage: bash scripts/release.sh [--dry-run] [MAJOR.MINOR.PATCH]'
  echo 'For a preview, use MAJOR.MINOR.PATCH-beta.N (1–255).'
  echo 'Without a version, increments the patch of the newest project version or release tag.'
  echo 'Commit your changes first. --dry-run validates without changing or publishing anything.'
}
fail() { echo "Release stopped: $*" >&2; exit 1; }
dry_run=false
version=
for arg in "$@"; do
  case "$arg" in
    --dry-run) dry_run=true ;;
    --help|-h) usage; exit 0 ;;
    *)
      [[ -z "$version" ]] || fail 'Provide only one version.'
      [[ "$arg" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-beta\.([1-9][0-9]?|1[0-9]{2}|2[0-4][0-9]|25[0-5]))?$ ]] || fail 'Use a version such as 0.1.3, without a v prefix or leading zeros.'
      version=$arg
      ;;
  esac
done
cd "$(dirname "$0")/.."
for command in git python3 xcodebuild xcrun; do
  command -v "$command" >/dev/null || fail "Required command not found: $command"
done
[[ "$(git symbolic-ref --quiet --short HEAD)" == main ]] || fail 'Switch to main before releasing.'
if [[ "$dry_run" == false ]]; then
  [[ -z "$(git status --porcelain --untracked-files=all)" ]] || fail 'Commit or set aside all modified and untracked files before releasing.'
fi
project=Plupo.xcodeproj/project.pbxproj
[[ -f "$project" && -f Tests/run.sh ]] || fail 'Project or regression checks are missing.'
git remote get-url origin >/dev/null || fail 'Remote origin is missing.'
remote_refs=$(git ls-remote --refs origin refs/heads/main 'refs/tags/v*') || fail 'Could not read origin. Check your connection and GitHub access.'
remote_main=$(printf '%s\n' "$remote_refs" | awk '$2 == "refs/heads/main" {print $1}')
[[ -n "$remote_main" ]] || fail 'origin/main is missing.'
git cat-file -e "$remote_main^{commit}" 2>/dev/null || fail 'Fetch and update main from origin before releasing.'
git merge-base --is-ancestor "$remote_main" HEAD || fail 'Local main is behind or diverged from origin/main. Update it first.'
local_tags=$(git tag --list 'v*')
# Compare numeric components rather than strings: 0.1.10 is newer than 0.1.9.
plan=$(RELEASE_REMOTE_REFS="$remote_refs" RELEASE_LOCAL_TAGS="$local_tags" \
  python3 -B scripts/prepare-release.py plan "$version")
version=${plan%%$'\n'*}
tag="v$version"
printf '%s\n' "${plan#*$'\n'}"
notes=$(python3 scripts/changelog.py Unreleased < CHANGELOG.md) || fail 'Review CHANGELOG.md before releasing.'
if grep -Fxq "## $version" CHANGELOG.md; then
  fail "CHANGELOG.md already has a section for $version."
fi
if [[ "$dry_run" == true ]]; then
  printf '\nRelease notes preview (%s)\n\n' "$tag"
  if [[ -n "$notes" ]]; then
    printf '## Changes\n\n%s\n\n' "$notes"
  else
    printf 'No user-facing entries in CHANGELOG.md.\n\n'
  fi
  if [[ -n "$(git status --porcelain --untracked-files=all)" ]]; then
    echo 'This preview uses the working copy of CHANGELOG.md. Commit or set aside changes before releasing.'
  fi
  echo 'Dry run passed. No tests, builds, commits, tags, or pushes were performed.'
  if [[ "$version" == *-beta.* ]]; then
    echo 'A real run will test, build and push the preview tag with main, keeping Unreleased for the stable release.'
  else
    echo 'A real run will test, build, update the Xcode version, commit if needed, and atomically push main and the new tag.'
  fi
  exit 0
fi

echo 'Running regression checks…'
bash Tests/run.sh
echo 'Verifying the Release build…'
xcodebuild -project Plupo.xcodeproj -scheme Plupo \
  -configuration Release -destination 'generic/platform=macOS' \
  -derivedDataPath build/release-check ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO \
  MARKETING_VERSION="${version%%-*}" CURRENT_PROJECT_VERSION="${version/-beta./b}" build
[[ -z "$(git status --porcelain --untracked-files=all)" ]] || fail 'Files changed during verification. Review and commit them before retrying.'
# Preview tags snapshot Unreleased without consuming the stable release notes.
if [[ "$version" != *-beta.* ]]; then
  python3 -B scripts/prepare-release.py apply "$version"
  git add -- "$project" CHANGELOG.md
  git -c user.name='Plupo Contributors' -c user.email='contributors@plupo.invalid' \
    commit -m "chore: prepare release $tag" -- "$project" CHANGELOG.md
fi
git -c user.name='Plupo Contributors' -c user.email='contributors@plupo.invalid' \
  tag -a "$tag" -m "Plupo $version"
# If the branch cannot be updated, the tag must not start a release by itself.
if ! git push --atomic origin HEAD:refs/heads/main "refs/tags/$tag"; then
  echo 'Push failed. The local release commit and tag were kept for inspection.' >&2
  echo "After resolving the cause, retry: git push --atomic origin HEAD:refs/heads/main refs/tags/$tag" >&2
  exit 1
fi
echo "Published $tag. GitHub Actions will now build and publish the DMG."
echo 'Check progress: https://github.com/planetic-labs/plupo/actions/workflows/build.yml'
