"""Design checks on the real part geometry.

    ../../office-gifts/.venv/bin/python checks.py        -> ../validation/checks.json

1. every printed part fits the X2D bed in its printing attitude;
2. no two printed parts of the assembled frame share volume (they may only touch);
3. the bought parts (envelopes from quad.dummies) do not collide with the frame, and the
   propellers keep their distance from everything;
4. hole and wall dimensions that matter for assembly.

Parts are tessellated and intersected as closed meshes with manifold3d; distances are measured
between the vertices of the two meshes (fine tessellation, so the error is well under 0.5 mm).
"""
from __future__ import annotations

import itertools
import json
import math
import pathlib
import sys

import manifold3d as m3
import numpy as np
import trimesh

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parent
sys.path.insert(0, str(HERE))
from quad import assembly, build, dummies, name_shape, print_shape  # noqa: E402

BED = (256.0, 256.0, 261.0)     # Bambu Lab X2D 0.4 nozzle preset
EDGE = 5.0                      # keep this far from the bed edge
TOUCH = 0.5                     # mm3 of shared volume treated as "only touching"


_TRI = {}


def tri(shape, tol=0.03):
    """Tessellated once per shape and tolerance: the engraved plate takes a while."""
    key = (id(shape), tol)
    if key not in _TRI:
        v, t = shape.tessellate(tol, 0.2)
        _TRI[key] = trimesh.Trimesh(np.array([[q.x, q.y, q.z] for q in v]), np.array(t), process=True)
    return _TRI[key]


def manifold(shape):
    m = tri(shape)
    out = m3.Manifold(m3.Mesh(np.asarray(m.vertices, np.float32), np.asarray(m.faces, np.uint32)))
    if out.status() != m3.Error.NoError:
        raise SystemExit(f"not a closed solid: {out.status()}")
    return out


def cloud(shape, n=6000):
    m = tri(shape, 0.05)
    pts, _ = trimesh.sample.sample_surface(m, n, seed=1)
    return np.vstack([np.asarray(m.vertices), pts])


