"""Q450-P1: a 3D-printed 450 mm quad-X frame around parts Belal already owns.

    4 x A2212 1000 KV + 30 A ESC + 1045 propeller, Zeee 3S 8000 mAh hard case (138 x 47 x 36 mm),
    Matek F405-HDTE (30.5 mm mounting), ESP32-S3 DevKitC as the Wi-Fi <-> MAVLink bridge.

Assembly coordinates: X forward, Y left, Z up.  Z = 0 is the top face of the bottom plate (the
battery floor).  The battery slides in between the two plates, the four arms are the corner posts
of that box, the electronics sit on the top plate under a canopy.

Arm coordinates (the arm is modelled exactly as it is printed, lying on its side):
    x = distance from the centre of the frame, y = height in the assembly, z = across the arm.

Every dimension lives in Params.  Dimensions of bought parts that come from listings and were not
measured on the real part are marked ASSUMED.
"""
from __future__ import annotations

import math
import pathlib
import sys
from dataclasses import dataclass, field

import cadquery as cq

# text outlines (HarfBuzz + fontTools -> shapely), shared with the other projects of this folder
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1] / "vendor"))
from textshape import fit, shape_text  # noqa: E402

V = cq.Vector


@dataclass
class Params:
    # ---- bought parts ---------------------------------------------------------------------
    wheelbase: float = 450.0          # motor to motor, diagonal
    prop_d: float = 254.0             # 1045 propeller = 10 inch
    motor_d: float = 27.5             # A2212 standard 27.5 x 30 mm (seller pages, 2026-12-04); stand-in only
    motor_h: float = 30.0             # mounting face to top of the shaft collar: about 29.6 in the photo
    prop_z: float = 39.0              # mounting face to underside of the propeller: collar 29.6 + the
                                      # 8.9 mm prop driver of the kit's collet adapter (photo, +-2)
    prop_t: float = 8.0
    motor_holes: tuple = (16.0, 19.0)  # two M3 on a 16 mm circle, two on a 19 mm circle: A2212 standard, and
                                      # the kit's cross mount reads 15.9 / 19.0 on Belal's photo (6 mm squares)
    shaft_relief_d: float = 9.0       # the shaft and its circlip stick out of the motor base
    bat: tuple = (138.0, 47.0, 36.0)  # Zeee 3S 8000 mAh, from the listing ("approximately")
    fc_pitch: float = 30.5            # Matek F405-HDTE, read on mateksys.com
    fc_size: float = 36.0
    esp: tuple = (70.0, 28.0, 23.0)   # ESP32-S3 DevKitC clone: length and width ASSUMED; height = board lying
                                      # pins up on 2 mm foam tape with jumper plugs on the header pins
                                      # (2 + 3.2 shield + 1.6 board + 2.5 header + 14 plug), pins seen soldered
    esc: tuple = (48.0, 25.0, 11.0)   # 30 A ESC in its heat-shrink: about 48 x 25 judged by eye on Belal's photo,
                                      # thickness ASSUMED
    # ---- frame ----------------------------------------------------------------------------
    t_plate: float = 3.0
    gap: float = 42.0                 # clear height between the plates (battery 36 + strap + pad)
    arm_w: float = 22.0               # across the arm = printed height of the arm
    r_root0: float = 60.0             # arm root: clamped between the plates from here ...
    r_root1: float = 100.0            # ... to here
    r_tip0: float = 207.0             # the top face is flat from here (motor seat)
    r_neck: float = 215.0             # the underside reaches the tongue here (clear of the screw heads)
    r_tip1: float = 241.0             # end of the arm
    z_tip: float = 34.0               # motor mounting face
    tongue_t: float = 9.0
    cbore_d: float = 6.4              # counterbore for the M3 heads under the motor
    cbore_h: float = 4.0              # leaves 5 mm of plastic: M3x8 reaches 3 mm into the motor
    root_chord: float = 8.0
    beam_chord: float = 4.8
    strut: float = 3.6
    leg_t: float = 4.2
    stations: tuple = (101.0, 131.0, 153.0, 169.0, 183.0)   # truss nodes along the beam
    screw_r: tuple = (68.0, 92.0)     # arm screws, distance from the centre
    foot: tuple = (116.0, 146.0, 123.0, 139.0)       # leg: top from..to, pad from..to
    ground: float = 25.0              # clearance under the bottom plate
    d_m3: float = 3.4                 # clearance hole
    nut_af: float = 5.7               # M3 nut across flats 5.5 + 0.2
    nut_slot: float = 4.2             # takes a plain nut (2.4) or a self-locking one (4.0)
    nut_cover: float = 1.8            # plastic between the plate and the nut
    # ---- plates ---------------------------------------------------------------------------
    deck_top: tuple = (-95.0, 78.0)   # top deck from..to along X (ESP32 at the back, spare mount in front)
    deck_bot: tuple = (-85.0, 85.0)   # bottom deck (battery floor)
    deck_w: float = 66.0
    lug_r0: float = 30.0
    lug_r1: float = 104.0
    lug_w: float = 29.0
    lug_hole: float = 10.0            # lightening hole between the two arm screws
    plate_fillet: float = 8.0
    strap_slot: tuple = (22.0, 3.2)   # battery strap 20 mm wide
    strap_x: float = 34.0
    strap_y: float = 28.6             # just outside the battery rails (was 27.6 on the first, rail-less plate)
    boss_h: float = 4.0
    boss_d: float = 7.5
    # ---- bottom plate v2 (2026-12-09): red PETG; the first one (3 mm black PLA, no rails) broke in a fall ----
    t_bot: float = 4.0                # PETG is about a quarter less stiff than PLA: 4 mm keeps the frame as stiff
    deck_w_bot: float = 74.0          # 4 mm wider each side: room for the rails, the wire lane and the name boards
    bot_washer: float = 0.5           # M3 washer under the head of the lower arm screws
    rail_gap: float = 0.75            # battery side to rail, each side (the 47 mm width is the listing's: ASSUMED)
    rail_t: float = 2.4
    rail_h: float = 10.0
    rail_x0: float = -62.0            # rear end of the rails: the harness junctions sit behind the battery
    rail_flare: tuple = (6.0, 1.6)    # the last 6 mm open outwards by 1.6: the battery is pushed in from the back
    rail_cham: float = 0.8            # lead-in on the top inner edge
    rail_foot: float = 1.2            # 45 degree foot on the outer side (the wall is bent outwards by the battery)
    stop_len: float = 10.0            # front corner returns: the battery is pushed forward against them
    key_gap: float = 0.4              # arm side face to key, each side
    key_h: float = 6.0                # covers the open side of the lower nut slots (1.8 .. 6.0)
    key_r: tuple = (64.0, 96.0)       # arm keys on the lug edges, from..to: start behind the wire lane
    # ---- name boards: a low wall on each long edge of the deck, the name engraved on its outer face ----
    name_text: str = "almita.es"
    name_font: tuple = ("/System/Library/Fonts/Avenir Next.ttc", 2)   # Avenir Next Demi Bold (ships with macOS)
    name_h: float = 11.0              # height of the tallest letters
    name_depth: float = 0.9           # deep enough to stay in shadow; 1.1 mm of wall is left behind it
    name_wall: tuple = (74.0, 16.0, 2.0)   # length, height, thickness; outer face flush with the deck edge
    # ---- payload hook: optional, bolts under the centre of the bottom plate (2 x M3x8 + washer) ----
    hook_x: float = 12.0              # the two screws, this far in front of and behind the centre
    hook_nut: float = 2.6             # nut pockets in the battery floor: plain M3 nut (2.4), below the surface
    hook_flange: tuple = (35.0, 4.0)  # length, thickness
    hook_w: float = 10.0
    hook_body: float = 19.0           # length of the hanging part
    hook_drop: float = 18.0           # lowest point below the plate (the legs leave 24 mm)
    hook_eye: tuple = (10.0, 9.5)     # opening: length, height
    hook_gate: float = 4.5            # a 4 mm cord goes in here, between the flange and the tip (5 mm high)
    # ---- canopy (z measured from the top face of the top plate) ----------------------------
    can_x0: float = -96.0
    can_x1: float = 26.0
    can_hw: float = 31.0
    can_h: float = 36.0
    can_wall: float = 1.2
    can_nose: tuple = (12.0, 6.0)     # windshield: starts at this height on the front wall, ends at this x on the roof
    can_fillet: float = 9.0
    wells: tuple = ((20.0, 24.0), (20.0, -24.0), (-86.0, 24.0), (-86.0, -24.0))
    well_floor: float = 2.4
    thetas: tuple = (45.0, 135.0, 225.0, 315.0)

    @property
    def r_motor(self):
        return self.wheelbase / 2

    @property
    def z_deck(self):
        return self.gap + self.t_plate

    def z_top(self, r):
        if r <= self.r_root1:
            return self.gap
        if r >= self.r_tip0:
            return self.z_tip
        return self.gap + (self.z_tip - self.gap) * (r - self.r_root1) / (self.r_tip0 - self.r_root1)

    def z_bot(self, r):
        end = self.z_tip - self.tongue_t
        if r <= self.r_root1:
            return 0.0
        if r >= self.r_neck:
            return end
        return end * (r - self.r_root1) / (self.r_neck - self.r_root1)

    def motor_hole_xy(self):
        """Hole centres relative to the motor axis: (along the arm, across the arm).  The pattern is
        turned 45 degrees so that all four holes keep a wall inside the 22 mm wide tongue."""
        a, b = self.motor_holes[0] / 2, self.motor_holes[1] / 2
        s = math.sqrt(0.5)
        return [(a * s, a * s), (-a * s, -a * s), (-b * s, b * s), (b * s, -b * s)]


