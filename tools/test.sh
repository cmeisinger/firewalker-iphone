#!/bin/sh
# Test the app in a simulator, with Firewalker's pretend pedal.
#
#     tools/test.sh ../firewalker
#
# It needs Xcode and Rust, and builds the server from the commit that the screens are from, in a folder of its own.
set -eu
clone=$(cd "${1:?Say where a clone of Firewalker is.}" && pwd)
cd "$(dirname "$0")/.."
commit=$(python3 -c 'import json; print(json.load(open("Web/screens/from.json"))["commit"])')
mkdir -p build
work=$(pwd)/build
if [ ! -d "$work/firewalker" ]; then git clone -q "$clone" "$work/firewalker"; fi
git -C "$work/firewalker" fetch -q "$clone" "$commit" 2>/dev/null || true
git -C "$work/firewalker" checkout -q "$commit"
(cd "$work/firewalker" && CARGO_TARGET_DIR="$work/server" cargo build --locked --quiet)
server=$work/server/debug/firewalker

ip=$(ipconfig getifaddr en0 || ipconfig getifaddr en1)
"$server" --simulate --listen 127.0.0.1:8191 >"$work/open.log" 2>&1 &
open=$!
"$server" --simulate --listen "$ip:8192" >"$work/passcode.log" 2>&1 &
closed=$!
trap 'kill $open $closed 2>/dev/null || true' EXIT
tries=0
until curl -fs http://127.0.0.1:8191/build >/dev/null && curl -fs "http://$ip:8192/build" >/dev/null; do
    tries=$((tries + 1))
    if [ $tries -gt 60 ]; then cat "$work/open.log" "$work/passcode.log"; exit 1; fi
    sleep 0.5
done
passcode=$(sed -n 's/^Passcode for phones: //p' "$work/passcode.log")

phone=${PHONE:-$(xcrun simctl list devices available -j | python3 -c '
import json, sys
found = [(system, phone["udid"]) for system, phones in json.load(sys.stdin)["devices"].items() if "iOS" in system
         for phone in phones if phone["name"].startswith("iPhone")]
found.sort(key=lambda each: [int(n) for n in each[0].split("iOS-")[1].split("-")])
print(found[-1][1])')}
rm -rf "$work/result.xcresult"
# A phone that is still starting is slow, and the first test would pay for that.
xcrun simctl bootstatus "$phone" -b >/dev/null
passed=0
TEST_RUNNER_PI=127.0.0.1:8191 TEST_RUNNER_PI_WITH_PASSCODE="$ip:8192" TEST_RUNNER_PASSCODE="$passcode" \
    xcodebuild test -project Firewalker.xcodeproj -scheme Firewalker -destination "id=$phone" \
    -derivedDataPath "$work/derived" -resultBundlePath "$work/result.xcresult" -quiet || passed=$?
if [ $passed -ne 0 ]; then
    # Xcode only names the tests that failed. This says why.
    xcrun xcresulttool get test-results summary --path "$work/result.xcresult" | grep -E '"(failureText|testName)"' || true
    cat "$work/open.log" "$work/passcode.log" | sed 's/^Passcode for phones: .*/Passcode for phones: (left out)/'
fi
exit $passed
