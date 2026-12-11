// AeroDeck brand kit: every logo file, the app icons and the brand colours of the Xcode asset catalog, made from
// the official geometry and palette of Belal's brief (docs/BRIEF_BRAND_AERODECK.md). Edit this file, never the outputs.
//
//   cd app && swift Brand/make_brand.swift
//
// Writes Brand/svg, Brand/png, Brand/pdf and, in Q450Cockpit/Assets.xcassets, AppIcon, the brand colour sets and
// the vector images Wordmark, Tagline and ReportLogo. The wordmark and tagline are IBM Plex Sans (SIL Open Font
// License 1.1, Brand/fonts) turned into outlines, so no font is installed or shipped with the app.
import AppKit
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

let brand = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let assets = brand.deletingLastPathComponent().appendingPathComponent("Q450Cockpit/Assets.xcassets")
let fm = FileManager.default

// MARK: Palette (brief, section 3) and the light-mode counterparts (decision D70)

struct RGB {
    let hex: UInt32
    init(_ hex: UInt32) { self.hex = hex }
    var r: CGFloat { CGFloat((hex >> 16) & 0xFF) / 255 }
    var g: CGFloat { CGFloat((hex >> 8) & 0xFF) / 255 }
    var b: CGFloat { CGFloat(hex & 0xFF) / 255 }
    func cg(_ alpha: CGFloat = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: alpha) }
    var css: String { String(format: "#%06X", hex) }
}

let navy = RGB(0x0C1422), blue = RGB(0x42B9ED), secondary = RGB(0x8DB1CC), muted = RGB(0x71869C), white = RGB(0xFFFFFF)
/// Light mode: the brand blue as a text and control colour is too pale on white (2.2:1); this deeper blue is 5.3:1 on
/// white and 4.8:1 on the light background.
let blueDeep = RGB(0x0B72A8)
let lightBackground = RGB(0xF2F5F8), lightSecondary = RGB(0x3D5A73), lightMuted = RGB(0x5E7185)
let surfaceDark = RGB(0x121D31), raisedDark = RGB(0x1A2840), hairlineDark = RGB(0x24344F), hairlineLight = RGB(0xDCE3EA)

// MARK: The official mark, in the brief's SVG units (viewBox 0 0 100 80, y down)

let outerPoints: [CGPoint] = [(50, 8), (93, 64), (65, 52), (50, 73), (35, 52), (7, 64)].map { CGPoint(x: $0.0, y: $0.1) }
let innerPoints: [CGPoint] = [(50, 26), (64, 47), (50, 40), (36, 47)].map { CGPoint(x: $0.0, y: $0.1) }
/// The drawn extent of the mark inside the viewBox: x 7...93, y 8...73.
let markBox = CGRect(x: 7, y: 8, width: 86, height: 65)

func polygon(_ points: [CGPoint], _ t: CGAffineTransform) -> CGPath {
    let path = CGMutablePath()
    path.addLines(between: points.map { $0.applying(t) }, transform: .identity)
    path.closeSubpath()
    return path
}

/// Maps the mark's drawn extent onto `rect` (CoreGraphics, y up), keeping its proportions; `rect` sets the width.
func markTransform(width: CGFloat, centre: CGPoint) -> CGAffineTransform {
    let s = width / markBox.width
    let h = markBox.height * s
    // svg (x, y) -> (cx - w/2 + (x - 7) s, cy + h/2 - (y - 8) s)
    return CGAffineTransform(a: s, b: 0, c: 0, d: -s, tx: centre.x - width / 2 - markBox.minX * s, ty: centre.y + h / 2 + markBox.minY * s)
}

/// The mark. `inner` nil: the inner chevron is cut out (transparent), otherwise filled with that colour.
func drawMark(_ ctx: CGContext, width: CGFloat, centre: CGPoint, outer: CGColor, inner: CGColor?) {
    let t = markTransform(width: width, centre: centre)
    let o = polygon(outerPoints, t), i = polygon(innerPoints, t)
    if let inner {
        ctx.addPath(o); ctx.setFillColor(outer); ctx.fillPath()
        ctx.addPath(i); ctx.setFillColor(inner); ctx.fillPath()
    } else {
        let both = CGMutablePath(); both.addPath(o); both.addPath(i)
        ctx.addPath(both); ctx.setFillColor(outer); ctx.fillPath(using: .evenOdd)
    }
}