@dataclass
class Part:
    shape: cq.Shape                  # as printed for arms and coupons, as assembled for the rest
    colour: str                      # red (PETG) / black / white (PLA)
    material: str
    count: int = 1
    print_rot: list = field(default_factory=list)     # [(axis, degrees)] from modelled to printing attitude
    info: str = ""


# ------------------------------------------------------------------------------------------ helpers
def _prism(pts, h, z0=0.0):
    return cq.Workplane("XY").workplane(offset=z0).polyline(pts).close().extrude(h)


def _window(pts, inset, h, radius=2.0):
    """A polygon shrunk by `inset`, corners rounded, as a cutting prism (None if nothing is left)."""
    try:
        w = cq.Workplane("XY").workplane(offset=-1).polyline(pts).close().offset2D(-(inset + radius)).offset2D(radius)
        s = w.extrude(h + 2)
        return s if s.val().Volume() > 1 else None
    except Exception:
        return None


def _cyl_y(x, y0, z, d, length):
    return cq.Solid.makeCylinder(d / 2, length, V(x, y0, z), V(0, 1, 0))


def _box(x0, x1, y0, y1, z0, z1):
    return cq.Solid.makeBox(x1 - x0, y1 - y0, z1 - z0, V(x0, y0, z0))


def _hex_pocket(pts, af, depth, z0):
    return cq.Workplane("XY").workplane(offset=z0).pushPoints(pts).polygon(6, af / math.cos(math.radians(30))).extrude(depth)


