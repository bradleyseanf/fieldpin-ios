#!/bin/bash
set -euo pipefail

if [[ $# != 0 ]]; then
    echo 'Usage: bash Tests/MovieLifecycle/run.sh' >&2
    exit 2
fi
tests="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$tests/../.." && pwd)"
camera="$root/Fieldpin/Camera"
temp="$(mktemp -d "$tests/check.XXXXXX")"
trap 'rm -rf "$temp"' EXIT

# Build the repository's own Kit without fetching packages or linking the watch SDK.
compiler=(xcrun --sdk macosx swiftc -sdk "$(xcrun --sdk macosx --show-sdk-path)" -swift-version 5 -strict-concurrency=complete)
"${compiler[@]}" -emit-module -emit-library -static -module-name FieldpinKit \
    -emit-module-path "$temp/FieldpinKit.swiftmodule" "$root"/Kit/Sources/FieldpinKit/*.swift \
    -o "$temp/libFieldpinKit.a"

# Keep the actual model and link. The test double supplies the camera and Photos types.
sed '/^import AVFoundation$/d; /^import Photos$/d' "$camera/CameraModel.swift" > "$temp/CameraModel.swift"
if grep -Eq 'import +(AVFoundation|Photos|UIKit|ConnectIQ)' "$temp/CameraModel.swift" "$camera/FinderLink.swift"; then
    echo 'Check the camera fixture for an unexpected platform dependency.' >&2
    exit 2
fi
"${compiler[@]}" -parse-as-library -I "$temp" -L "$temp" -lFieldpinKit \
    "$temp/CameraModel.swift" "$camera/FinderLink.swift" "$tests/Fakes.swift" "$tests/Main.swift" -o "$temp/run"
"$temp/run"