// MARK: Output helpers

func write(_ data: Data, _ path: String) {
    let url = brand.appendingPathComponent(path)
    try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! data.write(to: url)
}

func pngData(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) -> Data {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setShouldAntialias(true); ctx.setAllowsAntialiasing(true); ctx.interpolationQuality = .high
    draw(ctx)
    let out = NSMutableData()
    let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
    CGImageDestinationFinalize(dest)
    return out as Data
}

func pdfData(_ size: CGSize, _ draw: (CGContext) -> Void) -> Data {
    let out = NSMutableData()
    var box = CGRect(origin: .zero, size: size)
    let ctx = CGContext(consumer: CGDataConsumer(data: out)!, mediaBox: &box, [kCGPDFContextCreator as String: "AeroDeck brand kit"] as CFDictionary)!
    ctx.beginPDFPage(nil); draw(ctx); ctx.endPDFPage(); ctx.closePDF()
    return out as Data
}

func num(_ v: CGFloat) -> String {
    let s = String(format: "%.2f", v)
    return s.hasSuffix(".00") ? String(s.dropLast(3)) : s.hasSuffix("0") ? String(s.dropLast()) : s
}

/// SVG path data of a CoreGraphics path drawn in a box of height `height` (flips y).
func svgPath(_ path: CGPath, height: CGFloat) -> String {
    var d = ""
    func p(_ pt: CGPoint) -> String { "\(num(pt.x)) \(num(height - pt.y))" }
    path.applyWithBlock { element in
        let e = element.pointee
        switch e.type {
        case .moveToPoint: d += "M" + p(e.points[0])
        case .addLineToPoint: d += "L" + p(e.points[0])
        case .addQuadCurveToPoint: d += "Q" + p(e.points[0]) + " " + p(e.points[1])
        case .addCurveToPoint: d += "C" + p(e.points[0]) + " " + p(e.points[1]) + " " + p(e.points[2])
        case .closeSubpath: d += "Z"
        @unknown default: break
        }
    }
    return d
}

// MARK: Wordmark and tagline as outlines

func font(_ file: String, _ size: CGFloat) -> CTFont {
    let provider = CGDataProvider(url: brand.appendingPathComponent("fonts/" + file) as CFURL)!
    return CTFontCreateWithGraphicsFont(CGFont(provider)!, size, nil, nil)
}

/// Outlines of `text` with the baseline at y = 0 (y up). `tracking`: extra space after each letter, in em.
func outline(_ text: String, _ file: String, size: CGFloat, tracking: CGFloat = 0) -> CGPath {
    let f = font(file, size)
    let attributes = [NSAttributedString.Key(kCTFontAttributeName as String): f,
                      NSAttributedString.Key(kCTKernAttributeName as String): tracking * size] as [NSAttributedString.Key: Any]
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
    let path = CGMutablePath()
    for run in CTLineGetGlyphRuns(line) as! [CTRun] {
        let count = CTRunGetGlyphCount(run)
        var glyphs = [CGGlyph](repeating: 0, count: count), positions = [CGPoint](repeating: .zero, count: count)
        CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
        CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)
        for k in 0..<count {
            if let glyph = CTFontCreatePathForGlyph(f, glyphs[k], nil) {
                path.addPath(glyph, transform: CGAffineTransform(translationX: positions[k].x, y: positions[k].y))
            }
        }
    }
    return path
}

/// Moves a path so that its drawn extent starts at (x, y).
func placed(_ path: CGPath, x: CGFloat, y: CGFloat) -> CGPath {
    let b = path.boundingBoxOfPath
    let moved = CGMutablePath()
    moved.addPath(path, transform: CGAffineTransform(translationX: x - b.minX, y: y - b.minY))
    return moved
}

/// The wordmark: IBM Plex Sans SemiBold, slightly tightened. Cap height = `cap`.
func wordmark(cap: CGFloat) -> CGPath {
    let capHeight = CTFontGetCapHeight(font("IBMPlexSans-SemiBold.ttf", 1000)) / 1000
    return outline("AeroDeck", "IBMPlexSans-SemiBold.ttf", size: cap / capHeight, tracking: -0.01)
}

