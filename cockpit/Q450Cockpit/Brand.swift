import AeroDeckCore
import SwiftUI

/// The AeroDeck identity (decision D70; brief `docs/BRIEF_BRAND_AERODECK.md`; brand kit and guide in `app/Brand`).
/// The logo's geometry and colours come from the brief and never change; the interface colours follow light and dark
/// mode through the asset catalog. AeroDeck is the app; Q450-P1 is only the aircraft it flies today.
enum Brand {
    static let name = "AeroDeck"
    static let tagline = "Intelligent Flight Control"
    static let category = "Drone ground control station"
    /// The aircraft this build is set up for.
    static let currentAircraft = "Q450-P1"

    /// The logo's own colours, the same in light and dark mode.
    static let logoBlue = Color(red: 0x42 / 255.0, green: 0xB9 / 255.0, blue: 0xED / 255.0)
    static let navy = Color(red: 0x0C / 255.0, green: 0x14 / 255.0, blue: 0x22 / 255.0)

    /// Interface colours, light / dark (`Assets.xcassets`, made by `Brand/make_brand.swift`).
    static let accent = Color("BrandBlue")
    static let background = Color("BrandBackground")
    static let surface = Color("BrandSurface")
    static let surfaceRaised = Color("BrandSurfaceRaised")
    static let hairline = Color("BrandHairline")
    static let textPrimary = Color("BrandTextPrimary")
    static let textSecondary = Color("BrandTextSecondary")
    static let textMuted = Color("BrandTextMuted")
    /// Label colour on a filled accent control (`.borderedProminent`): white in light mode, navy in dark mode.
    static let onAccent = Color("BrandOnAccent")

    /// The brief's dark palette, for the panels that stay dark in both modes (welcome, About, connection).
    enum Panel {
        static let top = Color(red: 0x16 / 255.0, green: 0x27 / 255.0, blue: 0x3F / 255.0)
        static let bottom = Color(red: 0x08 / 255.0, green: 0x0E / 255.0, blue: 0x18 / 255.0)
        static let text = Color.white
        static let secondary = Color(red: 0x8D / 255.0, green: 0xB1 / 255.0, blue: 0xCC / 255.0)
        static let muted = Color(red: 0x71 / 255.0, green: 0x86 / 255.0, blue: 0x9C / 255.0)
        static let line = Color(red: 0x42 / 255.0, green: 0xB9 / 255.0, blue: 0xED / 255.0).opacity(0.18)
    }

    /// "0.2.0 (2)".
    static var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }
}

// MARK: The mark

/// The official mark in its own drawn extent: x 7...93 and y 8...73 of the brief's 100 x 80 viewBox.
struct MarkShape: Shape {
    enum Part { case outer, inner, cutOut }
    var part: Part = .cutOut

    static let aspect: CGFloat = 86.0 / 65.0
    private static let outer: [CGPoint] = [(50, 8), (93, 64), (65, 52), (50, 73), (35, 52), (7, 64)].map { CGPoint(x: $0.0, y: $0.1) }
    private static let inner: [CGPoint] = [(50, 26), (64, 47), (50, 40), (36, 47)].map { CGPoint(x: $0.0, y: $0.1) }

    func path(in rect: CGRect) -> Path {
        func map(_ p: CGPoint) -> CGPoint {
            CGPoint(x: rect.minX + (p.x - 7) / 86 * rect.width, y: rect.minY + (p.y - 8) / 65 * rect.height)
        }
        var path = Path()
        if part != .inner { path.addLines(Self.outer.map(map)); path.closeSubpath() }
        if part != .outer { path.addLines(Self.inner.map(map)); path.closeSubpath() }
        return path
    }
}

/// The logo mark. Default: the official two colours. `cutOut`: the chevron shows what lies behind it.
struct BrandMark: View {
    var cutOut = false
    var color: Color = Brand.logoBlue

