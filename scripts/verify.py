"""Check the shipped sources, or additionally an assembled app. Needs only Python 3."""
from datetime import date
import json
from pathlib import Path
import plistlib
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "Fieldpin"
PROJECT = ROOT / "Fieldpin.xcodeproj"


def require(condition, message):
    if not condition:
        sys.exit(message)


def read_plist(file):
    with file.open("rb") as data:
        return plistlib.load(data)


def versions():
    spec = (ROOT / "project.yml").read_text()
    pbx = (PROJECT / "project.pbxproj").read_text()
    fields = {}
    for key, pattern in (
        ("MARKETING_VERSION", r"\d+\.\d+\.\d+"),
        ("CURRENT_PROJECT_VERSION", r"[1-9]\d*"),
        ("FIELDPIN_BUILD_DATE", r"\d{4}-\d\d-\d\d"),
    ):
        hits = re.findall(r'^\s*' + key + r': "(' + pattern + r')"\s*$', spec, re.MULTILINE)
        require(len(hits) == 1, "Check project.yml field " + key)
        values = re.findall(r'^\s*' + key + r' = "?([^";]+)"?;', pbx, re.MULTILINE)
        require(len(values) == 2 and set(values) == {hits[0]}, "Regenerate Xcode settings for " + key)
        fields[key] = hits[0]
    date.fromisoformat(fields["FIELDPIN_BUILD_DATE"])
    return fields


def check_intent_strings(values):
    # ITMS-90626 can reject a build after the upload itself succeeds.
    require(values and all(not re.search(r"\biphone\b", v, re.IGNORECASE) for v in values),
            "Check the camera shortcut text for device names (ITMS-90626).")


def check_intent_metadata(bundle):
    path = bundle / "Metadata.appintents/extract.actionsdata"
    require(path.is_file(), "Camera shortcut metadata is missing.")
    data = json.loads(path.read_bytes())

    def strings(value):
        if isinstance(value, dict):
            for key, child in value.items():
                if key == "key" and isinstance(child, str):
                    yield child
                else:
                    yield from strings(child)
        elif isinstance(value, list):
            for child in value:
                yield from strings(child)

    check_intent_strings(list(strings(data)))


def source():
    settings = versions()
    shortcut = (APP / "Camera/OpenCamera.swift").read_text()
    check_intent_strings(re.findall(r'IntentDescription\(\s*"([^"]+)"', shortcut))
    info = read_plist(APP / "Info.plist")
    manifest = read_plist(APP / "PrivacyInfo.xcprivacy")
    require(not manifest["NSPrivacyTracking"] and not manifest["NSPrivacyTrackingDomains"], "Review tracking.")
    require(info["NSAppTransportSecurity"] == {"NSAllowsLocalNetworking": True}, "Review transport policy.")
    require(info["UIBackgroundModes"] == ["bluetooth-central"], "Unexpected background mode.")
    keys = {k[2:-16] for k in info if k.startswith("NS") and k.endswith("UsageDescription") and info[k].strip()}
    require(keys == {"BluetoothAlways", "LocationWhenInUse", "LocationAlwaysAndWhenInUse", "Camera", "PhotoLibraryAdd", "Microphone",
                     "LocalNetwork"}, "Review permissions and their explanations.")
    schemes = {s for item in info["CFBundleURLTypes"] for s in item["CFBundleURLSchemes"]}
    require(schemes == {"fieldpin-ciq", "com.bradleyseanf.fieldpin"}, "Review callback schemes.")
    pin = PROJECT / "project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
    dependencies = json.loads(pin.read_text())["pins"]
    require(len(dependencies) == 1 and dependencies[0]["location"] ==
            "https://github.com/garmin/connectiq-companion-app-sdk-ios.git", "Review remote dependencies.")
    revision = dependencies[0]["state"]["revision"]
    require(re.fullmatch("[0-9a-f]{40}", revision) and revision in (ROOT / "project.yml").read_text()
            and revision in (PROJECT / "project.pbxproj").read_text(), "Pin the same Garmin SDK in both projects.")
    require("FIELD_RADIO_CHECK" not in (PROJECT / "project.pbxproj").read_text(),
            "Keep on-device diagnostics out of published settings.")
    return settings


def bundle(path, settings):
    require(path.is_dir() and path.name == "Fieldpin.app", "Supply the built app.")
    check_intent_metadata(path)
    info = read_plist(path / "Info.plist")
    require(info["CFBundleIdentifier"] == "com.bradleyseanf.fieldpin", "Unexpected application.")
    require(info["CFBundleShortVersionString"] == settings["MARKETING_VERSION"]
            and info["CFBundleVersion"] == settings["CURRENT_PROJECT_VERSION"]
            and info["FieldpinBuildDate"] == settings["FIELDPIN_BUILD_DATE"], "Different build metadata.")
    require(read_plist(path / "PrivacyInfo.xcprivacy") == read_plist(APP / "PrivacyInfo.xcprivacy"),
            "Missing or different privacy manifest.")
    require((path / "Gabarito.ttf").is_file() and (path / "Assets.car").is_file(), "Check art and font.")
    forbidden = {".p8", ".key", ".p12", ".mobileprovision", ".cer", ".der", ".gpx", ".log", ".heic",
                 ".mov", ".token", ".xcconfig", ".env", ".pem", ".storekit", ".xctest"}
    for item in path.rglob("*"):
        require(item.suffix.lower() not in forbidden and item.name not in
                {"Reservoir.json", "area.json", "FieldpinRadio.txt", "PreviewCounts.txt", "PreviewDelivery.txt", ".env"}, "Unexpected file in CI bundle.")


if __name__ == "__main__":
    values = source()
    for arg in sys.argv[1:]:
        bundle(Path(arg), values)
    print("Verified project settings and", len(sys.argv) - 1, "CI app bundles.")