/// The tagline set as wide as `width`: IBM Plex Sans Medium, letter-spaced to fill the width exactly.
func tagline(cap: CGFloat, width: CGFloat) -> CGPath {
    let text = "INTELLIGENT FLIGHT CONTROL"
    let capHeight = CTFontGetCapHeight(font("IBMPlexSans-Medium.ttf", 1000)) / 1000
    let size = cap / capHeight
    var tracking: CGFloat = 0.2
    for _ in 0..<30 {
        let w = outline(text, "IBMPlexSans-Medium.ttf", size: size, tracking: tracking).boundingBoxOfPath.width
        tracking += (width - w) / (CGFloat(text.count - 1) * size)
    }
    return outline(text, "IBMPlexSans-Medium.ttf", size: size, tracking: tracking)
}

// MARK: Lockups

enum Tone { case onDark, onLight }

struct Lockup {
    var size: CGSize
    var parts: [(path: CGPath, color: RGB)]
    var markWidth: CGFloat, markCentre: CGPoint
    var background: RGB?
}

/// Mark left, wordmark and tagline right. `markHeight` sets the scale; margins are half the mark's height.
func horizontalLockup(markHeight m: CGFloat, tone: Tone, background: Bool, margin: CGFloat? = nil) -> Lockup {
    let pad = margin ?? m * 0.5
    let markWidth = m * markBox.width / markBox.height
    let word = wordmark(cap: m * 0.40)
    let wordBox = word.boundingBoxOfPath
    let tag = tagline(cap: m * 0.105, width: wordBox.width)
    let gap = m * 0.17
    let blockHeight = wordBox.height + gap + tag.boundingBoxOfPath.height
    let textX = pad + markWidth + m * 0.30
    let size = CGSize(width: textX + wordBox.width + pad, height: m + 2 * pad)
    let blockBottom = size.height / 2 - blockHeight / 2
    let tagPlaced = placed(tag, x: textX, y: blockBottom)
    let wordPlaced = placed(word, x: textX, y: blockBottom + tag.boundingBoxOfPath.height + gap)
    let light = tone == .onLight
    return Lockup(size: size, parts: [(wordPlaced, light ? navy : white), (tagPlaced, light ? lightMuted : secondary)],
                  markWidth: markWidth, markCentre: CGPoint(x: pad + markWidth / 2, y: size.height / 2), background: background ? (light ? white : navy) : nil)
}

/// Mark above, wordmark and tagline centred below.
func stackedLockup(markHeight m: CGFloat, tone: Tone, background: Bool) -> Lockup {
    let pad = m * 0.5
    let markWidth = m * markBox.width / markBox.height
    let word = wordmark(cap: m * 0.36)
    let wordBox = word.boundingBoxOfPath
    let tag = tagline(cap: m * 0.095, width: wordBox.width)
    let tagBox = tag.boundingBoxOfPath
    let width = max(markWidth, wordBox.width) + 2 * pad
    let height = pad + tagBox.height + m * 0.16 + wordBox.height + m * 0.36 + m + pad
    let tagPlaced = placed(tag, x: (width - tagBox.width) / 2, y: pad)
    let wordPlaced = placed(word, x: (width - wordBox.width) / 2, y: pad + tagBox.height + m * 0.16)
    let light = tone == .onLight
    return Lockup(size: CGSize(width: width, height: height),
                  parts: [(wordPlaced, light ? navy : white), (tagPlaced, light ? lightMuted : secondary)],
                  markWidth: markWidth, markCentre: CGPoint(x: width / 2, y: height - pad - m / 2), background: background ? (light ? white : navy) : nil)
}

func draw(_ l: Lockup, _ ctx: CGContext) {
    if let bg = l.background { ctx.setFillColor(bg.cg()); ctx.fill(CGRect(origin: .zero, size: l.size)) }
    // Lockups carry the official two-colour mark (navy chevron), on dark and on light grounds alike.
    drawMark(ctx, width: l.markWidth, centre: l.markCentre, outer: blue.cg(), inner: navy.cg())
    for part in l.parts { ctx.addPath(part.path); ctx.setFillColor(part.color.cg()); ctx.fillPath() }
}

