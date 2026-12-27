"""Monitor the Connect IQ revision used by Xcode, without changing it in CI."""
import json
from pathlib import Path
import re
import subprocess
import sys

root = Path(__file__).resolve().parents[1]
pin = root / "Fieldpin.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
revision = json.loads(pin.read_text())["pins"][0]["state"]["revision"]
source = "repos/garmin/connectiq-companion-app-sdk-ios/tags?per_page=100"
tags = json.loads(subprocess.check_output(["gh", "api", source], text=True, timeout=30))
stable = {tuple(map(int, item["name"].lstrip("v").split("."))): item["commit"]["sha"]
          for item in tags if re.fullmatch(r"v?[0-9]+\.[0-9]+\.[0-9]+", item["name"])}
if not stable:
    sys.exit("No stable SDK tags found. Check the official Garmin project.")
latest = max(stable)
print("Latest stable Garmin SDK", ".".join(map(str, latest)))
if stable[latest] != revision:
    sys.exit("Review the Garmin SDK pin, regenerate with XcodeGen and update Package.resolved.")
print("Pinned revision is up to date.")
