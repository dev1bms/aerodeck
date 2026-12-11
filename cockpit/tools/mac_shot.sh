#!/bin/zsh
# Picture of the macOS app's window against a fresh fake aircraft, without bringing the app to the front.
#   tools/mac_shot.sh NAME bench|hover|flaky|none WIDTH HEIGHT [extra launch arguments...]
#   WAIT=seconds before the picture (default 9).
# Writes build/shots/NAME.png (real window capture; needs Screen Recording permission for the calling app)
# and build/shots/NAME-drawn.png (what AppKit draws for the window's content: no permission needed, no title bar).
# Never launches while the keyboard flight program is running: a new window must not take its keys.
set -e
cd "$(dirname "$0")/.."
if pgrep -f "Python.*fly_keys.py" >/dev/null; then echo "fly_keys.py is running: not launching a window"; exit 2; fi
NAME=$1; SCENARIO=$2; WIDTH=$3; HEIGHT=$4; shift 4
WAIT=${WAIT:-9}
APP="${APP:-build/DerivedData/Build/Products/Debug/AeroDeck.app}"
SUPPORT="$HOME/Library/Containers/dev.q450p1.cockpit/Data/Library/Application Support/Q450Cockpit/snapshots"
rm -f "$SUPPORT/$NAME.windowid" "$SUPPORT/$NAME.png"
if [ "$SCENARIO" != none ]; then
  ../core/.build/debug/q450-tool fake --scenario "$SCENARIO" --mav-port 15770 --http-port 18090 --seconds $((WAIT + 12)) >/dev/null 2>&1 &
  FAKE_PID=$!
  python3 -c "import time; time.sleep(0.6)"
fi
open -g -n "$APP" --args -demoMAVLinkPort 15770 -demoHTTPPort 18090 -notifications off -linkEnabled YES \
  -snapshotAfter $((WAIT + 2)) -snapshotWidth "$WIDTH" -snapshotHeight "$HEIGHT" -snapshotName "$NAME" -snapshotQuit 1 "$@"
python3 -c "import time; time.sleep($WAIT)"
mkdir -p build/shots
if [ -f "$SUPPORT/$NAME.windowid" ]; then
  screencapture -x -o -l "$(cat "$SUPPORT/$NAME.windowid")" "build/shots/$NAME.png" 2>&1 || echo "window capture refused"
fi
python3 -c "import time; time.sleep(4)"
[ -f "$SUPPORT/$NAME.png" ] && cp "$SUPPORT/$NAME.png" "build/shots/$NAME-drawn.png"
if [ -n "$FAKE_PID" ]; then kill "$FAKE_PID" 2>/dev/null || true; wait "$FAKE_PID" 2>/dev/null || true; fi
ls build/shots | grep "^$NAME"
