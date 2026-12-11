# AeroDeck Lab

Everything that lets AeroDeck be tested without flying.

| Path | What |
|---|---|
| [sitl/](sitl/) | ArduCopter 4.7.3 SITL with the reference airframe's failsafes; `q450-tool sitl` scenarios with pass/fail checks |
| `reference-pilot/fly_keys.py` | the keyboard pilot (Python) that flew the first real hover; the Swift flight loop is a port of it |
| `recordings/make_flight_vectors.py` | runs the reference pilot through 67 modelled situations and writes the recordings Core replays byte for byte |
| `recordings/make_vectors.py` | MAVLink encoding vectors shared by the Python tools and Core |

```bash
python3 -B lab/recordings/make_flight_vectors.py      # then: cd core && swift test
python3 lab/reference-pilot/fly_keys.py --help
```

`fly_keys.py` flies a real aircraft when given one: read its header, keep the propellers off until you have run it in
SITL, and know that STOP (`b`) disarms at any height.
