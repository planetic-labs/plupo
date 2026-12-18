#!/bin/sh
set -eu
case "${1:-}" in
  ""|--headless|--window) ;;
  *) echo 'Usage: Tests/run.sh [--headless|--window]' >&2; exit 2 ;;
esac
mode=${1:-all}
cd "$(dirname "$0")/.."
output_dir=$(mktemp -d "${TMPDIR:-/tmp}/plupo-tests.XXXXXX")
trap 'rm -rf "$output_dir"' EXIT
if [ "$mode" != --window ]; then
  xcrun swiftc -DPLUPO_STANDALONE_TESTS -parse-as-library -swift-version 5 -default-isolation MainActor \
    Plupo/ShelfOperations.swift Plupo/ShelfItem.swift Plupo/ShelfImageAction.swift Plupo/ShelfColor.swift Plupo/PlupoTemporaryFiles.swift Plupo/ShelfViewModel.swift \
    Plupo/ShelfVisibilityState.swift Plupo/ShelfShortcutSequence.swift Plupo/PreferencesStore.swift Plupo/ShelfPersistence.swift Tests/StackRegressionTests.swift Tests/RegressionTests.swift \
    -o "$output_dir/regression-tests"
  "$output_dir/regression-tests"
  xcrun swiftc -DPLUPO_STANDALONE_TESTS -parse-as-library -swift-version 5 -default-isolation MainActor \
    Plupo/UpdateChecker.swift Tests/UpdateRegressionTests.swift -o "$output_dir/update-tests"
  "$output_dir/update-tests"
  xcrun swiftc -DPLUPO_STANDALONE_TESTS -parse-as-library -swift-version 5 -default-isolation MainActor \
    Plupo/ShelfOperations.swift Plupo/ShelfItem.swift Plupo/PlupoTemporaryFiles.swift Plupo/ShelfExtension.swift Plupo/ExtensionAPI.swift Plupo/ExtensionPackage.swift Plupo/ExtensionRunner.swift Plupo/ExtensionProcess.swift Plupo/ExtensionSettings.swift \
    Plupo/ExtensionCatalog.swift Plupo/ShelfUserAction.swift Tests/ExtensionRegressionTests.swift -o "$output_dir/extension-tests"
  "$output_dir/extension-tests"
fi

if [ "$mode" != --headless ]; then
  set --
  for source in Plupo/*.swift; do
    case "$source" in
      Plupo/PlupoApp.swift) ;;
      *) set -- "$@" "$source" ;;
    esac
  done
  xcrun swiftc -DPLUPO_STANDALONE_TESTS -parse-as-library -swift-version 5 -default-isolation MainActor \
    "$@" Tests/WindowRegressionTests.swift -o "$output_dir/window-tests"
  "$output_dir/window-tests"
fi
