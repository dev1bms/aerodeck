#!/bin/zsh
# Stage A3.3: starts ArduPilot SITL (ArduCopter 4.7.3, built in ~/ardupilot, OUTSIDE this project) with the
# failsafe and pilot settings of the real Q450-P1.
#   lab/sitl/sitl_run.sh [gps|nogps]        default: nogps (as indoors: no GPS fix, so a lost link means LAND)
# Everything SITL writes (eeprom.bin, logs, terrain) goes to ~/ardupilot-logs/a33-<gps|nogps>.
#   SITL_EXTRA=FILE adds one more parameter file, loaded last.
# It listens on 127.0.0.1:5760 and waits for the stand-in bridge (q450-tool relay / q450-tool sitl). Ctrl-C stops it.
set -e
MODE=${1:-nogps}
ROOT=${ARDUPILOT:-$HOME/ardupilot}
BIN="$ROOT/build/sitl/bin/arducopter"
[ -x "$BIN" ] || { echo "no SITL build at $BIN"; exit 2; }
HERE="$(cd "$(dirname "$0")/../../hardware/q450-p1" && pwd)"   # the reference airframe
SNAPSHOT="${Q450_PARAMS:-$HERE/params/q450-p1_2026-12-10.param}"   # Q450_PARAMS: another airframe's file
# SITL_WORK: another folder for its memory (stage A4 writes safety settings there, not into the A3.3 runs).
WORK="${SITL_WORK:-$HOME/ardupilot-logs/a33-$MODE}"
mkdir -p "$WORK"
# The settings that decide what the aircraft does by itself, copied from the newest parameter snapshot of the
# real aircraft; nothing of its hardware (sensors, outputs, calibration).
python3 - "$SNAPSHOT" "$WORK/q450.parm" "$MODE" <<'PY'
import re, sys
keep = re.compile(r"^(FS_|RC_OVERRIDE_TIME$|RC_OPTIONS$|RC_FS_TIMEOUT$|RTL_|LAND_|DISARM_DELAY$|ARMING_NEED_LOC$|ARMING_OPTIONS$|ARMING_RUDDER$"
                  r"|ATC_ANGLE_MAX$|PILOT_|THR_DZ$|TKOFF_|FLTMODE|MAV_GCS_SYSID|BATT_LOW_|BATT_CRT_|BATT_FS_|RC[1-4]_(MIN|MAX|TRIM|DZ)$|EK3_SRC1_)")
out = ["# from " + sys.argv[1].split("/")[-1]]
for line in open(sys.argv[1]):
    parts = line.strip().split(",")
    if len(parts) >= 2 and keep.match(parts[0]): out.append(f"{parts[0]} {parts[1]}")
out += ["# the simulator", "SIM_RC_FAIL 1", "SIM_BATT_VOLTAGE 12.4", "SIM_SPEEDUP 1"]   # no RC receiver, as on the aircraft
if sys.argv[3] == "nogps": out.append("SIM_GPS1_ENABLE 0")
open(sys.argv[2], "w").write("\n".join(out) + "\n")
print(f"{len(out) - 5} settings of the aircraft -> {sys.argv[2]}")
PY
cd "$WORK"
# SITL_EXTRA: one more parameter file loaded last (B29: the proposed values, tried here before the aircraft).
exec "$BIN" -w --model quad --speedup 1 -I0 --defaults "$ROOT/Tools/autotest/default_params/copter.parm,$WORK/q450.parm${SITL_EXTRA:+,$SITL_EXTRA}"
