# Q450-P1 frame assembly (phase 1b, dry)

**Superseded as the working guide on 2026-12-06** by `docs/assembly_guide_ar.html` (Arabic; frame, wiring and soldering in one catalog, D25). The hardware table and the lengths below stay valid; the order changes: the top plate (step 3 here) goes on after the power harness.

Written 2026-12-05 from `cad/quad.py` (every length below is computed from its `Params`). Pictures:
`renders/steps/1_arm.png` ... `5_canopy.png`, made by `renders/assembly_steps.py` + `render.py`; the
grey cylinders, blue battery, green boards and yellow ESCs are stand-ins, not the real look.

**No propellers at any point of this guide.** The battery is not connected to anything: it is only
fitted to check the bay and the straps.

## Hardware

| Where | Screw | Nut / washer | Count |
|---|---|---|---|
| arm to top plate | M3x10 socket head | washer under the head; nyloc nut in the arm slot | 8 |
| arm to bottom plate v2 (red, 4 mm; D31) | **M3x12** socket head | washer under the head; nyloc nut in the arm slot | 8 |
| payload hook under the bottom plate (optional; D32) | **M3x8 exactly**, from below | washer under the head; plain M3 nut in the floor pocket | 2 |
| motor to arm | **M3x8 exactly**, from below | none (threads into the motor) | 16 |
| canopy | M3x8, from the top through the wells | plain nut in the hex pocket under the top plate | 4 |
| flight controller (phase 2) | length set with the real grommets: the tip must pass the nut and stay clear of the battery (5.5 mm gap under the top plate); M3x16 is probably too long | plain nut in the hex pocket | 4 |

Motor kit parts (photo of 2026-12-04, checked against `Params` on 2026-12-05):

- **Collet propeller adapter** (collet + threaded driver, collar, bullet nut): needed, but only in
  phase 5 to hold the propellers. Keep the four sets with the motors.
- **Aluminium cross mount**: not fitted. Its outer holes (about 34 mm apart) fall off the arm tip
  (22 mm wide, ends 16 mm past the motor axis) whichever way it is turned, and the arm already is
  the motor mount. Use it as a gauge before the screws arrive: laid on the arm tip, its four inner
  holes (the motor pattern) must sit over the arm's four holes.
- **Short countersunk screws (about M3 x 5-6)**: not usable here: the arm has 5 mm of plastic under
  the head, so they would not reach the motor, and their cone heads do not seat in the flat
  counterbores. Spares.

Lengths, from the CAD: plate 3 mm + 1.8 mm plastic under the nut + 4 mm nyloc nut = 8.8 mm, so with a
0.5 mm washer an M3x10 passes the nylon ring by about 0.7 mm. Bottom plate v2 is 4 mm: the stack is
10.3 mm, so M3x12 (an M3x10 would not reach through the nylon ring). Hook: an M3x8 ends 0.5 mm under the
battery floor; a longer screw would press on the battery. Motor: 5 mm of plastic under the head,
so M3x8 enters the motor 3 mm; a longer screw can reach the windings.

## Steps

0. **Prepare.** Peel the brims and trim the edges with a knife. Run an M3 screw through every hole
   once (PETG strings). Label the arms with tape, ArduCopter Quad X numbering: **M1 front right,
   M2 rear left, M3 front left, M4 rear right**. The four arms are identical.
1. **Arm** (`1_arm.png`). Four nyloc nuts slide into the four square slots on one side face of the
   root, nylon ring facing away from where the screw comes in (lower nuts: ring up; upper nuts:
   ring down). Check through the hole that each nut is centred. Motor on top of the tip, four M3x8
   from below; the 16/19 mm pattern fits in two positions 180 degrees apart: take the one that
   leads the motor wires towards the frame. Snug, no thread-locker yet (Loctite 243 on the screw tip
   before the first hover). **Turn the motor by hand afterwards: it must spin freely.**
2. **Bottom plate** (`2_bottom.png`). Rest the plate on a box or mug about 5 cm tall so the legs
   hang free. Each arm root sits on a lug between its two keys, leg down and outside the plate. Two M3x12 + washer
   per arm from below into the lower nuts. Do not tighten fully yet.
3. **Top plate** (`3_top.png`). Bosses up, engraved FRONT arrow forward (between M3 and M1). Two
   M3x10 + washer per arm from above into the upper nuts. Then tighten all 16 crosswise: snug plus a
   quarter turn; printed parts crack if forced. Stand the frame on its legs: no wobble, no twisted
   arm. A dot of paint across each screw head shows later loosening (expert review P12).
4. **Battery and straps** (`4_battery.png`). Slide the battery into the bay, leads towards the rear.
   Each strap: under the bottom plate, up through one slot, over the battery, down through the
   opposite slot, closed under the plate. The pack must not move when the frame is shaken.
5. **Electronics and canopy** (`5_canopy.png`), **phase 2, after the harness is soldered**:
   flight controller on the four bosses with its grommets, arrow pointing **left** (D15); ESP32 at the
   rear, module side down on foam tape, cable ties through the four slots (D18); ESCs on top of the
   arms, tied through the truss windows, motor leads towards the motor (D7); power wires come up
   through the slot behind the flight controller. Canopy last: four plain nuts pushed into the hex
   pockets under the top plate (reach in through the side of the bay), four M3x8 from the top.

## What to report back (acceptance of phase 1b)

- Do the nuts slide in and line up? Does the motor sit flat with all four screws in, and spin freely?
- Does any screw stick out where it should not (under the motor, into the bay)?
- Does the frame stand level? Does the battery fit with the straps closed?
- Weight of the frame with motors (kitchen scale), and a photo from above and from the side.