def _holes(pts, d, z0, h):
    return cq.Workplane("XY").workplane(offset=z0).pushPoints(pts).circle(d / 2).extrude(h)


def _polar(r, th):
    a = math.radians(th)
    return (r * math.cos(a), r * math.sin(a))


# ------------------------------------------------------------------------------------------ arm
def arm(p: Params) -> cq.Shape:
    W, c = p.arm_w, 2.5
    zt, zb = p.z_tip, p.z_tip - p.tongue_t
    outline = [(p.r_root0, 0), (p.r_root1, 0), (p.r_neck, zb), (p.r_tip1 - c, zb), (p.r_tip1, zb + c),
               (p.r_tip1, zt - c), (p.r_tip1 - c, zt), (p.r_tip0, zt), (p.r_root1, p.gap), (p.r_root0, p.gap)]
    body = _prism(outline, W)
    # landing leg: a triangle hanging from the lower chord, pad 25 mm under the bottom plate
    f0, f1, g0, g1 = p.foot
    zg = -(p.t_plate + p.ground)
    leg = [(f0, p.z_bot(f0) + 1.0), (f1, p.z_bot(f1) + 1.0), (g1 + 2, zg + 2), (g1, zg), (g0, zg), (g0 - 2, zg + 2)]
    body = body.union(_prism(leg, W))
    cuts = []
    # root frame window (wires and cable ties pass through it)
    rc = p.root_chord
    cuts.append(_window([(p.r_root0 + 5, rc), (p.r_root1 - 2.5, rc), (p.r_root1 - 2.5, p.gap - rc), (p.r_root0 + 5, p.gap - rc)], 0.0, W, 4.0))
    # Warren truss along the beam
    bc = p.beam_chord
    ce = bc - p.strut / 2                      # the windows are shrunk by half a strut afterwards
    T = [(s, p.z_top(s) - ce) for s in p.stations]
    B = [(s, p.z_bot(s) + ce) for s in p.stations]
    tris = [(B[0], T[0], B[1])]
    for i in range(len(p.stations) - 2):
        tris.append((T[i], B[i + 1], T[i + 2]) if i % 2 == 0 else (B[i], T[i + 1], B[i + 2]))
    n = len(p.stations) - 1
    tris.append((T[n - 1], B[n], T[n]) if n % 2 == 1 else (B[n - 1], T[n], B[n]))
    for tri in tris:
        cuts.append(_window(list(tri), p.strut / 2, W, 1.2))
    # leg window: the lower chord itself is the third side of the triangle
    lt = p.leg_t
    cuts.append(_window([(f0, p.z_bot(f0) + lt), (f1, p.z_bot(f1) + lt), (g1 + 2, zg + 2), (g1, zg), (g0, zg), (g0 - 2, zg + 2)], lt, W, 2.0))
    for cut in cuts:
        if cut is not None:
            body = body.cut(cut)
    # motor: four M3 from below (counterbored), relief for the shaft and its circlip
    xm = p.r_motor
    for dx, dz in p.motor_hole_xy():
        body = body.cut(_cyl_y(xm + dx, zb - 1, W / 2 + dz, p.d_m3, p.tongue_t + 2))
        body = body.cut(_cyl_y(xm + dx, zb - 1, W / 2 + dz, p.cbore_d, p.cbore_h + 1))
    body = body.cut(_cyl_y(xm, zb - 1, W / 2, p.shaft_relief_d, p.tongue_t + 2))
    # arm screws: a vertical M3 through each chord into a nut that is dropped in from the side face
    # that is on top while printing (so the pocket prints as an open slot, no bridge)
    half = p.nut_af / 2
    for r in p.screw_r:
        for y0, y1, n0 in ((p.gap - rc, p.gap, p.gap - p.nut_cover - p.nut_slot), (0.0, rc, p.nut_cover)):
            body = body.cut(_cyl_y(r, y0 - 1, W / 2, p.d_m3, (y1 - y0) + 2))
            body = body.cut(_box(r - half, r + half, n0, n0 + p.nut_slot, W / 2 - 3.5, W + 1))
    return body.val()


