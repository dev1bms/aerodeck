"""Build every printed part, check it, export STEP + STL (printing attitude) and a manifest.

    ../../office-gifts/.venv/bin/python build_all.py
"""
from __future__ import annotations

import json
import pathlib
import sys
import time

import cadquery as cq
import numpy as np
import trimesh

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parent
sys.path.insert(0, str(HERE))
from quad import assembly, build, dummies, print_shape  # noqa: E402

TOL, ANG = 0.03, 0.25
RGB = {"red": cq.Color(0.839, 0.0, 0.110), "black": cq.Color(0.05, 0.05, 0.05), "white": cq.Color(1, 1, 1)}


def mesh_of(shape, tol=TOL):
    v, t = shape.tessellate(tol, ANG)
    return trimesh.Trimesh(np.array([[q.x, q.y, q.z] for q in v]), np.array(t), process=True)


def main():
    t0 = time.time()
    p, parts = build()
    step, stl = ROOT / "step", ROOT / "stl"
    step.mkdir(exist_ok=True)
    stl.mkdir(exist_ok=True)
    manifest = {"params": {k: getattr(p, k) for k in p.__dataclass_fields__}, "parts": {}}
    ok = True
    for name, part in parts.items():
        shape = print_shape(part)
        bb = shape.BoundingBox()
        shift = cq.Vector(-(bb.xmin + bb.xmax) / 2, -(bb.ymin + bb.ymax) / 2, -bb.zmin)
        m = mesh_of(shape.translate(shift))
        valid, wt = bool(part.shape.isValid()), bool(m.is_watertight)
        ok &= valid and wt and len(part.shape.Solids()) == 1
        f = stl / f"{name}.stl"
        m.export(f)
        cq.exporters.export(cq.Workplane(obj=part.shape), str(step / f"{name}.step"))
        manifest["parts"][name] = {
            "material": part.material, "colour": part.colour, "count": part.count, "info": part.info,
            "print_rot": part.print_rot, "print_shift": [round(float(x), 4) for x in (shift.x, shift.y, shift.z)],
            "print_bbox": [round(float(x), 2) for x in (bb.xlen, bb.ylen, bb.zlen)],
            "volume_cm3": round(part.shape.Volume() / 1000, 2),
            "bodies": {part.colour: {"stl": f.name, "valid_brep": valid, "watertight_mesh": wt,
                                     "solids": len(part.shape.Solids()), "triangles": int(len(m.faces))}},
        }
        print(f"{name:13s} {part.material:5s} x{part.count}  print bbox {manifest['parts'][name]['print_bbox']}  "
              f"{manifest['parts'][name]['volume_cm3']} cm3  valid={valid} watertight={wt}")
    asm = cq.Assembly(name="Q450_P1")
    for n, colour, shape in assembly(p, parts):
        asm.add(shape, name=n, color=RGB[colour])
    asm.save(str(step / "Q450_P1_frame_assembly.step"))
    (ROOT / "manifest.json").write_text(json.dumps(manifest, indent=1, ensure_ascii=False))
    print("all valid, one solid each and watertight:", ok, "| seconds", round(time.time() - t0, 1))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