func svg(_ l: Lockup) -> String {
    let h = l.size.height
    let t = markTransform(width: l.markWidth, centre: l.markCentre)
    var body = ""
    if let bg = l.background { body += "  <rect width=\"\(num(l.size.width))\" height=\"\(num(h))\" fill=\"\(bg.css)\"/>\n" }
    body += "  <path fill=\"\(blue.css)\" d=\"\(svgPath(polygon(outerPoints, t), height: h))\"/>\n"
    body += "  <path fill=\"\(navy.css)\" d=\"\(svgPath(polygon(innerPoints, t), height: h))\"/>\n"
    for part in l.parts { body += "  <path fill=\"\(part.color.css)\" d=\"\(svgPath(part.path, height: h))\"/>\n" }
    return """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 \(num(l.size.width)) \(num(h))" role="img" aria-label="AeroDeck, Intelligent Flight Control">
        \(body)</svg>

        """
}

// MARK: App icon art

/// Superellipse close to Apple's icon outline (|x|^5 + |y|^5 = 1), in `rect`.
func squircle(_ rect: CGRect) -> CGPath {
    let path = CGMutablePath()
    let n: CGFloat = 5, steps = 720
    for k in 0...steps {
        let a = CGFloat(k) / CGFloat(steps) * 2 * .pi
        let c = cos(a), s = sin(a)
        let x = pow(abs(c), 2 / n) * (c < 0 ? -1 : 1), y = pow(abs(s), 2 / n) * (s < 0 ? -1 : 1)
        let pt = CGPoint(x: rect.midX + x * rect.width / 2, y: rect.midY + y * rect.height / 2)
        k == 0 ? path.move(to: pt) : path.addLine(to: pt)
    }
    path.closeSubpath()
    return path
}

enum IconStyle { case color, dark, tinted }

/// The icon's artwork in a square of side `s` at `origin`: navy night sky, a faint attitude ring, the mark.
/// `detail` false for the smallest Mac sizes (ring and ticks would only blur).
func iconArt(_ ctx: CGContext, origin: CGPoint, s: CGFloat, style: IconStyle, detail: Bool) {
    let centre = CGPoint(x: origin.x + s / 2, y: origin.y + s / 2)
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    if style == .color {
        let sky = CGGradient(colorsSpace: space, colors: [RGB(0x17283F).cg(), navy.cg(), RGB(0x070C15).cg()] as CFArray, locations: [0, 0.55, 1])!
        ctx.drawLinearGradient(sky, start: CGPoint(x: centre.x, y: origin.y + s), end: CGPoint(x: centre.x, y: origin.y), options: [])
    }
    if style != .tinted {
        let glow = CGGradient(colorsSpace: space, colors: [blue.cg(style == .dark ? 0.30 : 0.26), blue.cg(0)] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(glow, startCenter: CGPoint(x: centre.x, y: centre.y + s * 0.02), startRadius: 0,
                               endCenter: CGPoint(x: centre.x, y: centre.y + s * 0.02), endRadius: s * 0.47, options: [])
    }
    if detail && style != .tinted {
        // Attitude-indicator ring with bank marks at 0, ±30 and ±60 degrees, and two horizon stubs.
        let r = s * 0.395
        ctx.setStrokeColor(blue.cg(0.16)); ctx.setLineWidth(s * 0.005)
        ctx.addEllipse(in: CGRect(x: centre.x - r, y: centre.y - r, width: 2 * r, height: 2 * r)); ctx.strokePath()
        ctx.setStrokeColor(blue.cg(0.34)); ctx.setLineCap(.round)
        for deg in [-60.0, -30, 0, 30, 60] {
            let a = (90 - deg) * .pi / 180
            let long = deg == 0 ? 0.05 : 0.03
            ctx.setLineWidth(s * (deg == 0 ? 0.009 : 0.007))
            ctx.move(to: CGPoint(x: centre.x + cos(a) * r, y: centre.y + sin(a) * r))
            ctx.addLine(to: CGPoint(x: centre.x + cos(a) * (r - s * long), y: centre.y + sin(a) * (r - s * long)))
            ctx.strokePath()
        }
        ctx.setStrokeColor(blue.cg(0.22)); ctx.setLineWidth(s * 0.006)
        for side in [-1.0, 1.0] {
            ctx.move(to: CGPoint(x: centre.x + side * (r - s * 0.045), y: centre.y))
            ctx.addLine(to: CGPoint(x: centre.x + side * (r + s * 0.045), y: centre.y))
            ctx.strokePath()
        }
    }
    let width = s * (detail ? 0.56 : 0.68)
    ctx.saveGState()
    if style != .tinted {
        ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.035, color: CGColor(gray: 0, alpha: 0.5))
    }
    drawMark(ctx, width: width, centre: CGPoint(x: centre.x, y: centre.y + s * 0.01), outer: style == .tinted ? CGColor(gray: 0.96, alpha: 1) : blue.cg(), inner: nil)
    ctx.restoreGState()
}

