# Q450-P1 build plan

Companion to `BRIEF.md` (verbatim, never edited). Numbers are marked **measured** (by a tool in this
project), **stated** (manufacturer or listing) or **estimated** (calculated or typical, not measured).

## 1. What is being built

A quad-X multirotor, 450 mm motor to motor, 10x4.5 propellers, 3S battery carried inside the frame,
flight controller and Wi-Fi bridge on top under a canopy.

```
Mac (QGroundControl / our Python tool, gamepad)
   |  MAVLink over UDP, home Wi-Fi
ESP32-S3 on the drone (transparent UDP <-> UART bridge)
   |  MAVLink, UART
Matek F405-HDTE running ArduCopter  -- gyro/accel, barometer, attitude control, failsafes
   |  PWM x4
4 x 30 A ESC -> 4 x A2212 1000 KV -> 4 x 1045 propeller
```

Later stages named in the brief keep the same protocol: a cellular modem replaces the Wi-Fi hop
(MAVLink over the internet), a GPS + compass gives position hold and autonomous flight, a camera is added.

## 2. Will it lift off?

| Item | Mass | Source |
|---|---|---|
| Zeee 3S 8000 mAh hard case | 493 g | stated ("approximately", +-15 g) |
| 4 x motor + ESC + one propeller | ~400 g | estimated from the kit's 110 g listing weight (two propellers per kit) |
| Matek F405-HDTE | 7 g | stated (mateksys.com) |
| ESP32-S3 DevKitC | ~10 g | estimated (listing: 60 g for 5 with packaging) |
| Printed frame | 351 g | measured by slicing (`bambu/slice_summary.json`): arms 4 x 48.8, bottom plate v2 74.0 (the first one 45.6, D31), top plate 53.3, canopy 28.1; payload hook about 3 g more when fitted |
| Screws and nuts | ~30 g | estimated |
| Power wires, plugs, straps, ties | ~80 g | estimated |
| **All-up** | **~1370 g** | to be weighed in phase 4 (1340 g with the first bottom plate) |

- **Thrust:** no test of this exact kit was found (searched 2026-12-04). Sellers quote roughly 700 to
  850 g per A2212 1000 KV with a 1045 propeller on 3S; none of that is measured here. Planning
  floor 700 g x 4 = 2800 g, so thrust-to-weight is about **2.0** (2.5 if the motors reach 850 g; 2.1 before the 74 g bottom plate). A
  multirotor needs about 2 to fly comfortably: it should lift off and hover near half throttle,
  with little reserve for aggressive flying. One motor is measured on a kitchen scale in phase 4
  before any flight.
- **Hover power (estimated):** ideal induced power at 1340 g with four 254 mm discs is 17 W per
  rotor (momentum theory). With an assumed overall efficiency of 0.35 to 0.45 (propeller x motor x
  ESC) that is 150 to 200 W, i.e. **14 to 18 A** from the battery, and **about 20 to 25 minutes** of hover on
  80 % of the 8 Ah. Calculated, not measured.
- **Electrical limits (stated):** ESC 30 A continuous each; flight controller input 9 to 60 V, so a 3S
  pack (12.6 V full, 9.9 V at 3.3 V per cell) sits at the very bottom of its range: land at 10.5 V.
  The F405-HDTE has no current sensor and does not distribute power: a hand-made harness feeds the
  four ESCs and the controller reads voltage only.

## 3. Phases and acceptance criteria