def coupon_tip(p: Params) -> cq.Shape:
    """The last 43 mm of an arm: checks the motor hole pattern, the shaft relief and the screw length."""
    return cq.Workplane(obj=arm(p)).intersect(cq.Workplane(obj=_box(203, 250, -5, 60, -1, p.arm_w + 1))).val()


def coupon_nut(p: Params) -> cq.Shape:
    """A corner of the arm root with one nut slot and one screw hole: checks nut and screw fit."""
    return cq.Workplane(obj=arm(p)).intersect(cq.Workplane(obj=_box(50, 78, p.gap - p.root_chord - 4, 60, -1, p.arm_w + 1))).val()


# ------------------------------------------------------------------------------------------ plates
def _blank(p: Params, deck, t=None, width=None, lug_holes=True) -> cq.Workplane:
    t = p.t_plate if t is None else t
    s = cq.Sketch().push([((deck[0] + deck[1]) / 2, 0)]).rect(deck[1] - deck[0], p.deck_w if width is None else width)
    rc, ln = (p.lug_r0 + p.lug_r1) / 2, p.lug_r1 - p.lug_r0
    for th in p.thetas:
        s = s.push([_polar(rc, th)]).rect(ln, p.lug_w, angle=th)
    s = s.reset().clean().vertices().fillet(p.plate_fillet)
    b = cq.Workplane("XY").placeSketch(s).extrude(t)
    if not lug_holes:
        return b
    mid = sum(p.screw_r) / 2
    return b.cut(_holes([_polar(mid, th) for th in p.thetas], p.lug_hole, -1, t + 2))


def _arm_screws(p: Params):
    return [_polar(r, th) for th in p.thetas for r in p.screw_r]


def _along_x(yz, x0, x1):
    """A profile given as (y, z) points, swept from x0 to x1."""
    return cq.Workplane("YZ").workplane(offset=x0).polyline(yz).close().extrude(x1 - x0)


def rail_y(p: Params):
    """Inner and outer face of the battery rails (distance from the centre line)."""
    y_in = p.bat[1] / 2 + p.rail_gap
    return y_in, y_in + p.rail_t


