#!/bin/sh
# Test the app in simulators, with Firewalker's pretend pedal.
#
#     tools/test.sh ../firewalker           on an iPhone and an iPad, side by side
#     tools/test.sh ../firewalker iPad      on one of them
#
# It needs Xcode and Rust, and builds the server from the commit that the screens are from, in a folder of its own.
# DEVICE= takes the identifier of a certain simulator, together with iPhone or iPad. TRIES=2 gives a test that fails a
# second try, and says which ones needed it. That is for GitHub's computers, where a simulator can fail to start an app.
# PART=1 and PART=2 each do about half, for two computers: 1 does every other test of the screens, and 2 all that 1 does
# not do. So a test that is added is always in one of them.
set -eu
clone=$(cd "${1:?Say where a clone of Firewalker is.}" && pwd)
kinds=${2:-iPhone iPad}
cd "$(dirname "$0")/.."
commit=$(python3 -c 'import json; print(json.load(open("Web/screens/from.json"))["commit"])')
mkdir -p build
work=$(pwd)/build
if [ ! -d "$work/firewalker" ]; then git clone -q "$clone" "$work/firewalker"; fi
git -C "$work/firewalker" fetch -q "$clone" "$commit" 2>/dev/null || true
git -C "$work/firewalker" checkout -q "$commit"

half=
if [ -n "${PART:-}" ]; then
    case $PART in 1) way=-only-testing ;; 2) way=-skip-testing ;; *) echo "PART is 1 or 2."; exit 1 ;; esac
    for each in $(grep -hoE 'func test[A-Za-z0-9]+' UITests/LiveTests.swift | cut -d' ' -f2 | sort | awk 'NR % 2'); do
        half="$half $way:FirewalkerUITests/LiveTests/$each"
    done
    if [ -z "$half" ]; then echo "There are no tests to share out."; exit 1; fi
fi

# How long each part takes, as GitHub's computers differ a lot.
began=$(date +%s)
took() { echo "$(($(date +%s) - began)) s: $1"; }

# The newest simulator of a kind, unless a certain one is wanted.
simulator() {
    if [ -n "${DEVICE:-}" ]; then echo "$DEVICE"; return; fi
    xcrun simctl list devices available -j | python3 -c '
import json, sys
found = [(system, phone["udid"]) for system, phones in json.load(sys.stdin)["devices"].items() if "iOS" in system
         for phone in phones if phone["name"].startswith(sys.argv[1])]
found.sort(key=lambda each: [int(n) for n in each[0].split("iOS-")[1].split("-")])
print(found[-1][1])' "$1"
}

# A device can take minutes to start on GitHub's computers, so it does that while the rest is built. The tests wait for
# it, as the first one would pay for a device that is still starting.
starting=
for kind in $kinds; do
    device=$(simulator "$kind")
    (xcrun simctl bootstatus "$device" -b >/dev/null && took "$kind: the simulator has started") &
    starting="$starting $!"
done

# The server and the app have nothing to do with each other, so they are built side by side.
(cd "$work/firewalker" && CARGO_TARGET_DIR="$work/server" cargo build --locked --quiet --bins --example pretend_xl &&
    took "the server is built") &
building=$!
xcodebuild build-for-testing -project Firewalker.xcodeproj -scheme Firewalker \
    -destination "generic/platform=iOS Simulator" -derivedDataPath "$work/derived" -quiet
took "the app is built"
wait $building
for each in $starting; do wait "$each"; done
server=$work/server/debug/firewalker
ip=$(ipconfig getifaddr en0 || ipconfig getifaddr en1)

# Test on one kind of device, with three pretend pedals of its own: a test would notice what another one plays.
try_on() (
    kind=$1 open_at=127.0.0.1:$2 closed_at=$ip:$3 full_at=127.0.0.1:$4 controls_at=127.0.0.1:$5
    # The server keeps its passcode beside itself. In a new folder it makes a new one, so the app has to ask again.
    # It is inside the clone, where the server finds the practice set that stands in for Line 6's files.
    pi=$work/firewalker/target/$kind-pi
    rm -rf "$pi"
    mkdir -p "$pi"
    cp "$server" "$pi/firewalker"
    server=$pi/firewalker
    "$server" --simulate --listen "$open_at" >"$work/$kind-open.log" 2>&1 &
    open=$!
    "$server" --simulate --listen "$closed_at" >"$work/$kind-passcode.log" 2>&1 &
    closed=$!
    # This one has presets, and can back them up. Its second port is for what the tests do to the pedal meanwhile.
    "$work/server/debug/examples/pretend_xl" "$4" "$5" >"$work/$kind-presets.log" 2>&1 &
    full=$!
    trap 'kill $open $closed $full 2>/dev/null || true' EXIT
    tries=0
    until curl -fs "http://$open_at/build" >/dev/null && curl -fs "http://$closed_at/build" >/dev/null &&
        curl -fs -H "X-Firewalker: 1" "http://$full_at/presets/0" >/dev/null; do
        tries=$((tries + 1))
        if [ $tries -gt 60 ]; then cat "$work/$kind-open.log"; echo "$kind: no pretend pedal"; exit 1; fi
        sleep 0.5
    done
    passcode=$(sed -n 's/^Passcode for phones: //p' "$work/$kind-passcode.log")
    device=$(simulator "$kind")
    result=$work/$kind.xcresult
    rm -rf "$result"
    passed=0
    again=
    if [ "${TRIES:-1}" -gt 1 ]; then again="-retry-tests-on-failure -test-iterations $TRIES"; fi
    # shellcheck disable=SC2086 # $again and $half are several words, or none
    TEST_RUNNER_PI="$open_at" TEST_RUNNER_PI_WITH_PRESETS="$full_at" TEST_RUNNER_PI_WITH_PASSCODE="$closed_at" TEST_RUNNER_PASSCODE="$passcode" \
        TEST_RUNNER_CONTROLS="$controls_at" \
        xcodebuild test-without-building -project Firewalker.xcodeproj -scheme Firewalker -destination "id=$device" \
        -derivedDataPath "$work/derived" -resultBundlePath "$result" $again $half -quiet >"$work/$kind.log" 2>&1 || passed=$?
    took "$kind: the tests have ended"
    if [ $passed -eq 0 ]; then
        xcrun xcresulttool get test-results tests --path "$result" | python3 -c '
import json, sys
def look(node):
    tries = [child for child in node.get("children", []) if child.get("nodeType") == "Repetition"]
    for each in tries:
        why = [child["name"] for child in each.get("children", []) if child.get("nodeType") == "Failure Message"]
        if each.get("result") == "Failed":
            print(sys.argv[1] + ": " + node["name"] + " needed another try: " + "; ".join(why))
    for child in node.get("children", []): look(child)
for node in json.load(sys.stdin)["testNodes"]: look(node)' "$kind"
        echo "$kind: all tests passed"
        exit 0
    fi
    # Xcode only names the tests that failed. This says why.
    echo "$kind: failed"
    xcrun xcresulttool get test-results summary --path "$result" | grep -E '"(failureText|testName)"' || tail -40 "$work/$kind.log"
    exit $passed
)

running=
port=8191
for kind in $kinds; do
    try_on "$kind" $port $((port + 1)) $((port + 2)) $((port + 3)) &
    running="$running $!"
    port=$((port + 4))
done
failed=0
for each in $running; do wait "$each" || failed=1; done
exit $failed