/// iOS: full square, the system rounds it.
func iosIcon(_ style: IconStyle) -> Data {
    pngData(1024, 1024) { ctx in iconArt(ctx, origin: .zero, s: 1024, style: style, detail: true) }
}

/// macOS: Apple's grid, a 824/1024 body with a soft shadow and a faint edge light.
func macIcon(_ px: Int) -> Data {
    pngData(px, px) { ctx in
        let k = CGFloat(px) / 1024
        let body = CGRect(x: 100 * k, y: 100 * k, width: 824 * k, height: 824 * k)
        let shape = squircle(body)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -10 * k), blur: 22 * k, color: CGColor(gray: 0, alpha: 0.38))
        ctx.addPath(shape); ctx.setFillColor(navy.cg()); ctx.fillPath()
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(shape); ctx.clip()
        iconArt(ctx, origin: body.origin, s: body.width, style: .color, detail: px >= 128)
        ctx.restoreGState()
        if px >= 64 {
            ctx.addPath(shape); ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.10)); ctx.setLineWidth(max(1, 3 * k)); ctx.strokePath()
        }
    }
}

// MARK: Asset catalog helpers

func json(_ object: Any) -> Data {
    try! JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
}

func writeAsset(_ relative: String, _ data: Data) {
    let url = assets.appendingPathComponent(relative)
    try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! data.write(to: url)
}

func colorComponents(_ c: RGB) -> [String: Any] {
    ["color-space": "srgb", "components": ["red": String(format: "%.3f", c.r), "green": String(format: "%.3f", c.g), "blue": String(format: "%.3f", c.b), "alpha": "1.000"]]
}

func colorSet(_ name: String, light: RGB, dark: RGB) {
    writeAsset("\(name).colorset/Contents.json", json([
        "colors": [
            ["idiom": "universal", "color": colorComponents(light)],
            ["idiom": "universal", "appearances": [["appearance": "luminosity", "value": "dark"]], "color": colorComponents(dark)],
        ],
        "info": ["author": "xcode", "version": 1],
    ]))
}

func vectorImage(_ name: String, _ pdf: Data, template: Bool) {
    writeAsset("\(name).imageset/\(name).pdf", pdf)
    var properties: [String: Any] = ["preserves-vector-representation": true]
    if template { properties["template-rendering-intent"] = "template" }
    writeAsset("\(name).imageset/Contents.json", json([
        "images": [["idiom": "universal", "filename": "\(name).pdf"]],
        "info": ["author": "xcode", "version": 1],
        "properties": properties,
    ]))
}

/// One path as a tight PDF (for the template images Wordmark and Tagline).
func tightPDF(_ path: CGPath) -> Data {
    let b = path.boundingBoxOfPath
    return pdfData(b.size) { ctx in
        ctx.translateBy(x: -b.minX, y: -b.minY)
        ctx.addPath(path); ctx.setFillColor(CGColor(gray: 0, alpha: 1)); ctx.fillPath()
    }
}

// MARK: Make everything

// 1. The official mark, as delivered, and its variants.
let original = """
    <svg xmlns="http://www.w3.org/2000/svg"
         viewBox="0 0 100 80">
      <path
        d="M50 8 L93 64 L65 52 L50 73 L35 52 L7 64 Z"
        fill="#42B9ED"/>
      <path
        d="M50 26 L64 47 L50 40 L36 47 Z"
        fill="#0C1422"/>
    </svg>

    """
write(Data(original.utf8), "svg/aerodeck-mark-official.svg")
func knockoutSVG(_ fill: RGB) -> String {
    """
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 80" role="img" aria-label="AeroDeck">
      <path fill="\(fill.css)" fill-rule="evenodd" d="M50 8 L93 64 L65 52 L50 73 L35 52 L7 64 Z M50 26 L64 47 L50 40 L36 47 Z"/>
    </svg>

    """
}
write(Data(knockoutSVG(blue).utf8), "svg/aerodeck-mark-transparent.svg")
write(Data(knockoutSVG(white).utf8), "svg/aerodeck-mark-white.svg")
write(Data(knockoutSVG(navy).utf8), "svg/aerodeck-mark-navy.svg")
write(Data("""
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 120 120" role="img" aria-label="AeroDeck">
      <rect width="120" height="120" rx="27" fill="\(navy.css)"/>
      <path fill="\(blue.css)" fill-rule="evenodd" transform="translate(10 18)" d="M50 8 L93 64 L65 52 L50 73 L35 52 L7 64 Z M50 26 L64 47 L50 40 L36 47 Z"/>
    </svg>

    """.utf8), "svg/aerodeck-tile.svg")

