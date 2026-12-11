import AeroDeckCore
import SwiftUI

/// The AeroDeck look (decision D70): the brand's colours for light and dark mode (asset catalog), cards with a
/// hairline edge like instrument panels, letter-spaced card titles. It replaces the three experimental looks of A2.
struct Look: Equatable {
    var name: String
    var accent: Color
    var background: Color
    var card: Color
    var edge: Color
    var numberDesign: Font.Design
    var forcedScheme: ColorScheme?
    var corner: CGFloat
    var uppercaseTitles: Bool

    static let aeroDeck = Look(name: "AeroDeck", accent: Brand.accent, background: Brand.background, card: Brand.surface, edge: Brand.hairline,
                               numberDesign: .default, forcedScheme: nil, corner: 14, uppercaseTitles: true)
}

extension View {
    /// The card ground of the look: surface colour and a hairline edge.
    func cardChrome(_ look: Look) -> some View {
        background(look.card, in: RoundedRectangle(cornerRadius: look.corner, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: look.corner, style: .continuous).strokeBorder(look.edge, lineWidth: 1))
    }
}

enum Platform {
    #if os(macOS)
    // On current macOS the system's window and control backgrounds are the same colour (white, or one dark grey),
    // so cards drawn with them vanish. Own pair, following light and dark.
    static let groupedBackground = adaptive(light: 0.945, dark: 0.085)
    static let cardBackground = adaptive(light: 1.0, dark: 0.16)

    private static func adaptive(light: CGFloat, dark: CGFloat) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            NSColor(white: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light, alpha: 1)
        })
    }
    #else
    static let groupedBackground = Color(uiColor: .systemGroupedBackground)
    static let cardBackground = Color(uiColor: .secondarySystemGroupedBackground)
    #endif
}

private struct LookKey: EnvironmentKey {
    static let defaultValue = Look.aeroDeck
}

extension EnvironmentValues {
    var look: Look {
        get { self[LookKey.self] }
        set { self[LookKey.self] = newValue }
    }
}

/// What a reading means, shown by colour and by an icon (never by colour alone).
enum Level {
    case unknown, good, caution, alert

    var color: Color {
        switch self {
        case .unknown: .secondary
        case .good: .green
        case .caution: .orange
        case .alert: .red
        }
    }

    var symbol: String {
        switch self {
        case .unknown: "questionmark.circle"
        case .good: "checkmark.circle.fill"
        case .caution: "exclamationmark.triangle.fill"
        case .alert: "xmark.octagon.fill"
        }
    }
}

/// A titled panel. `isOld`: the reading is no longer current; the content is dimmed and the age is shown.
struct Card<Content: View>: View {
    @Environment(\.look) private var look
    var title: LocalizedStringKey
    var systemImage: String
    var age: TimeInterval?
    var isOld = false
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Label(title, systemImage: systemImage)
                    .font(.caption.weight(.semibold))
                    .textCase(look.uppercaseTitles ? .uppercase : nil)
                    .tracking(look.uppercaseTitles ? 0.7 : 0)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if isOld, let age {
                    Text("\(Int(age.rounded())) s ago")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.orange)
                        .accessibilityLabel("reading is \(Int(age.rounded())) seconds old")
                }
            }
            content
                .opacity(isOld ? 0.45 : 1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cardChrome(look)
    }
}

/// A large reading with its unit.
struct BigNumber: View {
    @Environment(\.look) private var look
    var text: String
    var unit: String
    var color: Color = .primary

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(text)
                .font(.system(size: 38, weight: .semibold, design: look.numberDesign))
                .monospacedDigit()
                .foregroundStyle(color)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            Text(unit)
                .font(.title3.weight(.medium))
                .foregroundStyle(.secondary)
        }
    }
}

enum Format {
    static func number(_ value: Double, digits: Int) -> String {
        value.formatted(.number.precision(.fractionLength(digits)))
    }

    static func signed(_ value: Double, digits: Int) -> String {
        // A rounded zero carries no sign: "0.00", not "-0.00".
        let scale = pow(10, Double(digits))
        let rounded = (value * scale).rounded() / scale
        return (rounded == 0 ? 0 : rounded).formatted(.number.precision(.fractionLength(digits)).sign(strategy: .always(includingZero: false)))
    }

    static func seconds(_ value: TimeInterval) -> String {
        value < 10 ? number(value, digits: 1) : number(value, digits: 0)
    }

    static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .standard)
    }

    /// "4 min 12 s", "38 s".
    static func duration(_ seconds: TimeInterval) -> String {
        let whole = Int(seconds.rounded())
        if whole >= 3600 { return "\(whole / 3600) h \(whole % 3600 / 60) min" }
        return whole >= 60 ? "\(whole / 60) min \(whole % 60) s" : "\(whole) s"
    }

    static func bytes(_ count: Int) -> String {
        count.formatted(.byteCount(style: .file))
    }

    /// Parameter values: whole numbers without decimals, the rest as the controller keeps them.
    static func parameter(_ value: Float) -> String {
        value == value.rounded() && abs(value) < 1e7 ? String(Int(value)) : String(value)
    }

    /// A network name shown only by its first letter and length (screenshots never show the home network).
    static func hidden(_ text: String) -> String {
        (text.first.map(String.init) ?? "") + String(repeating: "•", count: max(0, min(text.count - 1, 12)))
    }

    static func route(_ route: FoundAircraft.Route) -> String {
        switch route {
        case .name: String(localized: "found by its name")
        case .lastAddress: String(localized: "same address as last time")
        case .direct: String(localized: "aircraft's own network")
        case .manual: String(localized: "fixed address")
        }
    }
}

/// A plain bar. Drawn by hand, because the system progress bar turns grey in a window that is not in front,
/// and on the Mac this window is watched exactly then (the keyboard flight program has the keys).
struct LevelBar: View {
    var fraction: Double
    var color: Color

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(.secondary.opacity(0.2))
                Capsule().fill(color)
                    .frame(width: max(4, geometry.size.width * min(max(fraction, 0), 1)))
            }
        }
        .frame(height: 5)
    }
}
