"""Shape a line of text with HarfBuzz and return its outline as a shapely geometry.

Units of the returned geometry are em (1.0 = font size); the baseline is y = 0 and the
pen starts at x = 0.  Arabic joining and right-to-left order are done by HarfBuzz.
"""
from __future__ import annotations

import functools

import numpy as np
import uharfbuzz as hb
from fontTools.pens.basePen import BasePen
from fontTools.ttLib import TTFont
from shapely import affinity
from shapely.geometry import Polygon
from shapely.ops import unary_union

CURVE_STEPS = 12


class _FlatPen(BasePen):
    """Collects closed contours as point lists, with curves sampled to line segments."""

    def __init__(self, glyph_set):
        super().__init__(glyph_set)
        self.contours: list[list[tuple[float, float]]] = []
        self._cur: list[tuple[float, float]] | None = None

    def _moveTo(self, pt):
        self._flush()
        self._cur = [pt]

    def _lineTo(self, pt):
        self._cur.append(pt)

    def _curveToOne(self, p1, p2, p3):
        p0 = self._cur[-1]
        for t in np.linspace(0, 1, CURVE_STEPS + 1)[1:]:
            a, b, c, d = (1 - t) ** 3, 3 * t * (1 - t) ** 2, 3 * t * t * (1 - t), t ** 3
            self._cur.append((a * p0[0] + b * p1[0] + c * p2[0] + d * p3[0],
                              a * p0[1] + b * p1[1] + c * p2[1] + d * p3[1]))

    def _qCurveToOne(self, p1, p2):
        p0 = self._cur[-1]
        for t in np.linspace(0, 1, CURVE_STEPS + 1)[1:]:
            a, b, c = (1 - t) ** 2, 2 * t * (1 - t), t * t
            self._cur.append((a * p0[0] + b * p1[0] + c * p2[0], a * p0[1] + b * p1[1] + c * p2[1]))

    def _closePath(self):
        self._flush()

    def _endPath(self):
        self._flush()

    def _flush(self):
        if self._cur and len(self._cur) > 2:
            self.contours.append(self._cur)
        self._cur = None


def _signed_area(pts) -> float:
    a = np.asarray(pts)
    x, y = a[:, 0], a[:, 1]
    return 0.5 * float(np.sum(x * np.roll(y, -1) - np.roll(x, -1) * y))


def _contours_to_shape(contours):
    """Non-zero style fill: contours wound like the largest one add, the others cut."""
    items = []
    for c in contours:
        poly = Polygon(c).buffer(0)
        if not poly.is_empty:
            items.append((abs(_signed_area(c)), np.sign(_signed_area(c)), poly))
    if not items:
        return Polygon()
    items.sort(key=lambda t: -t[0])
    outer_sign = items[0][1]
    shape = unary_union([p for _, s, p in items if s == outer_sign])
    holes = [p for _, s, p in items if s != outer_sign]
    return shape.difference(unary_union(holes)) if holes else shape


@functools.lru_cache(maxsize=None)
def _load(path: str, index: int):
    with open(path, "rb") as fh:
        data = fh.read()
    face = hb.Face(data, index)
    tt = TTFont(path, fontNumber=index, lazy=True)
    return face, tt, tt.getGlyphSet(), {}


def font_names(path: str) -> list[str]:
    """Full names of the faces in a font file (one entry for .ttf, several for .ttc)."""
    from fontTools.ttLib import TTCollection
    if path.lower().endswith(".ttc"):
        fonts = TTCollection(path, lazy=True).fonts
    else:
        fonts = [TTFont(path, lazy=True)]
    return [f["name"].getDebugName(4) or "?" for f in fonts]


def shape_text(text: str, path: str, index: int = 0, features: dict | None = None, tracking: float = 0.0):
    face, tt, glyph_set, cache = _load(path, index)
    font = hb.Font(face)
    upem = face.upem
    font.scale = (upem, upem)
    buf = hb.Buffer()
    buf.add_str(text)
    buf.guess_segment_properties()
    hb.shape(font, buf, features or {})
    parts, x, y = [], 0.0, 0.0
    for info, pos in zip(buf.glyph_infos, buf.glyph_positions):
        gid = info.codepoint
        if gid not in cache:
            pen = _FlatPen(glyph_set)
            glyph_set[tt.getGlyphName(gid)].draw(pen)
            pen._flush()
            cache[gid] = _contours_to_shape(pen.contours)
        g = cache[gid]
        if not g.is_empty:
            parts.append(affinity.translate(g, x + pos.x_offset, y + pos.y_offset))
        x += pos.x_advance + tracking * upem      # tracking: extra letter spacing in em
        y += pos.y_advance
    shape = unary_union(parts) if parts else Polygon()
    return affinity.scale(shape, 1 / upem, 1 / upem, origin=(0, 0))


def fit(shape, height: float | None = None, width: float | None = None, center=(0.0, 0.0)):
    """Scale uniformly to a target bounding height or width and centre the bounds on `center`."""
    x0, y0, x1, y1 = shape.bounds
    s = (height / (y1 - y0)) if height else (width / (x1 - x0))
    shape = affinity.scale(shape, s, s, origin=(0, 0))
    x0, y0, x1, y1 = shape.bounds
    return affinity.translate(shape, center[0] - (x0 + x1) / 2, center[1] - (y0 + y1) / 2)


def patches(shape, **kw):
    """Matplotlib patches for a (multi)polygon, holes included."""
    from matplotlib.patches import PathPatch
    from matplotlib.path import Path
    out = []
    for poly in getattr(shape, "geoms", [shape]):
        if poly.is_empty or poly.geom_type != "Polygon":
            continue
        verts, codes = [], []
        for ring in [poly.exterior, *poly.interiors]:
            pts = list(ring.coords)
            verts += pts
            codes += [Path.MOVETO] + [Path.LINETO] * (len(pts) - 2) + [Path.CLOSEPOLY]
        out.append(PathPatch(Path(verts, codes), **kw))
    return out