for px in [64, 128, 256, 512, 1024] {
    let h = Int((CGFloat(px) * 80 / 100).rounded())
    let c = CGPoint(x: CGFloat(px) / 2, y: CGFloat(h) - (40.5 * CGFloat(px) / 100))
    write(pngData(px, h) { drawMark($0, width: CGFloat(px) * 0.86, centre: c, outer: blue.cg(), inner: navy.cg()) }, "png/mark/aerodeck-mark-official-\(px).png")
    write(pngData(px, h) { drawMark($0, width: CGFloat(px) * 0.86, centre: c, outer: blue.cg(), inner: nil) }, "png/mark/aerodeck-mark-transparent-\(px).png")
    write(pngData(px, h) { drawMark($0, width: CGFloat(px) * 0.86, centre: c, outer: white.cg(), inner: nil) }, "png/mark/aerodeck-mark-white-\(px).png")
    write(pngData(px, h) { drawMark($0, width: CGFloat(px) * 0.86, centre: c, outer: navy.cg(), inner: nil) }, "png/mark/aerodeck-mark-navy-\(px).png")
}

// 2. Lockups: horizontal and stacked, for dark and light grounds, with and without background.
for (tone, name) in [(Tone.onDark, "dark"), (.onLight, "light")] {
    for filled in [true, false] {
        let suffix = filled ? name : "\(name)-transparent"
        let h = horizontalLockup(markHeight: 100, tone: tone, background: filled)
        write(Data(svg(h).utf8), "svg/aerodeck-lockup-horizontal-\(suffix).svg")
        write(pdfData(h.size) { draw(h, $0) }, "pdf/aerodeck-lockup-horizontal-\(suffix).pdf")
        let big = horizontalLockup(markHeight: 240, tone: tone, background: filled)
        write(pngData(Int(big.size.width), Int(big.size.height)) { draw(big, $0) }, "png/lockup/aerodeck-lockup-horizontal-\(suffix).png")
        let st = stackedLockup(markHeight: 100, tone: tone, background: filled)
        write(Data(svg(st).utf8), "svg/aerodeck-lockup-stacked-\(suffix).svg")
        write(pdfData(st.size) { draw(st, $0) }, "pdf/aerodeck-lockup-stacked-\(suffix).pdf")
        let stBig = stackedLockup(markHeight: 260, tone: tone, background: filled)
        write(pngData(Int(stBig.size.width), Int(stBig.size.height)) { draw(stBig, $0) }, "png/lockup/aerodeck-lockup-stacked-\(suffix).png")
    }
}

// 3. Report header: the light horizontal lockup with tight margins, for printed and exported flight reports.
let report = horizontalLockup(markHeight: 100, tone: .onLight, background: false, margin: 6)
write(pdfData(report.size) { draw(report, $0) }, "pdf/aerodeck-report-header.pdf")
for scale in [1, 2, 3] {
    let r = horizontalLockup(markHeight: 40 * CGFloat(scale), tone: .onLight, background: false, margin: 2.4 * CGFloat(scale))
    write(pngData(Int(r.size.width.rounded(.up)), Int(r.size.height.rounded(.up))) { draw(r, $0) }, "png/report/aerodeck-report-header@\(scale)x.png")
}

