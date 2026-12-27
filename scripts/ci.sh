#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
project=Fieldpin.xcodeproj
build=(xcodebuild -project "$project" -scheme Fieldpin -derivedDataPath "$PWD/build" -onlyUsePackageVersionsFromResolvedFile)

# Use an isolated simulator for the UI checks. It has no accounts or paired
# devices and can be discarded as soon as the test ends.
pair="$(xcrun simctl list runtimes -j | python3 -c '
import json, re, sys
items = [r for r in json.load(sys.stdin)["runtimes"] if r["isAvailable"] and r["name"].startswith("iOS ")]
for runtime in sorted(items, key=lambda r: tuple(map(int, r["version"].split("."))), reverse=True):
    models = [d for d in runtime["supportedDeviceTypes"] if re.fullmatch(r"iPhone [0-9]+ Pro", d["name"])]
    if models:
        print(runtime["identifier"], models[0]["identifier"])
        break
else:
    sys.exit("Install an iOS Simulator runtime with an iPhone Pro device.")
')"
read -r runtime kind <<< "$pair"
device="$(xcrun simctl create "Fieldpin CI" "$kind" "$runtime")"
boot_pid=
cleanup() {
  if [[ -n "$boot_pid" ]]; then
    kill "$boot_pid" 2>/dev/null || true
    wait "$boot_pid" 2>/dev/null || true
  fi
  xcrun simctl shutdown "$device" >/dev/null 2>&1 || true
  xcrun simctl delete "$device"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Overlap the first boot with the unsigned iPhone build. Both must succeed
# before Xcode runs the UI tests on this simulator.
xcrun simctl bootstatus "$device" -b &
boot_pid=$!
"${build[@]}" -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
wait "$boot_pid"
boot_pid=
"${build[@]}" -configuration Debug -destination "platform=iOS Simulator,id=$device" \
  -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- ONLY_ACTIVE_ARCH=NO test
python3 -B scripts/verify.py build/Build/Products/Release-iphoneos/Fieldpin.app \
  build/Build/Products/Debug-iphonesimulator/Fieldpin.app
ditto -c -k --keepParent build/Build/Products/Debug-iphonesimulator/Fieldpin.app build/Fieldpin-Simulator.zip
(cd build && shasum -a 256 Fieldpin-Simulator.zip > SHA256SUMS)
