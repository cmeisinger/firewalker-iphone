#!/bin/sh
# Build the app and put it on each iPhone and iPad that is connected to this Mac. Run it again before the 7 days are over
# that a free Apple ID gives: what the app keeps stays there.
set -eu
cd "$(dirname "$0")"

stop() {
    echo "$1" >&2
    exit 1
}

xcodebuild -version >/dev/null 2>&1 || stop "This needs Xcode. If it is installed, open it once, and then run:
    sudo xcode-select -s /Applications/Xcode.app"

# Xcode makes a certificate for each Apple ID. The team is written in it.
team=${TEAM:-$(cat team.txt 2>/dev/null || true)}
if [ -z "$team" ]; then
    team=$(security find-certificate -a -c "Apple Development" -p 2>/dev/null | openssl x509 -noout -subject 2>/dev/null |
        sed -n 's/.*OU *= *\([A-Z0-9]*\).*/\1/p' | head -1)
fi
if [ -z "$team" ]; then
    open Firewalker.xcodeproj
    stop "Xcode does not know your Apple ID yet. It is opening now:
  1. Settings, Accounts: add your Apple ID.
  2. Click Firewalker at the top left, then Signing & Capabilities, and choose your name as the Team.
  3. Run this again. If it stops here again, start it with TEAM=, and the 10 letters and numbers of your team."
fi

list=$(mktemp)
trap 'rm -f "$list"' EXIT
xcrun devicectl list devices --json-output "$list" >/dev/null
devices=$(python3 - "$list" <<'PYTHON'
import json, sys
devices = json.load(open(sys.argv[1]))["result"]["devices"]
for device in devices:
    hardware = device.get("hardwareProperties", {})
    is_there = device.get("connectionProperties", {}).get("tunnelState") != "unavailable"
    if hardware.get("platform") == "iOS" and hardware.get("reality") != "simulated" and is_there:
        print(hardware["udid"])
PYTHON
)
[ -n "$devices" ] || stop "No iPhone or iPad was found. Connect it by cable, unlock it, and tap Trust."

echo "Building. The first time takes a few minutes."
# Building for each one makes Apple allow the app on it.
for device in $devices; do
    xcodebuild build -project Firewalker.xcodeproj -scheme Firewalker -configuration Release -destination "id=$device" \
        -derivedDataPath build/phone -allowProvisioningUpdates DEVELOPMENT_TEAM="$team" -quiet
    xcrun devicectl device install app --device "$device" build/phone/Build/Products/Release-iphoneos/Firewalker.app
    echo "$team" >team.txt
    echo "Firewalker is on $device."
done
echo "If iOS does not open it: Settings, General, VPN & Device Management, and allow your Apple ID."
