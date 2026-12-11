# AeroDeck Hardware

Reference airframes that AeroDeck is developed and tested with. One so far.

## Q450-P1 (`q450-p1/`)

A 3D-printed 450 mm quadcopter in X around off-the-shelf parts: Matek F405-HDTE flight controller (ArduCopter 4.7.3),
four A2212 1000 KV motors with 30 A ESCs and 10x4.5 propellers, 3S LiPo, an ESP32-S3 as the Wi-Fi bridge. Parts,
weights and the build: [../builder/](../builder/).

**Status: unproven.** It made short indoor test flights from 7 to 10 December 2026; the bottom plate broke twice
and the first height-hold hover ended when the front-right propeller struck an object. The frame and that motor
are being inspected. Do not take this design as flight-proven.

| Path | What |
|---|---|
| `cad/quad.py` | the whole airframe as one parametric model (CadQuery); every dimension lives in its `Params` dataclass |
| `cad/build_all.py`, `cad/checks.py` | write STEP, STL and `manifest.json`; check bed fit, interference, clearances, weight budget |
| `stl/`, `step/` | the generated parts and the assembly (do not edit by hand: change a parameter and rebuild) |
| `electronics/wiring.py` | the wiring diagram `Q450_wiring.svg` |
| `params/` | the flight controller's full parameter files as flown (2026-12-10) and before levelling (2026-12-08) |
| `vendor/textshape.py` | text outlines for the name plate (HarfBuzz + fontTools + shapely) |

```bash
python3 -m venv .venv && .venv/bin/pip install cadquery==2.5.2 trimesh numpy manifold3d uharfbuzz fonttools shapely
cd hardware/q450-p1/cad && ../../../.venv/bin/python build_all.py && ../../../.venv/bin/python checks.py
```

macOS only as written (the name plate uses the system font Avenir Next). The Bambu Studio project generator used
for printing is not published yet; slice the STL files in your own slicer (PLA or PETG, see the build plan).

## Licence

Everything in this folder is under the CERN Open Hardware Licence Version 2 - Permissive ([LICENSE](LICENSE), SPDX `CERN-OHL-P-2.0`):
you may build, change, sell and share the design, keeping the licence and notices with it. If you make products from it,
their recipients must be able to see those notices (section 4). The source of this design is the `hardware/` folder of
the AeroDeck repository.
The design is unproven (see above): the licence's disclaimer (section 5) means you build and fly it at your own risk.
