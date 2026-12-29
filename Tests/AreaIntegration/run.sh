#!/bin/bash
set -euo pipefail
tests="$(cd "$(dirname "$0")" && pwd)"
project="${1:-$tests/../..}"
kit="$project/Kit/Sources/FieldpinKit"
model="$project/Fieldpin/Routes/AreaModel.swift"
policy="$kit/AreaRefresh.swift"
if [[ $# -gt 1 || ! -f "$model" || ! -f "$policy" ]]; then
    echo "Usage: bash $0 [path/to/fieldpin-ios]" >&2
    exit 2
fi
tmp="$(mktemp -d "$tests/check.XXXXXX")"
trap 'rm -r "$tmp"' EXIT
sed '/^import CoreLocation$/d; /^import FieldpinKit$/d; s/^import SwiftUI$/import Foundation/; s/URL\.applicationSupportDirectory/Fixture.root/g; s/FileManager\.default/TestFiles.default/g' "$model" > "$tmp/Subject.swift"
sed '/^public enum NearbyMaps/,$d' "$kit/AreaGrid.swift" > "$tmp/AreaGrid.swift"
cp "$policy" "$tmp/AreaRefresh.swift"
for file in Trail GPX MapDetail OSMReader NearbyArea VectorTile Packet RouteOffer MapStart MapNames; do
    cp "$kit/$file.swift" "$tmp/$file.swift"
done
main=("$tests/Main.swift" "$tests/Workout.swift")
flags=(-swift-version 5 -strict-concurrency=complete)
if [[ "${AREA_STRICT:-0}" == 1 ]]; then flags+=(-warnings-as-errors); fi
if [[ -n "${BOUNDARY_FAKES:-}" ]]; then
    # Optional cross-check with the real AreaBoundary and just the CLMonitor
    # actor fake from the lower-level boundary suite.
    main=("$tests/Combined.swift")
    flags+=(-D TEST_REAL_BOUNDARY)
    sed '/^import CoreLocation$/d; /^import UIKit$/d; s/URL\.applicationSupportDirectory/Fixture.root/g' \
        "$project/Fieldpin/Routes/AreaBoundary.swift" > "$tmp/Boundary.swift"
    {
        echo 'import Foundation'
        sed -n '/^protocol CLCondition:/,$p' "$BOUNDARY_FAKES"
    } > "$tmp/Monitor.swift"
    grep -Fq 'Fixture.root' "$tmp/Boundary.swift" || exit 2
    grep -Fq 'actor CLMonitor' "$tmp/Monitor.swift" || exit 2
fi
if ! grep -Fq 'Fixture.root' "$tmp/Subject.swift" ||
    ! grep -Fq 'TestFiles.default' "$tmp/Subject.swift" ||
    grep -Eq 'import +(CoreLocation|UIKit)|applicationSupportDirectory|URLSession|PrivateHTTP|UserDefaults|NSHomeDirectory|^public enum NearbyMaps' "$tmp"/*.swift; then
    echo "A platform or network dependency is outside the temporary fixture." >&2
    exit 2
fi
xcrun --sdk macosx swiftc -parse-as-library -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
    "${flags[@]}" "$tmp"/*.swift "$tests/Fakes.swift" "${main[@]}" -o "$tmp/run"
scenarios=(
    legacy disabledMarker switch firstPermission noGrant backgroundSuccess disconnected
    movementWhileLocked movementCoarse movementOptOut movementPermission autoHandshake
    foregroundVisit backgroundPoll providerError invalidData storageFailure revoke precision
    refreshRevoked turnOff remove differentWatch expired noBackgroundTime uncertain inside
    cooldown noFix lockedRestore alreadyUnlockedOnce missingWatch corrupt enableDiskFailure
    optOutDiskFailure whenInUseHidden whenInUseInactiveCommit staleExpiration
    keyMissing keyMismatch keyUnavailable keySaveFailure keyDeleteFailure
    newMap protection boundDifferent oldReceipt keyLocked duringEstimate
    transferSuccess transferFailure expiredFix revokedFix offDuringFix forgetDuringFix
    outOfOrder failMonitor lateReceipt doubleFailure keyNilLocked keyMismatchLocked
    keyErrorPersists protectedMissing preferenceAlert manualRetry
    workoutDefault workoutOn workoutOnly workoutEarly workoutUnshared workoutPeer workoutReceipt
    workoutCancel workoutStale workoutReplace workoutForgetBeforeArea workoutLegacy
    workoutOldWatch workoutLocked workoutKeyRead workoutKeySave workoutDisk
    workoutDisableDisk workoutDisableKey workoutDisableBoth workoutOffline
    workoutRefresh workoutManualRemove workoutNoWatch workoutLockedForget
    workoutRevokeRetry workoutReplaceWithoutMap
)
if [[ -n "${BOUNDARY_FAKES:-}" ]]; then
    scenarios=(neverEnabled coldDisable freshExit keyAfterUnlock staleExit movementBeforeUnlock rebind
               disableDuringAdd revokeThenRestore failThenResume stopDuringFix workoutDuringRefresh)
fi
failed=0
for scenario in "${scenarios[@]}"; do
    if ! "$tmp/run" "$scenario"; then failed=$((failed+1)); fi
done
printf '%d of %d scenarios passed.\n' "$((${#scenarios[@]}-failed))" "${#scenarios[@]}"
exit "$failed"
