#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
build=(xcodebuild -project Fieldpin.xcodeproj -scheme Fieldpin -derivedDataPath "$PWD/build" -onlyUsePackageVersionsFromResolvedFile)
"${build[@]}" -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
"${build[@]}" -configuration Debug -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- build-for-testing
ditto -c -k --keepParent build/Build/Products/Debug-iphonesimulator/Fieldpin.app build/Fieldpin-Simulator.zip