def _rail(p: Params, sy: int, x0: float, x1: float, foot=True):
    """Straight battery rail on the side sy (+1 left, -1 right): chamfered top inner edge, foot outside."""
    yi, yo = rail_y(p)
    h, c, f = p.rail_h, p.rail_cham, p.rail_foot if foot else 0.0
    pts = [(yi, 0), (yi, h - c), (yi + c, h), (yo, h)] + ([(yo, f), (yo + f, 0)] if f else [(yo, 0)])
    return _along_x([(sy * y, z) for y, z in pts], x0, x1)


def battery_seat(p: Params):
    """Everything that stands on the battery floor: two rails, their flared rear ends, two front stops."""
    yi, yo = rail_y(p)
    L = p.bat[0]
    fl, fo = p.rail_flare
    xs = p.rail_x0 + fl                    # the straight part starts here
    xf = L / 2                             # front face of the battery = rear face of the stops
    out = []
    for sy in (1, -1):
        out.append(_rail(p, sy, xs, xf + p.rail_t))
        out.append(_prism([(p.rail_x0, sy * (yi + fo)), (xs, sy * yi), (xs, sy * yo), (p.rail_x0, sy * (yo + fo))], p.rail_h))
        out.append(cq.Workplane(obj=_box(xf, xf + p.rail_t, min(sy * (yo - p.stop_len), sy * yo), max(sy * (yo - p.stop_len), sy * yo), 0, p.rail_h)))
    return out


def arm_keys(p: Params):
    """Two low walls beside each arm root: they take the sideways loads of the arm off the two screws,
    stiffen the lug where the screw holes are and close the open side of the lower nut slots."""
    v0, v1 = p.arm_w / 2 + p.key_gap, p.lug_w / 2
    h, c = p.key_h, 1.0
    out = []
    for th in p.thetas:
        for sv in (1, -1):
            pts = [(v0, 0), (v0, h - c), (v0 + c, h), (v1, h), (v1, 0)]
            k = _along_x([(sv * v, z) for v, z in pts], p.key_r[0], p.key_r[1])
            out.append(k.rotate((0, 0, 0), (0, 0, 1), th))
    return out


def name_shape(p: Params):
    """The name as a flat outline (shapely, mm): centred on x = 0, standing on y = 0."""
    g = fit(shape_text(p.name_text, *p.name_font, tracking=0.03), height=p.name_h)
    g = g.simplify(0.015)          # the sampled curves carry far more points than a 0.4 mm nozzle can show
    x0, y0, x1, y1 = g.bounds
    from shapely import affinity
    return affinity.translate(g, -(x0 + x1) / 2, -y0)


def _outline_prism(shape, depth):
    """A shapely (multi)polygon in the XY plane as a solid from z = 0 to z = depth."""
    out = None
    for g in getattr(shape, "geoms", [shape]):
        s = cq.Workplane("XY").polyline(list(g.exterior.coords)[:-1]).close().extrude(depth)
        for hole in g.interiors:
            s = s.cut(cq.Workplane("XY").polyline(list(hole.coords)[:-1]).close().extrude(depth))
        out = s if out is None else out.union(s)
    return out


def name_boards(p: Params):
    """(walls, cuts): the two boards and the letters to cut out of their outer faces.  The left board
    is read from the left of the aircraft, the right one from the right: neither is mirrored."""
    ln, h, t = p.name_wall
    yo = p.deck_w_bot / 2
    sk = cq.Sketch().push([(0, h / 2)]).rect(ln, h).reset().vertices(">Y").fillet(4.0)
    walls = [cq.Workplane("XZ").workplane(offset=-yo).placeSketch(sk).extrude(t),
             cq.Workplane("XZ").workplane(offset=yo - t).placeSketch(sk).extrude(t)]
    d = p.name_depth
    letters = _outline_prism(name_shape(p), d + 0.3).translate(V(0, 0, -d))        # z = -d .. 0.3
    z0 = (h - p.name_h) / 2
    up = letters.rotate((0, 0, 0), (1, 0, 0), 90)                                  # upright; y = -0.3 (outside) .. d (in the wall)
    right = up.translate(V(0, -yo, z0))
    left = up.rotate((0, 0, 0), (0, 0, 1), 180).translate(V(0, yo, z0))
    return walls, [left, right]