| # | Phase | Done when |
|---|---|---|
| 0 | Inventory and feasibility | Hardware facts read from the makers' pages; questions answered; budget above; shopping list below. **Done 2026-12-04.** |
| 1 | Frame CAD and print files | Every part valid and watertight; fits the 256 mm bed; no interference; propeller, battery and canopy clearances pass (`validation/checks.json`); both 3MF projects slice without error; renders reviewed. **Done 2026-12-04.** |
| 1b | Printed fit test and frame | Belal prints the two coupons (35 min, 8 g) and answers the list in section 5; dimensions corrected if needed; arms, plates and canopy printed; frame assembled dry with the real parts. |
| 2 | Wiring and power | Wiring diagram written against a photo of the real F405-HDTE pads (**done 2026-12-04**: `docs/WIRING.md`, `electronics/Q450_wiring.svg`); harness soldered; no short and correct polarity measured with the multimeter before the battery is ever plugged in; controller and ESP32 power up. |
| 3 | Firmware and ground software | ArduCopter (`MatekF405-TE`) on the controller; ESP32-S3 bridge firmware; Mac sees attitude and battery voltage over Wi-Fi; gamepad moves the RC channels; link loss triggers the failsafe on the bench. |
| 4 | Bench tests, **no propellers** | Motor order and spin direction correct; ESCs calibrated; Wi-Fi cut stops the motors; one motor's thrust measured on a scale; all-up weight measured; budget in section 2 updated with measured values. |
| 5 | First tethered hover | Outdoors, tethered, clear of people: lift-off and a hover of at least 30 s in Stabilize, then AltHold; log reviewed; hover throttle and battery sag reported. |
| later | GPS + compass, cellular link, camera | Separate phases after the prototype flies. |

## 4. Parts

**On hand (confirmed by Belal 2026-12-04):** 4 motor kits, battery, flight controller, 5 ESP32-S3
boards, LiPo balance charger, soldering iron, multimeter, 12-14 AWG silicone wire, PS/Xbox gamepad,
PLA Basic (black, Jade White, blue, green, maroon), PETG Basic red.

**To buy before assembly (small items):**

| Item | Quantity | Why |
|---|---|---|
| M3 socket-head screws: M3x8, M3x10, M3x16 | 20, 16, 4 (an assortment box 6-30 mm covers it) | motors + canopy, arms, flight controller. Cylinder (allen, DIN 912) heads: the printed counterbores are flat. Motor screws exactly 8 mm: 12 mm would go 7 mm into the motor, towards the windings. Canopy screws 8 mm, 10 at most: 12 mm would reach the battery. Arms accept 10 or 12 mm. (2026-12-05: the flight-controller length is set in phase 2 with the real grommets; the gap under the top plate is 5.5 mm, so M3x16 probably reaches the battery: see `ASSEMBLY.md`.) |
| M3 nuts, self-locking if possible, and M3 washers | 28 nuts, 16 washers | arm nut slots take plain or self-locking nuts |
| Male T-plug (Deans) connectors | 2 pairs | the battery has a T-plug; the harness needs the mating half. Pre-soldered male + female pigtails (soldering a bare T-plug melts its housing). Chosen 2026-12-05: elechawk, 3 pairs with 12 AWG pigtails, seller rating "55 A continuous" (the 14 AWG version is rated 25 A); the listing's details table says "XT60", but its product photo shows red T-plug housings with flat blades, 3 male + 3 female (checked 2026-12-05); hover estimate 14-18 A, short full-throttle peaks higher; feel the plug after the first flights (warm is fine, hot is not) |
| Battery straps 20 x 250-300 mm | 2 | hold the battery on the bottom plate |
| Cable ties 2.5 x 150 mm, heat-shrink tube | a bag each | ESCs on the arms, insulation of the harness joints |
| USB-A to USB-C cable (or a hub with a USB-A port) | 1 | Matek states that a C-to-C cable cannot power the board |
| Thin silicone wire 20-24 AWG, red and black | 1 m each | controller power lead; the 12-14 AWG wire is too thick for its pads |
| Female-female jumper wires | 4 | ESP32 to flight controller |

