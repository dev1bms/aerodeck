# AeroDeck brand kit

*[image kept in the private lab notebook: aerodeck-banner.png]*

**AeroDeck · INTELLIGENT FLIGHT CONTROL.** A professional drone ground control station for macOS and iOS.
AeroDeck is the product. Q450-P1 is only the first aircraft it flies, so the brand never shows an aircraft model.

- Brief: `docs/BRIEF_BRAND_AERODECK.md`, Belal's text as delivered.
- Decision: D70 in `docs/DECISIONS.md`.
- All of these files come from `make_brand.swift`; edit the script, never the outputs:

```bash
cd app && swift Brand/make_brand.swift
```

## Logo

The official mark is the brief's geometry, unchanged: a delta wing and an arrow pointing up.

| Part | Path (viewBox `0 0 100 80`) | Fill |
|---|---|---|
| Wing | `M50 8 L93 64 L65 52 L50 73 L35 52 L7 64 Z` | `#42B9ED` |
| Chevron | `M50 26 L64 47 L50 40 L36 47 Z` | `#0C1422` |

| File | Use |
|---|---|
| `svg/aerodeck-mark-official.svg` | The brief's file, byte for byte. |
| `svg/aerodeck-mark-transparent.svg`, `png/mark/*-transparent-*.png` | Blue wing with the chevron cut out: works on any ground. |
| `svg/aerodeck-mark-white.svg`, `…-navy.svg` | One colour, chevron cut out: for print, embossing, photos. |
| `svg/aerodeck-tile.svg` | Mark on a navy rounded tile: avatars, favicons. |
| `svg|pdf|png/aerodeck-lockup-horizontal-{dark,light}[-transparent]` | Mark + wordmark + tagline, side by side. |
| `svg|pdf|png/aerodeck-lockup-stacked-{dark,light}[-transparent]` | The same, stacked: splash screens, square formats. |
| `pdf/aerodeck-report-header.pdf`, `png/report/*@1x/2x/3x` | Light lockup with tight margins: header of flight reports and exported logs. In the app: image `ReportLogo`. |
| `png/aerodeck-banner.png` | Wide dark banner (README, presentations). |

Rules:

- **Geometry.** Never redraw, stretch, rotate, outline or add a perspective to the mark.
- **Colours.** Only the official blue/navy pair or a one-colour white or navy version.
- **Clear space.** Keep a quarter of the mark's height free on every side.
- **Minimum size.** Mark 16 px high. Lockup with tagline 240 px wide, which keeps the tagline’s capitals at 6 px; below that, leave the tagline out.
- **Busy grounds.** On photos and busy grounds, use the tile or the white version.

## Wordmark and type

- **Wordmark.** "AeroDeck" in IBM Plex Sans SemiBold, tracking −1 %, converted to outlines. Its cap height is 0.40 of the mark's height in the horizontal lockup.
- **Tagline.** "INTELLIGENT FLIGHT CONTROL" in IBM Plex Sans Medium, letter-spaced so that it is exactly as wide as the wordmark.
- **Font licence.** IBM Plex: © IBM Corp., SIL Open Font License 1.1 (`fonts/IBM-Plex-LICENSE.txt`, version 3.005). The OFL allows the fonts in logos and commercial products. The app ships outlines only, no font file.
- **Interface text.** The app's own text uses the system font (SF Pro), as native Apple apps do.

## Colours

The brief's palette is the dark theme. The light theme keeps the same hues, deepened where text has to stay readable. Contrast figures use the WCAG formula.

| Role | Dark (brief) | Light | Contrast dark / light |
|---|---|---|---|
| Background | `#0C1422` | `#F2F5F8` | — |
| Surface (cards) | `#121D31` | `#FFFFFF` | — |
| Raised surface | `#1A2840` | `#F7F9FB` | — |
| Hairline | `#24344F` | `#DCE3EA` | — |
| Primary text | `#FFFFFF` | `#0C1422` | 16.9:1 / 18.4:1 on cards |
| Secondary text | `#8DB1CC` | `#3D5A73` | 7.5:1 / 7.2:1 on cards |
| Muted text | `#71869C` | `#5E7185` | 4.5:1 / 5.0:1 on cards |
| Brand blue (controls, links, accent) | `#42B9ED` | `#0B72A8` | 7.5:1 / 5.3:1 on cards |

- **Logo blue.** The logo itself always stays `#42B9ED` with a `#0C1422` chevron. On white, a logo is exempt from text contrast rules.
- **Status colours.** Green, orange and red are the system's own, so they keep their meaning: online, caution, armed or alert. They are never used as brand colours.
- **Asset catalog.** The colours are the colour sets `BrandBackground`, `BrandSurface`, `BrandSurfaceRaised`, `BrandHairline`, `BrandTextPrimary`, `BrandTextSecondary`, `BrandTextMuted`, `BrandBlue`, `BrandOnAccent` and `AccentColor`.
- **Labels on filled accent controls** (`BrandOnAccent`): navy on the logo blue in dark mode (7.5:1; white there would be 2.2:1), white on the deep blue in light mode (5.3:1).

## App icon

The icon shows the mark on a navy night sky, with a soft glow and a faint attitude-indicator ring: bank marks at 0, ±30 and ±60° and two horizon stubs.

| Platform | What is drawn |
|---|---|
| iOS (one 1024 px image) | Full-bleed square; the system rounds it. Also a **dark** version (transparent ground) and a **tinted** version (grey-scale mark). |
| macOS (16 to 1024 px) | Apple's grid: an 824 px body with a soft shadow and a faint edge. At 16 and 32 px the ring is left out and the mark is larger. |

Files: `png/icon/` and `Q450Cockpit/Assets.xcassets/AppIcon.appiconset`.
