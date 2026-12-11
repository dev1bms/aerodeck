"""Wiring diagram of Q450-P1 (phase 2) as SVG, drawn from the pads seen on Belal's photos of the
Matek F405-HDTE and the ESP32-S3 board (2026-12-04).  The written pad list is docs/WIRING.md.

Revised 2026-12-05 (D22): the ESC signals and the controller's own supply go through the board's
8-pin socket SH1.0-8P_1 and the cable supplied with it, spliced wire to wire, instead of soldered
pads.  Pin order from Matek's layout drawing (mateksys.com, F405-HDTE_L.jpg, read 2026-12-05).

    python3 wiring.py            -> Q450_wiring.svg  (PNG: pad the SVG to a square viewBox, qlmanage -t -s 1500, crop the padding;
                                    qlmanage alone crops the width, sips drops the arrowheads)
"""
from __future__ import annotations

import math
import pathlib

HERE = pathlib.Path(__file__).resolve().parent
W, H = 1800, 1450
FONT = "Helvetica Neue, Helvetica, Arial, sans-serif"

C = {
    "plus": "#D62828", "minus": "#1A1A1A", "phase": "#2B6CB0", "signal": "#F08C00", "sgnd": "#8B5A2B",
    "v5": "#C2255C", "tx": "#0CA678", "rx": "#7048E8", "later": "#9AA0A6", "usb": "#6C757D",
    "paper": "#FAFAF7", "ink": "#1F2328", "muted": "#5F6368", "esc": "#F6C744", "fc": "#1F5FBF",
    "pad": "#D4A72C", "esp": "#24292F", "box": "#FFFFFF",
}
out: list[str] = []


def text(x, y, s, size=15, weight="normal", fill=None, anchor="start", italic=False):
    st = ' font-style="italic"' if italic else ""
    out.append(f'<text x="{x}" y="{y}" font-family="{FONT}" font-size="{size}" font-weight="{weight}" '
               f'fill="{fill or C["ink"]}" text-anchor="{anchor}"{st}>{s}</text>')


def rect(x0, y0, x1, y1, fill, stroke="none", r=10, sw=2, dash=None):
    d = f' stroke-dasharray="{dash}"' if dash else ""
    out.append(f'<rect x="{x0}" y="{y0}" width="{x1 - x0}" height="{y1 - y0}" rx="{r}" fill="{fill}" '
               f'stroke="{stroke}" stroke-width="{sw}"{d}/>')


def _short(pts, k):
    """polyline shortened by k at both ends (for the white halo, so that it never cuts a junction)"""
    (x0, y0), (x1, y1) = pts[0], pts[1]
    L = math.hypot(x1 - x0, y1 - y0) or 1
    a = (x0 + (x1 - x0) * k / L, y0 + (y1 - y0) * k / L)
    (x2, y2), (x3, y3) = pts[-2], pts[-1]
    L = math.hypot(x3 - x2, y3 - y2) or 1
    b = (x3 - (x3 - x2) * k / L, y3 - (y3 - y2) * k / L)
    return [a] + pts[1:-1] + [b]


def wire(pts, colour, w=3, halo=True, dash=None):
    p = lambda q: " ".join(f"{x:.1f},{y:.1f}" for x, y in q)
    if halo:
        out.append(f'<polyline points="{p(_short(pts, 14))}" fill="none" stroke="{C["paper"]}" stroke-width="{w + 8}" '
                   f'stroke-linejoin="round"/>')
    d = f' stroke-dasharray="{dash}"' if dash else ""
    out.append(f'<polyline points="{p(pts)}" fill="none" stroke="{colour}" stroke-width="{w}" '
               f'stroke-linejoin="round" stroke-linecap="round"{d}/>')


def dot(x, y, colour, r=6):
    out.append(f'<circle cx="{x}" cy="{y}" r="{r}" fill="{colour}" stroke="{C["paper"]}" stroke-width="2"/>')


def pad(x, y):
    out.append(f'<rect x="{x - 7}" y="{y - 7}" width="14" height="14" rx="2" fill="{C["pad"]}" stroke="#8A6A10" stroke-width="1"/>')


def sleeve(x, y):
    """heat-shrunk splice, wire to wire"""
    out.append(f'<rect x="{x - 8}" y="{y - 5}" width="16" height="10" rx="4" fill="#343A40" stroke="{C["paper"]}" stroke-width="1.5"/>')


