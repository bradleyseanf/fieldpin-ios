#!/bin/bash
# Run from any directory. Use a full Xcode installation with iOS 17+ SDKs.
set -euo pipefail
tests="$(cd "$(dirname "$0")" && pwd)"
source_file="${1:-$tests/../../Fieldpin/Routes/AreaBoundary.swift}"
if [[ $# -gt 1 || ! -f "$source_file" ]]; then
    echo "Usage: bash $0 [path/to/AreaBoundary.swift]" >&2
    exit 2
fi
if ! xcrun --sdk iphoneos --show-sdk-path >/dev/null 2>&1; then
    if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
        export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
    else
        echo "Select full Xcode with DEVELOPER_DIR before running the boundary tests." >&2
        exit 2
    fi
fi
tmp="$(mktemp -d "$tests/check.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
flags=(-swift-version 5)
if [[ "${BOUNDARY_STRICT:-0}" == 1 ]]; then
    flags+=(-strict-concurrency=complete -warnings-as-errors)
fi
# First validate the real, unmodified production file using Apple's SDK.
xcrun --sdk iphoneos swiftc -typecheck -sdk "$(xcrun --sdk iphoneos --show-sdk-path)" \
    -target arm64-apple-ios17.0 "${flags[@]}" "$source_file"
# Run the same implementation on the host Mac with stub platform types.
# Refuse to run if the imports or the marker path escape this fixture.
sed '/^import CoreLocation$/d; /^import UIKit$/d; s/URL\.applicationSupportDirectory/Fixture.directory/g' \
    "$source_file" > "$tmp/Subject.swift"
if ! grep -Fq 'Fixture.directory' "$tmp/Subject.swift" ||
    grep -Eq 'import +(CoreLocation|UIKit)|applicationSupportDirectory|UserDefaults|NSHomeDirectory' "$tmp/Subject.swift"; then
    echo "The platform imports or storage path changed. Update the isolated fixture before running." >&2
    exit 2
fi
xcrun --sdk macosx swiftc -parse-as-library -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
    "${flags[@]}" "$tmp/Subject.swift" "$tests/Fakes.swift" "$tests/Main.swift" -o "$tmp/run"
# Each fresh process gets an independent process-wide monitor and test folder.
for scenario in disabled invalid relaunch stale rapid disableDuringAdd disableDuringRead \
                coldStop lockedCancel failure lostRecord swappedCallbacks resumeDuringReplace \
                edge callbackStop streamFailure arrivesDuringRead revoked markerFailure; do
    "$tmp/run" "$scenario"
done
