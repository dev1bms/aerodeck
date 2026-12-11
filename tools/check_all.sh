#!/bin/bash
# Runs on this computer what CI runs (.github/workflows/ci.yml), in the same order, and lists what failed.
#   tools/check_all.sh            everything (on a Mac with Xcode: Core tests and the app builds too)
#   tools/check_all.sh --quick    without Swift and Xcode: privacy scans, Python, recordings, website
# Exit code 1 if a step failed or was skipped.
set -u
cd "$(dirname "$0")/.."
quick=0
[ "${1:-}" = "--quick" ] && quick=1
failed=""

step() {
    local name="$1"; shift
    echo "== $name"
    if "$@"; then echo "   ok"; else echo "   FAILED"; failed="$failed
  - $name"; fi
}

step "privacy scan" python3 tools/privacy_scan.py
step "privacy scan of the whole history" python3 tools/privacy_scan.py --history
step "Python tools compile" python3 -m compileall -q bridge lab analytics doctor builder tools hardware/q450-p1/cad hardware/q450-p1/electronics website
# check_recordings.py compares with the last commit and puts the folder back as committed: never run it over
# uncommitted recordings.
if [ -n "$(git status --porcelain -- core/Tests/AeroDeckCoreTests/Vectors)" ]; then
    echo "== recordings: skipped, core/Tests/AeroDeckCoreTests/Vectors has uncommitted changes (commit them first)"
    failed="$failed
  - recordings (skipped)"
else
    step "recordings match the reference pilot" python3 tools/check_recordings.py
fi
step "website builds" sh -c 'python3 website/build.py > /dev/null && test -s website/dist/index.html'

if [ "$quick" = 0 ]; then
    if command -v swift > /dev/null; then
        step "AeroDeck Core tests" sh -c 'cd core && swift test'
    else
        echo "== AeroDeck Core tests: skipped, no swift"; failed="$failed
  - Core tests (skipped)"
    fi
    if command -v xcodebuild > /dev/null; then
        step "AeroDeck Cockpit for macOS" sh -c 'cd cockpit && xcodebuild build -quiet -project Q450Cockpit.xcodeproj -scheme Q450Cockpit -destination "platform=macOS" -derivedDataPath build/DerivedData'
        step "AeroDeck Cockpit for the iOS simulator" sh -c 'cd cockpit && xcodebuild build -quiet -project Q450Cockpit.xcodeproj -scheme Q450Cockpit -destination "generic/platform=iOS Simulator" -derivedDataPath build/DerivedData CODE_SIGNING_ALLOWED=NO'
    else
        echo "== AeroDeck Cockpit: skipped, no xcodebuild"; failed="$failed
  - Cockpit builds (skipped)"
    fi
fi

if [ -n "$failed" ]; then
    echo "Not passed:$failed"
    exit 1
fi
echo "All checks passed."
