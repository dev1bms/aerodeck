#!/bin/zsh
# Screenshot of the app in this session's windowless iOS Simulator device, against a fresh fake aircraft.
#   tools/sim_shot.sh NAME bench|hover|flaky|none light|dark [extra launch arguments...]
#   WAIT=seconds before the picture (default 9); FAKE_SECONDS=how long the fake lives (default WAIT+6).
# Writes build/shots/NAME.png.
set -e
cd "$(dirname "$0")/.."
UDID=$(cat build/sim-udid.txt)
NAME=$1; SCENARIO=$2; MODE=$3; shift 3
WAIT=${WAIT:-9}
xcrun simctl terminate "$UDID" dev.q450p1.cockpit >/dev/null 2>&1 || true
xcrun simctl ui "$UDID" appearance "$MODE"
if [ "$SCENARIO" != none ]; then
  ../core/.build/debug/q450-tool fake --scenario "$SCENARIO" --mav-port 15770 --http-port 18090 --seconds "${FAKE_SECONDS:-$((WAIT + 6))}" >/dev/null 2>&1 &
  FAKE_PID=$!
  python3 -c "import time; time.sleep(0.6)"
fi
xcrun simctl launch "$UDID" dev.q450p1.cockpit -demoMAVLinkPort 15770 -demoHTTPPort 18090 -notifications off -linkEnabled YES "$@" >/dev/null
python3 -c "import time; time.sleep($WAIT)"
mkdir -p build/shots
xcrun simctl io "$UDID" screenshot "build/shots/$NAME.png" >/dev/null 2>&1
# Leave nothing behind: the app would keep looking for a fake on these ports and join the next run as a second client.
xcrun simctl terminate "$UDID" dev.q450p1.cockpit >/dev/null 2>&1 || true
# Stop this run's fake (and only it) so that the next run can use the ports.
if [ -n "$FAKE_PID" ]; then kill "$FAKE_PID" 2>/dev/null || true; wait "$FAKE_PID" 2>/dev/null || true; fi
echo "build/shots/$NAME.png"