**Required before the first power-up (expert review 2026-12-05, `EXPERT_REVIEW_RESPONSE.md`):**
low-ESR capacitor 1000 uF, 25 V or more; 220-470 uF + 10 uF for the ESP32; a 12 V 21 W car bulb
(P21W) with a holder, wired with one T-plug pigtail pair as a home-made smoke stopper.
**Before the first hover:** watt meter for the thrust test; Loctite 243; LiPo bag; open-cell foam
for the barometer; tether line, stake and swivel; GPS + compass module or a compass-only module
(Belal decides: without either, ArduCopter refuses to arm). Candidate found 2026-12-05: HGLRC
M100-5883 (u-blox M10 + QMC5883 compass, 21 x 21 mm, 7.7 g stated, 115200 baud), Amazon.es,
shipped by Amazon, 29.99 EUR, delivery 11 Dec. Next-day option (Belal wants delivery tomorrow):
Radiolink TS100 (u-blox M10050 + IST8310 compass, 32 x 30 x 12 mm, 10 g in the details table and
20 g in the bullet text, 5 V +-5 %, 38400 baud NMEA by default), sold by Radiolink ES and shipped by
Amazon, 69.72 EUR; it needs 5 V, so it is fed from a `5V` pad, not `4V5`, and its 6-pin plug is
replaced after reading its pinout. Cheaper next-day option: generic "M10-25Q" (M10 + QMC5883L,
25 x 25 x 8 mm, 5 V, 115200 baud, SH1.0 6-pin plug and solder pads, cable included), ASIN
B0DGDM1LGJ, sold by Zuabute and shipped by Amazon, 44.96 EUR (5 % off at checkout), one review;
returns until 6 Feb 2027 cover a bench check in phase 3. No cheaper next-day module with a compass
was found (the cheap next-day NEO-6M / ATGM336H boards have no compass). The MatekF405-TE firmware builds the QMC5883L/P, IST8310 and HMC5843 drivers and
probes the I2C bus for them (`AP_Compass_config.h`, `hwdef.dat`, read 2026-12-05); MMC5983-type
compasses are left out of 1 MB boards. Matek's own M10Q-5883 is discontinued and Matek warns of
counterfeits: avoid listings that use its name. Wiring: GPS TX/RX to `RX5`/`TX5` (SERIAL3, 115200),
compass to `SDA`/`SCL`, power from `4V5` (live on USB too) or `5V`; mounted on a printed mast on the
four spare M3 holes in front of the canopy, at least 10 cm above the plate.

**Recommended:** 3.5 mm gold bullet connectors, 12 pairs (motors and ESC leads arrived with bare
ends: bullets make swapping two wires, i.e. reversing a motor, a matter of seconds); a low-ESR capacitor 470-1000 uF / 25 V or more across the battery leads (Matek
warns that ESC noise disturbs the board); blue thread-locker for the motor screws; a LiPo-safe bag
for charging; double-sided foam tape; a smoke stopper (or a current-limited bench supply) for the first power-up.

**Strongly recommended before any flight off the tether:** a real RC link as a second way to stop
the aircraft (for example an ELRS radio and receiver). Wi-Fi alone is a single point of failure.