def bottom_plate(p: Params) -> cq.Shape:
    """Battery floor, version 2.  Printed as modelled: underside on the bed, rails and keys upwards."""
    t = p.t_bot
    b = _blank(p, p.deck_bot, t, p.deck_w_bot, lug_holes=False).translate(V(0, 0, -t))
    walls, letters = name_boards(p)
    for add in battery_seat(p) + arm_keys(p) + walls:
        b = b.union(add)
    for cut in letters:
        b = b.cut(cut)
    b = b.cut(_holes(_arm_screws(p), p.d_m3, -t - 1, t + 2))
    # payload hook: two screws from below into plain nuts that lie in pockets under the battery
    hk = [(-p.hook_x, 0.0), (p.hook_x, 0.0)]
    b = b.cut(_holes(hk, p.d_m3, -t - 1, t + 2)).cut(_hex_pocket(hk, p.nut_af, p.hook_nut + 1, -p.hook_nut))
    sl, sw = p.strap_slot
    b = b.cut(cq.Workplane("XY").workplane(offset=-t - 1).pushPoints(
        [(sx * p.strap_x, sy * p.strap_y) for sx in (-1, 1) for sy in (-1, 1)]).slot2D(sl, sw, 0).extrude(t + 2 + p.rail_h))
    # lightening slots in the battery floor (also let the battery breathe)
    b = b.cut(cq.Workplane("XY").workplane(offset=-t - 1).pushPoints(
        [(x, y) for x in (-57.0, -19.0, 19.0, 57.0) for y in (-10.5, 10.5)]).slot2D(34, 10, 0).extrude(t + 2))
    # spare M3 holes front and rear for a later camera mount or skid
    b = b.cut(_holes([(sx * 79.0, sy * 24.0) for sx in (-1, 1) for sy in (-1, 1)], p.d_m3, -t - 1, t + 2))
    return b.clean().val()


def payload_hook(p: Params) -> cq.Shape:
    """Hook under the centre of the bottom plate, modelled in place.  Printed lying on its side, so the
    layers run along the load.  The cord sits in the eye; to leave it has to rise over the tip."""
    zu = -p.t_bot
    fl, ft = p.hook_flange
    fx, bx, ex = fl / 2, p.hook_body / 2, p.hook_eye[0] / 2
    e1 = ft + p.hook_eye[1]                    # bottom of the eye, measured down from the plate
    r = 1.2

    def P(x, w):
        return (x, zu - w)

    def rounded(pts):
        return cq.Workplane("XZ").polyline(pts).close().offset2D(r).offset2D(-2 * r).offset2D(r)

    # one outline: flange, spine, bottom bar and tip; the gate is the gap between the flange and the tip
    g1 = ft + p.hook_gate
    outline = [P(-fx, 0), P(fx, 0), P(fx, ft), P(-ex, ft), P(-ex, e1), P(ex, e1), P(ex, g1), P(bx, g1),
               P(bx, p.hook_drop), P(-bx, p.hook_drop), P(-bx, ft), P(-fx, ft)]
    body = rounded(outline).extrude(p.hook_w / 2, both=True)
    body = body.faces(">Y").chamfer(0.8).faces("<Y").chamfer(0.8)          # nothing sharp for the cord
    body = body.cut(_holes([(-p.hook_x, 0.0), (p.hook_x, 0.0)], p.d_m3, zu - ft - 1, ft + 2))
    return body.clean().val()


def coupon_seat(p: Params) -> cq.Shape:
    """Fit gauge, printed before the plate: the gap between the two tall walls is the battery seat
    (push it over the battery), the gap between the tall wall and the low one is an arm seat (push
    it over an arm anywhere along its length)."""
    yi, yo = rail_y(p)
    w, base = 12.0, 2.0
    a0 = yo + 3.4                          # first face of the arm gap
    a1 = a0 + p.arm_w + 2 * p.key_gap      # second face
    kt = p.lug_w / 2 - p.arm_w / 2 - p.key_gap
    g = cq.Workplane(obj=_box(0, w, -(yo + 1.4), a1 + kt, -base, 0))
    g = g.union(_rail(p, 1, 0, w, foot=False)).union(_rail(p, -1, 0, w))
    g = g.union(cq.Workplane(obj=_box(0, w, yo - 0.01, a0, 0, p.rail_h)))
    h, c = p.key_h, 1.0
    g = g.union(_along_x([(a1, 0), (a1, h - c), (a1 + c, h), (a1 + kt, h), (a1 + kt, 0)], 0, w))
    return g.clean().val()


