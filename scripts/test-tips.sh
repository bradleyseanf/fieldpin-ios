#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

# iOS 26.5 can prompt for a real Apple Account instead of starting a
# local StoreKitTest session. Only use a fresh, compatible simulator.
pair="$(xcrun simctl list runtimes -j | python3 -c '
import json, sys
items = [r for r in json.load(sys.stdin)["runtimes"] if r["isAvailable"] and r["name"].startswith("iOS ")]
version = lambda r: tuple(map(int, r["version"].split(".")))
for runtime in sorted(items, key=version, reverse=True):
    models = [d for d in runtime["supportedDeviceTypes"] if d["name"].startswith("iPhone ")]
    if version(runtime) >= (27, 1) and models:
        print(runtime["identifier"], models[0]["identifier"])
        break
')"
if [[ -z "$pair" ]]; then
  echo '::notice::Local tip tests skipped. Install an iOS 27.1 or later simulator for StoreKit Testing.'
  exit 0
fi
read -r runtime kind <<< "$pair"
device="$(xcrun simctl create 'Fieldpin StoreKit' "$kind" "$runtime")"
cleanup() {
  xcrun simctl shutdown "$device" >/dev/null 2>&1 || true
  xcrun simctl delete "$device"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
xcrun simctl bootstatus "$device" -b
xcodebuild -project Fieldpin.xcodeproj -scheme FieldpinCoffeeTests \
  -derivedDataPath "$PWD/build" -onlyUsePackageVersionsFromResolvedFile -configuration Debug \
  -destination "platform=iOS Simulator,id=$device" -parallel-testing-enabled NO \
  CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- ONLY_ACTIVE_ARCH=YES "$@" test