**Later stages:** GPS + compass module (needed for position hold and for "take off / land / go
there" commands: without it the aircraft drifts and must be flown by hand), cellular modem and a
companion for it, camera.

## 5. Measure before printing (assumptions in the CAD)

The frame was drawn from listings. These values are assumptions until checked on the real parts;
each is one parameter in `cad/quad.py`.

1. Motor base: two M3 holes on a 16 mm circle and two on a 19 mm circle? Photo of 2026-12-04: the
   kit's cross mount reads 19.0 / 15.9 mm with Belal's 6 mm paper squares (see
   `PARTS_AS_RECEIVED.md`): **confirmed**. The coupon remains a cheap final check. Still open: how far the shaft sticks out of the base, thread depth of the holes (the design
   lets an M3x8 enter 3 mm).
2. Kit contents: **answered 2026-12-04** - collet propeller adapter, aluminium cross mount, four
   short countersunk screws, no bullet connectors (motor and ESC leads have bare ends).
3. Battery: real length, width, height and where the leads leave the case (bay: 42 mm high, floor 66 mm wide, 69 mm between the arm roots).
4. ESP32-S3 board: length, width. Header pins: **soldered, pointing down** (photo 2026-12-04).
5. ESC: about 48 x 25 mm by eye on the photo; length of the power, motor and signal leads still open.
6. Weight of one motor, one ESC, one propeller (kitchen scale).
7. Propellers: 25 cm tip to tip in Belal's photo (phone Measure app, 2026-12-04) = the assumed
   254 mm. **Answered 2026-12-04**: each kit holds a mirrored pair (Belal). Hub bore 6 mm per the listing.

Print `1 Fit test` of `bambu/Q450_arms_PETG.3mf` first: `coupon_tip` is the motor seat (bolt one
motor on), `coupon_nut` is one nut slot (slide a nut in, drive an M3x10 through a 3 mm spacer).

## 6. Printing

| Project | Plate | Parts | Time | Filament |
|---|---|---|---|---|
| `bambu/Q450_arms_PETG.3mf` | 1 | fit-test coupons | 0.6 h | 8 g PETG red |
| | 2, 3 | two arms each | 3.5 h each | 98 g each |
| | 4 | all four arms, one overnight print, **instead of** 2 + 3 (added 2026-12-05) | 7.0 h | 195 g |
| `bambu/Q450_body_PLA.3mf` | 1 | top plate | 1.3 h | 53 g PLA black |
| | 2 | canopy (roof down) | 0.8 h | 28 g PLA Jade White |
| `bambu/Q450_bottom_PETG.3mf` (2026-12-09, D31-D33) | 1 | fit gauge `coupon_seat` + payload hook: print first | 0.4 h | 7 g PETG red |
| | 2 | bottom plate v2, rails up (replaces the first one: black PLA, 1.2 h, 46 g, broken in a fall) | 2.2 h | 74 g PETG red |

Total about 12.3 h and 366 g (measured by slicing with the stock X2D presets, 0.20 mm Standard).
Bottom plate v2: 4 walls, 30 % infill, 5 top/bottom layers, first layer 30 mm/s; hook 6 walls, 100 %.
Screws for it: 8 x M3x12 for the lower arm screws (M3x10 is too short for the 4 mm plate), 2 x M3x8 +
2 washers + 2 plain nuts for the hook.
Changes from stock, stored per object: arms 3 walls, 20 % gyroid, 4 top/bottom layers, 3 mm outer
brim, first layer 30 mm/s; plates 3 walls, 30 % infill, 5 top/bottom layers; canopy 3 walls. No
supports anywhere. Textured PEI plate. The PETG is a refill: it needs a reusable spool, and it
prints best dry. AMS slots are not assigned in the files: check the slot picker when sending.

## 7. Safety (part of every acceptance criterion)

- A 254 mm propeller on this motor cuts deeply. **No propellers on the motors** for any bench step
  (phases 2 to 4). Propellers go on last, outdoors.
- First flights: outdoors on a legal A3 site, tethered to a fixed stake (line from the centre of the
  bottom plate, 1.5-2 m slack; never to a weight the aircraft can lift), nobody within reach, eye protection, a way to cut
  power that does not depend on the Wi-Fi link (failsafe tested on the bench first).
- LiPo: charge only with the balance charger, at 1C or less (8 A), attended, on a non-flammable
  surface; never below 3.3 V per cell; store near 3.8 V per cell; a puffed or dented pack is retired.
- Check polarity with the multimeter before every first connection: a reversed T-plug destroys
  the ESCs and the flight controller at once.

## 8. Rules (Spain / EU) - from general knowledge, not checked in this session

An aircraft of about 1.3 kg is above the 250 g threshold: operator registration with AESA and the
free online A1/A3 training apply before flying outdoors; a privately built aircraft of this mass
flies in the open category A3 (far from people and from built-up areas), always within visual
line of sight and below 120 m. Flying far away over the cellular network is beyond visual line of
sight: that is not allowed in the open category and needs an authorization in the specific
category. Check the current AESA pages before the outdoor phases.
