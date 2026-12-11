# AeroDeck Lab: ArduPilot SITL

ArduCopter's own software-in-the-loop simulator, started with the failsafe and pilot settings of the reference
airframe, and driven by AeroDeck's code.

## Build SITL once (outside this repository)

```bash
git clone https://github.com/ArduPilot/ardupilot.git ~/ardupilot
cd ~/ardupilot
git checkout Copter-4.7.3 && git submodule update --init --recursive
Tools/environment_install/install-prereqs-mac.sh          # see ArduPilot's own guide for your system
LDFLAGS="-Wl,-no_fixup_chains" ./waf configure --board sitl    # the LDFLAGS are needed with Xcode 27
./waf copter
```

Another location: `export ARDUPILOT=/path/to/ardupilot`.

## Run

```bash
cd core && swift build && cd ..
lab/sitl/sitl_run.sh nogps                                   # terminal 1: SITL on 127.0.0.1:5760, no GPS (indoors)
core/.build/debug/q450-tool sitl --upstream 5760 --out lab/out/run1 --only ceiling   # terminal 2
```

`q450-tool sitl` flies the app's own code (read-only session, flight permit, flight loop) through a stand-in for
the bridge and checks what the simulated aircraft really did. Each run writes `transcript.txt`, `truth.csv`
(10 rows a second), `verdict.txt`, the flight logs and the outbound log. Scenario groups for `--only`: `flight`, `stop`,
`linkcut`, `focus`, `maxtime`, `stabilize`, `dry`, `groundcut`, `intruder`, `quit`, `tcp`, `indoor`, `fence`, `outdoor`,
`ceiling`, `estimate`, `direct`, `fall`, `smooth` and more (`q450-tool` without arguments lists them).

The app against SITL:

```bash
core/.build/debug/q450-tool relay      # the stand-in bridge alone; kill -USR1 <pid> cuts the link
open cockpit/build/DerivedData/Build/Products/Debug/AeroDeck.app --args -demoMAVLinkPort 15761 -demoHTTPPort 18081 -demoUDPPort 14551 -screen fly
```

## Notes

- `sitl_run.sh` copies only the settings that decide what the aircraft does by itself (failsafes, pilot limits,
  modes) from `hardware/q450-p1/params/`; `Q450_PARAMS=file` uses another airframe's parameter file, `SITL_EXTRA=file`
  adds one more file loaded last. SITL memory and logs go to `~/ardupilot-logs/` (`SITL_WORK` to change).
- SITL's default parameters set `SIM_BARO_RND 0`: give the simulated barometer noise before judging heights.
- SITL is a generic quadcopter: compare behaviours, do not read its numbers as a prediction for your aircraft.
- `sitl_stage2.py` reruns the stage-2 failsafe study (writes to `lab/out/sitl_stage2`, or `STAGE2_OUT`).