    var body: some View {
        Group {
            if cutOut {
                MarkShape(part: .cutOut).fill(color, style: FillStyle(eoFill: true))
            } else {
                ZStack {
                    MarkShape(part: .outer).fill(color)
                    MarkShape(part: .inner).fill(Brand.navy)
                }
            }
        }
        .aspectRatio(MarkShape.aspect, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// Mark, wordmark and tagline with the proportions of the brand kit (`Brand/make_brand.swift`): wordmark cap height
/// 0.40 of the mark's height (0.36 stacked), tagline letter-spaced to the wordmark's width.
struct BrandLockup: View {
    enum Layout { case horizontal, stacked }
    var layout: Layout = .horizontal
    /// The mark's height; everything else scales with it.
    var markHeight: CGFloat = 28
    var showsTagline = true
    /// false: wordmark and tagline only, for places where the mark is already shown (the emblem of the brand panels).
    var showsMark = true
    /// On the always-dark brand panels (welcome, About, connection).
    var onPanel = false

    var body: some View {
        let m = markHeight
        Group {
            switch layout {
            case .horizontal:
                HStack(spacing: m * 0.30) {
                    if showsMark { BrandMark().frame(height: m) }
                    VStack(alignment: .leading, spacing: m * 0.17) {
                        word.frame(height: m * 0.40 * 1.0774)
                        if showsTagline { tag.frame(height: m * 0.105 * 1.0344) }
                    }
                }
            case .stacked:
                VStack(spacing: m * 0.36) {
                    if showsMark { BrandMark().frame(height: m) }
                    VStack(spacing: m * 0.16) {
                        word.frame(height: m * 0.36 * 1.0774)
                        if showsTagline { tag.frame(height: m * 0.095 * 1.0344) }
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(showsTagline ? "\(Brand.name), \(Brand.tagline)" : Brand.name)
        .accessibilityAddTraits(.isHeader)
    }

    private var word: some View {
        Image("Wordmark").resizable().renderingMode(.template).scaledToFit()
            .foregroundStyle(onPanel ? Brand.Panel.text : Brand.textPrimary)
    }

    private var tag: some View {
        Image("Tagline").resizable().renderingMode(.template).scaledToFit()
            .foregroundStyle(onPanel ? Brand.Panel.secondary : Brand.textMuted)
    }
}

// MARK: Brand panels

/// The dark instrument-panel ground of the brand moments: night-sky gradient and a faint grid.
struct BrandPanelBackground: View {
    var grid = true

    var body: some View {
        ZStack {
            LinearGradient(colors: [Brand.Panel.top, Brand.navy, Brand.Panel.bottom], startPoint: .top, endPoint: .bottom)
            if grid {
                Canvas { context, size in
                    var lines = Path()
                    stride(from: 0, through: size.width, by: 32).forEach { lines.move(to: CGPoint(x: $0, y: 0)); lines.addLine(to: CGPoint(x: $0, y: size.height)) }
                    stride(from: 0, through: size.height, by: 32).forEach { lines.move(to: CGPoint(x: 0, y: $0)); lines.addLine(to: CGPoint(x: size.width, y: $0)) }
                    context.stroke(lines, with: .color(Brand.logoBlue.opacity(0.05)), lineWidth: 1)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// The attitude ring of the app icon around the mark: a circle with bank marks at 0, ±30 and ±60 degrees and two
/// horizon stubs. `sweep`: a radar sweep turns while the app looks for the aircraft (still with Reduce Motion).
struct InstrumentRing: View {
    var sweep = false
    var tint: Color = Brand.logoBlue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let r = side / 2
            ZStack {
                Circle().stroke(tint.opacity(0.22), lineWidth: max(1, side * 0.006))
                Circle().stroke(tint.opacity(0.08), lineWidth: max(1, side * 0.004)).padding(side * 0.16)
                Canvas { context, size in
                    let c = CGPoint(x: size.width / 2, y: size.height / 2)
                    for deg in [-60.0, -30, 0, 30, 60] {
                        let a = (deg - 90) * .pi / 180
                        let length = side * (deg == 0 ? 0.07 : 0.045)
                        var tick = Path()
                        tick.move(to: CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r))
                        tick.addLine(to: CGPoint(x: c.x + cos(a) * (r - length), y: c.y + sin(a) * (r - length)))
                        context.stroke(tick, with: .color(tint.opacity(0.5)), style: StrokeStyle(lineWidth: max(1.5, side * (deg == 0 ? 0.012 : 0.009)), lineCap: .round))
                    }
                    for side2 in [-1.0, 1.0] {
                        var stub = Path()
                        stub.move(to: CGPoint(x: c.x + side2 * (r - side * 0.06), y: c.y))
                        stub.addLine(to: CGPoint(x: c.x + side2 * (r + side * 0.04), y: c.y))
                        context.stroke(stub, with: .color(tint.opacity(0.35)), style: StrokeStyle(lineWidth: max(1, side * 0.008), lineCap: .round))
                    }
                }
                if sweep {
                    if reduceMotion {
                        Circle().stroke(tint.opacity(0.35), style: StrokeStyle(lineWidth: max(1, side * 0.008), dash: [side * 0.02, side * 0.03]))
                            .padding(side * 0.08)
                    } else {
                        TimelineView(.animation) { timeline in
                            let angle = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.4) / 2.4 * 360
                            Circle()
                                .fill(AngularGradient(colors: [tint.opacity(0), tint.opacity(0), tint.opacity(0.28)], center: .center))
                                .rotationEffect(.degrees(angle))
                                .padding(side * 0.02)
                        }
                    }
                }
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// The mark inside its instrument ring, with the soft glow of the app icon.
struct BrandEmblem: View {
    var size: CGFloat
    var sweep = false

    var body: some View {
        ZStack {
            Circle().fill(RadialGradient(colors: [Brand.logoBlue.opacity(0.28), Brand.logoBlue.opacity(0)], center: .center,
                                         startRadius: 0, endRadius: size * 0.55))
            InstrumentRing(sweep: sweep)
            BrandMark()
                .frame(width: size * 0.54)
                .shadow(color: .black.opacity(0.45), radius: size * 0.03, y: size * 0.015)
        }
        .frame(width: size, height: size)
    }
}