def top_plate(p: Params) -> cq.Shape:
    t, z0 = p.t_plate, p.gap
    b = _blank(p, p.deck_top).translate(V(0, 0, z0))
    h = p.fc_pitch / 2
    fc = [(sx * h, sy * h) for sx in (-1, 1) for sy in (-1, 1)]
    acc = [(50.0 + sx * 10.0, sy * 10.0) for sx in (-1, 1) for sy in (-1, 1)]
    b = b.union(_holes(fc, p.boss_d, z0 + t, p.boss_h))
    b = b.cut(_holes(_arm_screws(p), p.d_m3, z0 - 1, t + 2))
    b = b.cut(_holes(fc + list(p.wells) + acc, p.d_m3, z0 - 1, t + p.boss_h + 2))
    # nuts for the flight controller, the canopy and the spare holes are held in hexagonal pockets underneath
    b = b.cut(_hex_pocket(fc + list(p.wells) + acc, p.nut_af, 1.8 + 1, z0 - 1))
    # wires from the battery bay come up between the flight controller and the ESP32
    b = b.cut(cq.Workplane("XY").workplane(offset=z0 - 1).pushPoints([(-24.0, 0.0)]).slot2D(22, 6, 90).extrude(t + 2))
    # cable-tie slots of the ESP32 deck
    b = b.cut(cq.Workplane("XY").workplane(offset=z0 - 1).pushPoints(
        [(x, y) for x in (-38.0, -78.0) for y in (-17.0, 17.0)]).slot2D(9, 3, 0).extrude(t + 2))
    # FRONT arrow engraved in the nose of the deck
    b = b.cut(_prism([(75.0, 0.0), (65.0, -9.0), (65.0, 9.0)], 1.0, z0 + t - 0.6))
    return b.val()


# ------------------------------------------------------------------------------------------ canopy
def canopy(p: Params) -> cq.Shape:
    """Cover over the flight controller and the ESP32: shields the barometer from the propeller
    wash and from sunlight and takes the first hit in a flip.  Modelled sitting on the top plate."""
    x0, x1, hw, H, w = p.can_x0, p.can_x1, p.can_hw, p.can_h, p.can_wall
    zn, xn = p.can_nose
    cx, L = (x0 + x1) / 2, x1 - x0

    def plan(d, z0, z1):
        s = cq.Sketch().rect(L - 2 * d, 2 * hw - 2 * d).vertices().fillet(p.can_fillet - d)
        return cq.Workplane("XY").workplane(offset=z0).center(cx, 0).placeSketch(s).extrude(z1 - z0)

    def side(pts):
        return cq.Workplane("XZ").polyline(pts).close().extrude(hw + 10, both=True)

    outer = plan(0, 0, H).intersect(side([(x0 - 5, -1), (x1, -1), (x1, zn), (xn, H), (x0 - 5, H)]))
    # inner face of the windshield: the outer line moved inwards by the wall thickness
    dx, dz = xn - x1, H - zn
    ln = math.hypot(dx, dz)
    nx, nz = dz / ln, -dx / ln                     # unit normal pointing out of the canopy (forward and up)
    ax, az = x1 - w * nx, zn - w * nz               # a point on the inner line
    z_at = lambda x: az + (x - ax) * dz / dx
    x_at = lambda z: ax + (z - az) * dx / dz
    inner = plan(w, -1, H).intersect(side([(x0 - 5, -2), (x1 - w, -2), (x1 - w, z_at(x1 - w)), (x_at(H - w), H - w), (x0 - 5, H - w)]))
    shell = outer.cut(inner)
    # four screw wells: the screw is put in from the top and reaches a nut under the top plate
    for x, y in p.wells:
        post = cq.Workplane("XY").pushPoints([(x, y)]).circle(4.3).extrude(H).intersect(outer)
        shell = shell.union(post)
    for x, y in p.wells:
        shell = shell.cut(cq.Workplane("XY").workplane(offset=-1).pushPoints([(x, y)]).circle(p.d_m3 / 2).extrude(H + 2))
        shell = shell.cut(cq.Workplane("XY").workplane(offset=p.well_floor).pushPoints([(x, y)]).circle(3.1).extrude(H + 2))
    # openings: USB and wires of the flight controller on both sides, USB of the ESP32 at the back
    shell = shell.cut(_box(-14, 14, -hw - 2, hw + 2, -1, 15))
    shell = shell.cut(_box(x0 - 2, x0 + 4, -17, 17, -1, 18))
    return shell.translate(V(0, 0, p.z_deck)).val()