def arc_arrow(cx, cy, r, cw, colour):
    """rotation arrow round a motor seen from above; cw = clockwise on the page"""
    a0, a1 = (-200, 40) if cw else (20, -220)          # degrees, page coordinates (y down)
    pt = lambda a: (cx + r * math.cos(math.radians(a)), cy + r * math.sin(math.radians(a)))
    (x0, y0), (x1, y1) = pt(a0), pt(a1)
    out.append(f'<path d="M {x0:.1f} {y0:.1f} A {r} {r} 0 1 {1 if cw else 0} {x1:.1f} {y1:.1f}" fill="none" '
               f'stroke="{colour}" stroke-width="3" marker-end="url(#ah)"/>')


# ------------------------------------------------------------------------------------------ canvas
out.append(f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}">')
out.append('<defs><marker id="ah" viewBox="0 0 10 10" refX="5" refY="5" markerWidth="5" markerHeight="5" '
           f'orient="auto-start-reverse"><path d="M0,0 L10,5 L0,10 z" fill="{C["ink"]}"/></marker></defs>')
out.append(f'<rect width="{W}" height="{H}" fill="{C["paper"]}"/>')
text(40, 52, "Q450-P1 · wiring for phase 2", 30, "bold")
text(40, 84, "Matek F405-HDTE (ArduCopter) · 4 × 30 A ESC · 4 × A2212 1000 KV · ESP32-S3 Wi-Fi bridge · Zeee 3S 8000 mAh"
     " — revised 2026-12-05: ESC signals and controller supply through the 8-pin socket; read every label on the board first",
     15, fill=C["muted"])

