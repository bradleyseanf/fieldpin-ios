#!/bin/bash
set -euo pipefail
tests="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$tests/../.." && pwd)"
temp="$(mktemp -d)"
trap 'rm -rf "$temp"' EXIT
compiler=(xcrun --sdk macosx swiftc -sdk "$(xcrun --sdk macosx --show-sdk-path)" -swift-version 5 -strict-concurrency=complete)

# Local sources only. Link the real codec and feed, without simulator or radio SDK.
"${compiler[@]}" -emit-library -static -emit-module -module-name FieldpinKit \
    -emit-module-path "$temp/FieldpinKit.swiftmodule" "$root"/Kit/Sources/FieldpinKit/*.swift \
    -o "$temp/libFieldpinKit.a"

# Swift grants same-file extensions access to private state. Await each exact
# encoder task without sleeping or adding testing hooks to the shipping app.
cat "$root/Fieldpin/Camera/FinderLink.swift" "$tests/Probe.swift" > "$temp/FinderLink.swift"
"${compiler[@]}" -parse-as-library -I "$temp" -L "$temp" -lFieldpinKit \
    "$temp/FinderLink.swift" "$tests/Main.swift" -o "$temp/check"
"$temp/check"