# ------------------------------------------------------------------------------------------ assembly
def pose_arm(p: Params, shape: cq.Shape, theta: float) -> cq.Shape:
    """Arm coordinates -> assembly: stand the arm up and turn it to its diagonal."""
    s = shape.translate(V(0, 0, -p.arm_w / 2)).rotate(V(0, 0, 0), V(1, 0, 0), 90)
    return s.rotate(V(0, 0, 0), V(0, 0, 1), theta)


def print_shape(part: Part) -> cq.Shape:
    s = part.shape
    for axis, deg in part.print_rot:
        s = s.rotate(V(0, 0, 0), V(*axis), deg)
    return s


def build():
    p = Params()
    parts = {
        "arm": Part(arm(p), "red", "PETG", 4, info="4 identical arms, printed lying on the side"),
        "coupon_tip": Part(coupon_tip(p), "red", "PETG", info="fit test: motor mount"),
        "coupon_nut": Part(coupon_nut(p), "red", "PETG", info="fit test: nut slot and arm screw"),
        "coupon_seat": Part(coupon_seat(p), "red", "PETG", info="fit test: battery between the rails, arm between the keys"),
        "bottom_plate": Part(bottom_plate(p), "red", "PETG", info="battery floor v2: rails, front stops, arm keys; rails up"),
        "payload_hook": Part(payload_hook(p), "red", "PETG", print_rot=[((1, 0, 0), 90)],
                             info="optional: under the centre, 2 x M3x8 + washer into plain nuts; printed on its side"),
        "top_plate": Part(top_plate(p), "black", "PLA", info="electronics deck, bosses up"),
        "canopy": Part(canopy(p), "white", "PLA", print_rot=[((1, 0, 0), 180)], info="printed roof down"),
    }
    return p, parts


def assembly(p: Params, parts):
    """[(name, colour, shape in assembly coordinates)] of the printed frame."""
    out = [(f"arm_{int(th)}", "red", pose_arm(p, parts["arm"].shape, th)) for th in p.thetas]
    out += [(n, parts[n].colour, parts[n].shape) for n in ("bottom_plate", "payload_hook", "top_plate", "canopy")]
    return out


def dummies(p: Params):
    """Envelopes of the bought parts in assembly coordinates: [(name, colour, shape)]."""
    out = []
    L, Wb, Hb = p.bat
    out.append(("battery", "battery", _box(-L / 2, L / 2, -Wb / 2, Wb / 2, 0.5, 0.5 + Hb)))
    zf = p.z_deck + p.boss_h + 2.0
    out.append(("fc", "pcb", _box(-p.fc_size / 2, p.fc_size / 2, -p.fc_size / 2, p.fc_size / 2, zf, zf + 8.0)))
    el, ew, eh = p.esp
    out.append(("esp32", "pcb", _box(-58 - el / 2, -58 + el / 2, -ew / 2, ew / 2, p.z_deck + 1.0, p.z_deck + 1.0 + eh)))
    cl, cw, ch = p.esc
    for th in p.thetas:
        sl = math.degrees(math.atan2(p.z_tip - p.gap, p.r_tip0 - p.r_root1))
        esc = cq.Solid.makeBox(cl, cw, ch, V(-cl / 2, -cw / 2, 0)).rotate(V(0, 0, 0), V(0, 1, 0), -sl)
        esc = esc.translate(V(134, 0, p.z_top(134) + 0.6))
        out.append((f"esc_{int(th)}", "esc", esc.rotate(V(0, 0, 0), V(0, 0, 1), th)))
        x, y = _polar(p.r_motor, th)
        out.append((f"motor_{int(th)}", "motor", cq.Solid.makeCylinder(p.motor_d / 2, p.motor_h, V(x, y, p.z_tip), V(0, 0, 1))))
        out.append((f"prop_{int(th)}", "prop", cq.Solid.makeCylinder(p.prop_d / 2, p.prop_t, V(x, y, p.z_tip + p.prop_z), V(0, 0, 1))))
    return out


if __name__ == "__main__":
    p, parts = build()
    for n, part in parts.items():
        bb = part.shape.BoundingBox()
        print(f"{n:13s} {part.material:5s} x{part.count} vol {part.shape.Volume() / 1000:7.2f} cm3  "
              f"bbox {bb.xlen:6.1f} {bb.ylen:6.1f} {bb.zlen:6.1f}  valid {part.shape.isValid()} solids {len(part.shape.Solids())}")