# legend
lx, ly = 1330, 118
for i, (col, w, dash, name) in enumerate([
        ("plus", 6, None, "+ battery, 12-14 AWG"), ("minus", 6, None, "− battery / ground"),
        ("phase", 3, None, "motor phase (3 per motor)"), ("signal", 3, None, "PWM signal"),
        ("sgnd", 3, None, "signal ground"), ("v5", 3, None, "5 V from the FC regulator"),
        ("tx", 3, None, "UART data FC → ESP32"), ("rx", 3, None, "UART data ESP32 → FC"),
        ("later", 3, "8 6", "later stage (not now)"), ("usb", 3, None, "USB, setup only")]):
    x = lx + (i % 2) * 220
    y = ly + (i // 2) * 30
    wire([(x, y), (x + 40, y)], C[col], w, halo=False, dash=dash)
    text(x + 50, y + 5, name, 14)
wire([(lx, ly + 150), (lx + 40, ly + 150)], C["signal"], 3, halo=False)
sleeve(lx + 20, ly + 150)
text(lx + 50, ly + 155, "splice: wire to wire, soldered + heat-shrink", 14)

# ------------------------------------------------------------------------------------------ geometry
RX_BUS, BK_BUS = 600, 680          # vertical bars of the hand-made harness
FC = (820, 150, 1120, 900)
ESP = (1330, 300, 1600, 500)
ROWS = [170 + i * 190 for i in range(4)]
MOTORS = [("M1", "front right", "CCW"), ("M2", "rear left", "CCW"), ("M3", "front left", "CW"), ("M4", "rear right", "CW")]

# harness bars
wire([(RX_BUS, 180), (RX_BUS, 1010)], C["plus"], 8, halo=False)
wire([(BK_BUS, 200), (BK_BUS, 1010)], C["minus"], 8, halo=False)
text(RX_BUS - 30, 168, "power harness (hand-made star)", 15, "bold", anchor="middle")

# battery, T-plug, capacitor
rect(520, 1040, 760, 1160, "#20325A", r=12)
text(640, 1078, "Zeee 3S LiPo", 18, "bold", "#FFFFFF", "middle")
text(640, 1102, "11.1 V · 8000 mAh · 100C", 14, fill="#DDE3F0", anchor="middle")
text(640, 1124, "T-plug + balance lead", 14, fill="#DDE3F0", anchor="middle")
rect(586, 1008, 694, 1036, "#C92A2A", r=4)
text(640, 1027, "T-plug", 13, "bold", "#FFFFFF", "middle")
text(780, 1028, "mating T-plug: ordered", 13, fill=C["muted"])
wire([(RX_BUS, 960), (636, 960)], C["plus"], 3, halo=False)
wire([(644, 960), (BK_BUS, 960)], C["minus"], 3, halo=False)
out.append(f'<line x1="636" y1="946" x2="636" y2="974" stroke="{C["ink"]}" stroke-width="3"/>')
out.append(f'<path d="M 648 946 Q 642 960 648 974" fill="none" stroke="{C["ink"]}" stroke-width="3"/>')
text(698, 952, "low-ESR capacitor", 13, "bold")
text(698, 970, "1000 µF ≥ 25 V, before motors run", 13, fill=C["muted"])

# ------------------------------------------------------------------------------------------ FC
x0, y0, x1, y1 = FC
rect(x0, y0, x1, y1, C["fc"], r=14)
text((x0 + x1) / 2 + 5, 200, "Matek F405-HDTE", 22, "bold", "#FFFFFF", "middle")
text((x0 + x1) / 2 + 5, 223, "ArduCopter · MatekF405-TE", 14, fill="#D6E4FF", anchor="middle")
text((x0 + x1) / 2 + 5, 246, "pads up · arrow points LEFT", 14, fill="#D6E4FF", anchor="middle")
text((x0 + x1) / 2 + 5, 269, "AHRS_ORIENTATION 6", 14, fill="#D6E4FF", anchor="middle")
# 8-pin socket SH1.0-8P_1 on the processor side (the underside once mounted), pins in the order
# printed on the board.  The supplied 8-wire cable is plugged in, the plug of its far end is cut
# off and every wire is spliced to its partner.
SOCKET = [("Vbat", True), ("G", True), ("Curr", False), ("RX3", False), ("S1", True), ("S2", True), ("S3", True), ("S4", True)]
PIN_Y = {name: 330 + 40 * i for i, (name, _) in enumerate(SOCKET)}
SPL_X = x0 - 28                     # where the splices are drawn
rect(x0 - 12, 306, x0 + 124, 634, "#F1F3F5", "#868E96", r=8)
for name, used in SOCKET:
    pad(x0, PIN_Y[name])
    text(x0 + 16, PIN_Y[name] + 5, name, 15, "bold", C["ink"] if used else C["later"])
    if not used:
        text(x0 + 62, PIN_Y[name] + 5, "not used", 12, fill=C["later"])
text(x0 + 14, 662, "SH1.0-8P_1 socket", 15, "bold", "#FFFFFF")
text(x0 + 14, 682, "on the underside, with the", 13, fill="#D6E4FF")
text(x0 + 14, 700, "supplied 8-wire cable;", 13, fill="#D6E4FF")
text(x0 + 14, 718, "pin order as printed there", 13, fill="#D6E4FF")
right = [("5V", 340), ("G", 380), ("TX3", 420), ("RX3", 460)]
for name, y in right:
    pad(x1, y)
    text(x1 - 16, y + 5, name, 15, "bold", "#FFFFFF", "end")
later = [("TX5", 640), ("RX5", 680), ("SDA", 720), ("SCL", 760), ("4V5", 800), ("G", 840)]
for name, y in later:
    pad(x1, y)
    text(x1 - 16, y + 5, name, 15, "bold", "#C9D6F2", "end")
text(x1 - 16, 616, "GPS port, later", 13, fill="#C9D6F2", anchor="end", italic=True)
pad(970, y1)
text(970, y1 - 14, "USB-C", 14, "bold", "#FFFFFF", "middle")

# ------------------------------------------------------------------------------------------ ESCs and motors
SG_X = 710                          # collector of the four signal grounds
JOG = [770, 740, 740, 770]          # where each signal wire turns towards its socket pin (no wire crosses another signal)
for i, (y, (m, where, rot)) in enumerate(zip(ROWS, MOTORS)):
    cy = y + 60
    # motor
    out.append(f'<circle cx="110" cy="{cy}" r="42" fill="#C0C4C9" stroke="#6C757D" stroke-width="2"/>')
    text(110, cy + 7, m, 20, "bold", anchor="middle")
    text(110, cy + 64, f"{where} · {rot}", 13, fill=C["muted"], anchor="middle")
    for k, dy in enumerate((-16, 0, 16)):
        wire([(152, cy + dy), (260, cy + dy)], C["phase"], 3, halo=False)
    # ESC
    rect(260, y, 470, y + 120, C["esc"], "#B8860B", r=10)
    text(365, y + 40, f"ESC {i + 1}", 20, "bold", anchor="middle")
    text(365, y + 62, "30 A · PWM", 14, anchor="middle")
    text(365, y + 82, f"on the {where} arm", 13, fill="#5C4400", anchor="middle")
    # power leads to the harness
    wire([(470, y + 30), (RX_BUS, y + 30)], C["plus"], 6)
    wire([(470, y + 50), (BK_BUS, y + 50)], C["minus"], 6)
    dot(RX_BUS, y + 30, C["plus"]); dot(BK_BUS, y + 50, C["minus"])
    # servo lead: orange signal to S1..S4 of the socket cable, brown ground to its G wire, red BEC wire cut off
    sy = PIN_Y[f"S{i + 1}"]
    wire([(470, y + 84), (JOG[i], y + 84), (JOG[i], sy), (x0, sy)], C["signal"], 3)
    wire([(470, y + 106), (SG_X, y + 106)], C["sgnd"], 3)
    wire([(470, y + 95), (522, y + 95)], C["plus"], 2, halo=False)
    out.append(f'<path d="M 516 {y + 89} l 12 12 M 528 {y + 89} l -12 12" stroke="{C["plus"]}" stroke-width="3"/>')
    text(534, y + 100, "cut", 12, "bold", C["plus"])
wire([(SG_X, ROWS[0] + 106), (SG_X, ROWS[3] + 106)], C["sgnd"], 3)
for y in ROWS:
    dot(SG_X, y + 106, C["sgnd"], 5)
# controller supply through the cable's Vbat and G wires (thin wire is enough: the board draws well
# under 1 A); the four signal grounds join the G splice
vy, gy = PIN_Y["Vbat"], PIN_Y["G"]
wire([(RX_BUS, vy), (x0, vy)], C["plus"], 3)
wire([(BK_BUS, gy), (x0, gy)], C["minus"], 3)
dot(RX_BUS, vy, C["plus"]); dot(BK_BUS, gy, C["minus"]); dot(SG_X, gy, C["sgnd"], 6)
text(RX_BUS + 12, vy - 8, "22 AWG", 12, fill=C["muted"])
for name, used in SOCKET:
    if used:
        sleeve(SPL_X, PIN_Y[name])
    else:                           # loose cable wire: short, its end insulated on its own
        wire([(x0, PIN_Y[name]), (x0 - 22, PIN_Y[name])], C["later"], 3, halo=False)
        out.append(f'<rect x="{x0 - 30}" y="{PIN_Y[name] - 5}" width="10" height="10" rx="3" fill="#343A40"/>')

# ------------------------------------------------------------------------------------------ ESP32
e0, f0, e1, f1 = ESP
rect(e0, f0, e1, f1, C["esp"], r=12)
text(e1 - 16, f0 + 32, "ESP32-S3 DevKitC", 18, "bold", "#FFFFFF", "end")
text(e1 - 16, f0 + 54, "Wi-Fi ↔ MAVLink bridge", 14, fill="#C9D1D9", anchor="end")
text(e1 - 16, f1 - 16, "module side down, foam tape", 13, fill="#C9D1D9", anchor="end")
for name, y in [("5V", 340), ("GND", 380), ("GPIO18 RX", 420), ("GPIO17 TX", 460)]:
    pad(e0, y)
    text(e0 + 16, y + 5, name, 14, "bold", "#FFFFFF")
wire([(x1, 340), (e0, 340)], C["v5"], 3, halo=False)
wire([(x1, 380), (e0, 380)], C["minus"], 3, halo=False)
wire([(x1, 420), (e0, 420)], C["tx"], 3, halo=False)
wire([(x1, 460), (e0, 460)], C["rx"], 3, halo=False)
text(1225, 413, "FC TX3 → ESP RX", 12, fill=C["tx"], anchor="middle")
text(1225, 453, "ESP TX → FC RX3", 12, fill=C["rx"], anchor="middle")

# GPS later
rect(e0, 610, e1, 870, C["box"], C["later"], r=12, dash="8 6")
text((e0 + e1) / 2, 730, "GPS + compass", 17, "bold", C["later"], "middle")
text((e0 + e1) / 2, 754, "later stage, not bought", 14, fill=C["later"], anchor="middle")
for name, y in later:
    wire([(x1, y), (e0, y)], C["later"], 3, halo=False, dash="8 6")

# Mac, Wi-Fi and USB
rect(1330, 960, 1760, 1090, "#E9ECEF", "#ADB5BD", r=14)
text(1545, 998, "Mac", 20, "bold", anchor="middle")
text(1545, 1024, "QGroundControl / our Python tool", 14, anchor="middle")
text(1545, 1046, "+ PS / Xbox gamepad", 14, anchor="middle")
wire([(e1, 400), (1660, 400), (1660, 960)], C["usb"], 3, halo=False, dash="4 7")
for r in (14, 24, 34):
    out.append(f'<path d="M {1660 - r * 0.7:.1f} {470 - r * 0.7:.1f} A {r} {r} 0 0 1 {1660 + r * 0.7:.1f} {470 - r * 0.7:.1f}" '
               f'fill="none" stroke="{C["usb"]}" stroke-width="3"/>')
text(1680, 520, "home Wi-Fi", 14, "bold", C["usb"])
text(1680, 540, "MAVLink over UDP", 13, fill=C["muted"])
wire([(970, y1), (970, 1020), (1330, 1020)], C["usb"], 3, halo=False)
text(1150, 1012, "USB-A → USB-C cable, setup only", 13, fill=C["muted"], anchor="middle")

# ------------------------------------------------------------------------------------------ top view
rect(40, 940, 460, 1400, C["box"], "#CED4DA", r=14)
text(60, 970, "Top view, front up", 16, "bold")
cx, cy = 250, 1180
for (mx, my), (m, _, rot) in zip([(1, -1), (-1, 1), (-1, -1), (1, 1)], MOTORS):
    px, py = cx + mx * 120, cy + my * 120
    wire([(cx, cy), (px, py)], "#E03131", 12, halo=False)
for (mx, my), (m, _, rot) in zip([(1, -1), (-1, 1), (-1, -1), (1, 1)], MOTORS):
    px, py = cx + mx * 120, cy + my * 120
    out.append(f'<circle cx="{px}" cy="{py}" r="26" fill="#C0C4C9" stroke="#6C757D" stroke-width="2"/>')
    text(px, py + 6, m, 16, "bold", anchor="middle")
    arc_arrow(px, py, 38, rot == "CW", C["ink"])
    text(px + mx * 0, py + my * 62 + (5 if my > 0 else 0), rot, 13, "bold", C["muted"], "middle")
rect(cx - 26, cy - 60, cx + 26, cy + 70, "#F1F3F5", "#868E96", r=8)
rect(cx - 18, cy - 50, cx + 18, cy - 14, C["fc"], r=3)
out.append(f'<path d="M {cx + 10} {cy - 32} L {cx - 10} {cy - 32}" stroke="#FFFFFF" stroke-width="3" marker-end="url(#ahw)"/>')
out.append('<defs><marker id="ahw" viewBox="0 0 10 10" refX="5" refY="5" markerWidth="4" markerHeight="4" '
           'orient="auto-start-reverse"><path d="M0,0 L10,5 L0,10 z" fill="#FFFFFF"/></marker></defs>')
rect(cx + 18, cy - 38, cx + 26, cy - 26, "#ADB5BD", r=1)
rect(cx - 12, cy - 4, cx + 12, cy + 60, C["esp"], r=3)
text(cx + 62, cy - 26, "FC, USB to the right", 13, "bold", C["fc"])
text(cx + 52, cy + 34, "ESP32", 13, "bold", C["esp"])
out.append(f'<path d="M {cx} {cy - 140} L {cx} {cy - 196}" stroke="{C["ink"]}" stroke-width="3" marker-end="url(#ah)"/>')
text(cx + 12, cy - 176, "FRONT", 14, "bold")
text(60, 1388, "ArduCopter Quad X numbering; propeller direction set in phase 4", 12, fill=C["muted"])

# ------------------------------------------------------------------------------------------ rules
rect(800, 1120, 1760, 1430, C["box"], "#CED4DA", r=14)
text(820, 1150, "Before the battery is plugged in for the first time", 16, "bold")
notes = [
    "1. No propellers on the motors for any bench step (phases 2 to 4). Battery unplugged while soldering.",
    "2. Multimeter: no continuity between + and − of the harness; T-plug polarity checked against the battery's own plug.",
    "3. First power-up (D23): multimeter checks first, then a brief plug-in with a hand on the plug; a small spark is normal.",
    "4. ESC red BEC wire (middle wire of the 3-pin plug): cut back and insulate on all four ESCs;",
    "    the flight controller's own 5 V regulator feeds the controller and the ESP32.",
    "5. Motor phases: any order; swapping any two wires reverses the rotation (3.5 mm bullets make that easy).",
    "6. Flash ArduCopter and plug the 8-wire cable in before mounting: BOOT button and sockets are on the underside.",
    "7. Cable wires: find each one by continuity to the pad of the same name on the pad side; never trust colours.",
    "8. The cable's Vbat wire carries battery voltage: insulate it first. The cable's Curr and RX3 wires are not used: insulate each end.",
    "9. When the ESP32 is plugged into the Mac by USB, keep the drone battery unplugged.",
]
for i, s in enumerate(notes):
    text(838 if s.startswith("    ") else 820, 1180 + i * 26, s.strip(), 14)       # ten lines: the box ends at 1430

out.append("</svg>")
(HERE / "Q450_wiring.svg").write_text("\n".join(out), encoding="utf-8")
print("WROTE", HERE / "Q450_wiring.svg")