// 4. README banner (dark, wide).
do {
    let w = 1600, h = 520
    let banner = pngData(w, h) { ctx in
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let sky = CGGradient(colorsSpace: space, colors: [RGB(0x132238).cg(), navy.cg(), RGB(0x080D17).cg()] as CFArray, locations: [0, 0.5, 1])!
        ctx.drawLinearGradient(sky, start: CGPoint(x: 0, y: CGFloat(h)), end: CGPoint(x: 0, y: 0), options: [])
        ctx.setStrokeColor(blue.cg(0.06)); ctx.setLineWidth(1)
        for x in stride(from: 0, through: w, by: 40) { ctx.move(to: CGPoint(x: x, y: 0)); ctx.addLine(to: CGPoint(x: x, y: h)) }
        for y in stride(from: 0, through: h, by: 40) { ctx.move(to: CGPoint(x: 0, y: y)); ctx.addLine(to: CGPoint(x: w, y: y)) }
        ctx.strokePath()
        let glow = CGGradient(colorsSpace: space, colors: [blue.cg(0.20), blue.cg(0)] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 520, y: 260), startRadius: 0, endCenter: CGPoint(x: 520, y: 260), endRadius: 420, options: [])
        var l = horizontalLockup(markHeight: 170, tone: .onDark, background: false)
        l.background = nil
        ctx.translateBy(x: (CGFloat(w) - l.size.width) / 2, y: (CGFloat(h) - l.size.height) / 2)
        draw(l, ctx)
    }
    write(banner, "png/aerodeck-banner.png")
}

// 5. App icons: macOS sizes and the iOS 1024 in its three appearances.
let macSizes: [(points: Int, scale: Int)] = [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)]
var iconImages: [[String: Any]] = []
for (styleName, style, appearance) in [("ios", IconStyle.color, nil), ("ios-dark", .dark, "dark"), ("ios-tinted", .tinted, "tinted")] as [(String, IconStyle, String?)] {
    let file = "AppIcon-\(styleName)-1024.png"
    let data = iosIcon(style)
    writeAsset("AppIcon.appiconset/\(file)", data)
    write(data, "png/icon/\(file)")
    var entry: [String: Any] = ["idiom": "universal", "platform": "ios", "size": "1024x1024", "filename": file]
    if let appearance { entry["appearances"] = [["appearance": "luminosity", "value": appearance]] }
    iconImages.append(entry)
}
for (points, scale) in macSizes {
    let px = points * scale
    let file = "AppIcon-mac-\(points)@\(scale)x.png"
    let data = macIcon(px)
    writeAsset("AppIcon.appiconset/\(file)", data)
    write(data, "png/icon/\(file)")
    iconImages.append(["idiom": "mac", "scale": "\(scale)x", "size": "\(points)x\(points)", "filename": file])
}
write(macIcon(1024), "png/icon/AppIcon-mac-1024.png")
writeAsset("AppIcon.appiconset/Contents.json", json(["images": iconImages, "info": ["author": "xcode", "version": 1]]))

// 6. Brand colours (light / dark) and the vector images the app draws with.
colorSet("AccentColor", light: blueDeep, dark: blue)
colorSet("BrandBlue", light: blueDeep, dark: blue)
colorSet("BrandBackground", light: lightBackground, dark: navy)
colorSet("BrandSurface", light: white, dark: surfaceDark)
colorSet("BrandSurfaceRaised", light: RGB(0xF7F9FB), dark: raisedDark)
colorSet("BrandHairline", light: hairlineLight, dark: hairlineDark)
colorSet("BrandTextPrimary", light: navy, dark: white)
colorSet("BrandTextSecondary", light: lightSecondary, dark: secondary)
colorSet("BrandTextMuted", light: lightMuted, dark: muted)
// Text and symbols on a filled accent control: white on the deep light-mode blue (5.3:1), navy on the logo blue of dark mode (7.5:1; white there would be 2.2:1).
colorSet("BrandOnAccent", light: white, dark: navy)
vectorImage("Wordmark", tightPDF(wordmark(cap: 100)), template: true)
let wordWidth = wordmark(cap: 100).boundingBoxOfPath.width
vectorImage("Tagline", tightPDF(tagline(cap: 100 * 0.105 / 0.40, width: wordWidth)), template: true)
vectorImage("ReportLogo", pdfData(report.size) { draw(report, $0) }, template: false)

print("brand kit written to \(brand.path) and \(assets.path)")

// The proportions the app's SwiftUI lockup (Q450Cockpit/Brand.swift) uses, printed for reference.
let w100 = wordmark(cap: 100).boundingBoxOfPath
let t100 = tagline(cap: 100 * 0.105 / 0.40, width: w100.width).boundingBoxOfPath
print(String(format: "wordmark at cap height 100: %.1f x %.1f (height / cap %.4f); tagline: %.1f x %.1f (height / cap %.4f)",
             w100.width, w100.height, w100.height / 100, t100.width, t100.height, t100.height / (100 * 0.105 / 0.40)))