def gap(a, b):
    """Smallest distance between two point clouds (brute force in chunks)."""
    best = 1e18
    step = max(1, 3_000_000 // len(b))
    for i in range(0, len(a), step):
        d2 = ((a[i:i + step, None, :] - b[None, :, :]) ** 2).sum(axis=2)
        best = min(best, float(d2.min()))
    return math.sqrt(best)


def main():
    p, parts = build()
    rep = {"bed": {}, "interference_mm3": {}, "clearance_mm": {}, "dimensions": {}, "fail": []}

    # 1 bed fit
    for n, part in parts.items():
        bb = print_shape(part).BoundingBox()
        fits = bb.xlen <= BED[0] - 2 * EDGE and bb.ylen <= BED[1] - 2 * EDGE and bb.zlen <= BED[2]
        rep["bed"][n] = {"print_bbox": [round(bb.xlen, 1), round(bb.ylen, 1), round(bb.zlen, 1)], "fits": bool(fits)}
        if not fits:
            rep["fail"].append(f"bed: {n}")

    # 2 printed parts against each other
    frame = assembly(p, parts)
    fm = {n: manifold(s) for n, _, s in frame}
    for a, b in itertools.combinations(fm, 2):
        v = float((fm[a] ^ fm[b]).volume())
        if v > 1e-6:
            rep["interference_mm3"][f"{a} x {b}"] = round(v, 3)
        if v > TOUCH:
            rep["fail"].append(f"interference {a} x {b}: {v:.2f} mm3")

    # 3 bought parts
    dm = {n: (c, s) for n, c, s in dummies(p)}
    dmm = {n: manifold(s) for n, (_, s) in dm.items()}
    for dn, d in dmm.items():
        if dn.startswith(("motor", "esc")):
            continue      # they sit on the arm by definition (seat checked under dimensions)
        for fn, f in fm.items():
            v = float((d ^ f).volume())
            if v > TOUCH:
                rep["interference_mm3"][f"{dn} x {fn}"] = round(v, 2)
                rep["fail"].append(f"{dn} collides with {fn}: {v:.1f} mm3")
    fc = {n: cloud(s) for n, _, s in frame}
    dc = {n: cloud(s) for n, (_, s) in dm.items()}
    cl = rep["clearance_mm"]
    props = [n for n in dc if n.startswith("prop")]
    cl["propeller to propeller"] = round(min(gap(dc[a], dc[b]) for a, b in itertools.combinations(props, 2)), 1)
    cl["propeller to printed frame"] = round(min(gap(dc[a], c) for a in props for c in fc.values()), 1)
    cl["propeller to canopy"] = round(min(gap(dc[a], fc["canopy"]) for a in props), 1)
    cl["propeller to battery, flight controller, ESP32"] = round(min(gap(dc[a], dc[b]) for a in props for b in ("battery", "fc", "esp32")), 1)
    L, Wb, Hb = p.bat
    cl["battery to top plate (height left for strap and pad)"] = round(p.gap - Hb, 1)
    arms = [n for n in fc if n.startswith("arm")]
    cl["battery to arms (side lane for the power wires)"] = round(min(gap(dc["battery"], fc[a]) for a in arms), 1)
    cl["flight controller to canopy"] = round(gap(dc["fc"], fc["canopy"]), 1)
    cl["ESP32 envelope to canopy"] = round(gap(dc["esp32"], fc["canopy"]), 1)
    cl["canopy inner height above the deck"] = round(p.can_h - p.can_wall, 1)
    cl["ground to bottom plate"] = round(p.ground - (p.t_bot - p.t_plate), 1)
    zmin = min(float(tri(s).vertices[:, 2].min()) for _, _, s in frame)
    cl["ground to propeller plane"] = round(p.z_tip + p.prop_z - zmin, 1)
    for k, lim in (("propeller to propeller", 30), ("propeller to printed frame", 15), ("propeller to canopy", 10),
                   ("battery to arms (side lane for the power wires)", 6), ("flight controller to canopy", 2), ("ESP32 envelope to canopy", 1)):
        if cl[k] < lim:
            rep["fail"].append(f"clearance {k}: {cl[k]} < {lim}")

    # 3b battery seat, name boards and arm keys of the bottom plate, measured on the built mesh (not on the parameters)
    from trimesh.intersections import mesh_plane
    bm = tri(parts["bottom_plate"].shape)
    bv = np.asarray(bm.vertices)
    up = bv[bv[:, 2] > 1.0]                                   # everything that stands on the floor

    def cut(x):                                               # the cross-section at this x, above the floor
        seg = mesh_plane(bm, (1.0, 0.0, 0.0), (x, 0.0, 0.0)).reshape(-1, 3)
        return seg[seg[:, 2] > 1.0]

    mid = cut(3.0)                                            # between two letters of the name
    rails = mid[np.abs(mid[:, 1]) < Wb / 2 + p.rail_gap + p.rail_t + p.rail_foot + 0.5]
    y_in = float(np.abs(rails[:, 1]).min())
    y_out = float(np.abs(rails[rails[:, 2] > p.rail_foot + 0.5][:, 1]).max())
    boards = mid[np.abs(mid[:, 1]) > y_out + p.rail_foot + 0.5]
    stops = up[(up[:, 0] > 60) & (np.abs(up[:, 1]) < y_in - 0.2)]
    sw = p.strap_slot[1]
    cl["battery to rail, each side"] = round(y_in - Wb / 2, 2)
    cl["rails: left and right the same distance from the centre line (difference)"] = round(abs(float(rails[:, 1].max()) + float(rails[:, 1].min())), 3)
    cl["battery centre to frame centre when pushed against the front stops"] = round(float(stops[:, 0].min()) - L / 2, 2)
    cl["rail height"] = round(float(rails[:, 2].max()), 1)
    cl["rail to strap slot"] = round(p.strap_y - sw / 2 - y_out, 2)
    cl["deck left outside the strap slot"] = round(p.deck_w_bot / 2 - p.strap_y - sw / 2, 2)
    cl["wire lane between rail and name board"] = round(float(np.abs(boards[:, 1]).min()) - y_out, 2)
    cl["name board height"] = round(float(boards[:, 2].max()), 1)
    # the arm's inner end face is the line at r_root0 across the diagonal; the board's outer corner is the nearest point
    cl["name board end to arm root"] = round(p.r_root0 - (p.name_wall[0] / 2 + p.deck_w_bot / 2) / math.sqrt(2), 1)
    ns = name_shape(p)
    nx0, _, nx1, ny1 = ns.bounds
    thin = ns.buffer(-0.5)
    cl["name: margin left on the board, each end"] = round((p.name_wall[0] - (nx1 - nx0)) / 2, 1)
    cl["name: margin above and below"] = round((p.name_wall[1] - ny1) / 2, 1)
    cl["name: board left behind the engraving"] = round(p.name_wall[2] - p.name_depth, 2)
    if len(getattr(thin, "geoms", [thin])) < len(ns.geoms):
        rep["fail"].append("name: a letter stroke is thinner than 1 mm")
    # the engraving really is in the outer faces: a section through the middle of the letter height
    zc = (p.name_wall[1] - p.name_h) / 2 + p.name_h * 0.3
    eng = mesh_plane(bm, (0.0, 0.0, 1.0), (0.0, 0.0, zc)).reshape(-1, 3)
    eng = eng[(np.abs(eng[:, 0]) < nx1) & (np.abs(eng[:, 1]) > p.deck_w_bot / 2 - p.name_wall[2] + 0.05)]   # not the inner face
    deep = p.deck_w_bot / 2 - np.abs(eng[:, 1])
    cl["name: engraving depth, left board / right board"] = [round(float(deep[eng[:, 1] > 0].max()), 2), round(float(deep[eng[:, 1] < 0].max()), 2)]
    keys = []
    for th in p.thetas:
        a = math.radians(th)
        u = up[:, 0] * math.cos(a) + up[:, 1] * math.sin(a)
        v = -up[:, 0] * math.sin(a) + up[:, 1] * math.cos(a)
        k = np.abs(v[(u > p.key_r[0] - 0.5) & (u < p.key_r[1] + 0.5) & (np.abs(v) < p.lug_w / 2 + 0.1)])
        keys.append(float(k.min()) - p.arm_w / 2)
    cl["arm to key, each side (smallest of the 8)"] = round(min(keys), 2)
    for k, lo, hi in (("battery to rail, each side", 0.5, 1.5), ("rail to strap slot", 0.3, 9), ("deck left outside the strap slot", 3.0, 99),
                      ("wire lane between rail and name board", 7.0, 99), ("arm to key, each side (smallest of the 8)", 0.3, 0.6),
                      ("name board end to arm root", 3.0, 99), ("name: margin left on the board, each end", 4.0, 99),
                      ("name: margin above and below", 2.0, 99), ("name: board left behind the engraving", 1.0, 9),
                      ("battery centre to frame centre when pushed against the front stops", -0.3, 0.3),
                      ("rails: left and right the same distance from the centre line (difference)", 0.0, 0.01)):
        if not lo <= cl[k] <= hi:
            rep["fail"].append(f"seat {k}: {cl[k]} outside {lo}..{hi}")

    if not all(abs(v - p.name_depth) <= 0.05 for v in cl["name: engraving depth, left board / right board"]):
        rep["fail"].append("name: engraving missing or not as deep as set")

    # 3c payload hook
    hz = float(tri(parts["payload_hook"].shape).vertices[:, 2].min())
    cl["ground to payload hook"] = round(hz - zmin, 1)
    cl["payload hook: lowest point below the plate"] = round(-p.t_bot - hz, 1)
    cl["payload hook: gate / height of the tip the cord has to rise over"] = [p.hook_gate, round(p.hook_eye[1] - p.hook_gate, 1)]
    cl["payload hook: thinnest section (spine and bottom bar)"] = round(min((p.hook_body - p.hook_eye[0]) / 2, p.hook_drop - p.hook_flange[1] - p.hook_eye[1]), 1)
    if cl["ground to payload hook"] < 5:
        rep["fail"].append("payload hook too close to the ground")

    # 4 dimensions that matter at assembly
    d = rep["dimensions"]
    hx = p.motor_hole_xy()
    d["motor hole pattern (mm from motor axis: along arm, across arm)"] = [[round(a, 2), round(b, 2)] for a, b in hx]
    d["motor hole circles reproduced (mm)"] = sorted({round(2 * math.hypot(a, b), 2) for a, b in hx})
    d["thinnest wall beside a motor screw hole (mm)"] = round(p.arm_w / 2 - max(abs(b) for _, b in hx) - p.d_m3 / 2, 2)
    d["plastic under the motor screw head (mm)"] = p.tongue_t - p.cbore_h
    d["M3x8 thread inside the motor (mm)"] = 8 - (p.tongue_t - p.cbore_h)
    d["arm screw: plate + cover + self-locking nut (mm) -> M3x10"] = p.t_plate + p.nut_cover + 4.0
    need = p.bot_washer + p.t_bot + p.nut_cover + 4.0
    d["lower arm screw: washer + bottom plate + cover + self-locking nut (mm) -> M3x12"] = need
    tip = 12.0 - p.bot_washer - p.t_bot
    d["M3x12 lower arm screw: tip above the plate (mm); nut ends at 5.8, chord is 8 thick"] = tip
    if need > 12.0 or not p.nut_cover + 4.0 + 0.5 <= tip <= p.root_chord:
        rep["fail"].append("lower arm screw M3x12 does not suit the bottom plate thickness")
    tip_h = 8.0 - p.bot_washer - p.hook_flange[1] - p.t_bot           # hook screw tip relative to the battery floor
    d["payload hook screw M3x8 + washer: tip below the battery floor (mm)"] = round(-tip_h, 2)
    d["payload hook screw: thread inside the 2.4 mm nut (mm)"] = round(min(2.4, tip_h + p.hook_nut), 2)
    d["payload hook: plate left under the nut (mm)"] = round(p.t_bot - p.hook_nut, 2)
    d["payload hook: nut below the battery floor (mm)"] = round(p.hook_nut - 2.4, 2)
    if tip_h > 0 or tip_h + p.hook_nut < 1.8 or p.hook_nut < 2.4:
        rep["fail"].append("payload hook screw M3x8 does not suit the flange and plate thickness")
    d["wheelbase (mm)"] = p.wheelbase
    d["motor to motor, neighbours (mm)"] = round(p.wheelbase / math.sqrt(2), 1)
    xs = [float(v) for _, _, s in frame for v in tri(s).vertices[:, 0]]
    ys = [float(v) for _, _, s in frame for v in tri(s).vertices[:, 1]]
    zs = [float(v) for _, _, s in frame for v in tri(s).vertices[:, 2]]
    d["frame envelope without propellers (mm)"] = [round(max(xs) - min(xs), 1), round(max(ys) - min(ys), 1), round(max(zs) - min(zs), 1)]
    d["span over propeller tips (mm)"] = round(p.wheelbase / math.sqrt(2) + p.prop_d, 1)
    if d["thinnest wall beside a motor screw hole (mm)"] < 2.0:
        rep["fail"].append("motor screw wall under 2 mm")

    rep["ok"] = not rep["fail"]
    out = ROOT / "validation"
    out.mkdir(exist_ok=True)
    (out / "checks.json").write_text(json.dumps(rep, indent=1, ensure_ascii=False))
    print(json.dumps(rep, indent=1, ensure_ascii=False))
    return 0 if rep["ok"] else 1


if __name__ == "__main__":
    sys.exit(main())
