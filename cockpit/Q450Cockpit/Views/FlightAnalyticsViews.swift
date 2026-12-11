import Charts
import AeroDeckCore
import SwiftUI
import UniformTypeIdentifiers

// Stage A4.4 (Belal's brief A4 item 5): Flights & Logs analytics. The numbers come from AeroDeckCore
// (FlightAnalytics, FlightComparison, FlightReport, decision D67); these views draw them.

/// The charts of a flight, one reading (or a few with the same unit) at a time.
enum FlightChart: String, CaseIterable, Identifiable {
    case height, throttle, attitude, battery, current, loss, age, signal, vibration, motors

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .height: "Height"
        case .throttle: "Throttle"
        case .attitude: "Tilt"
        case .battery: "Battery"
        case .current: "Current"
        case .loss: "Messages lost"
        case .age: "Data age"
        case .signal: "Wi-Fi signal"
        case .vibration: "Vibration"
        case .motors: "Motors"
        }
    }

    var keys: [String] {
        switch self {
        case .height: ["height", "target"]
        case .throttle: ["throttle"]
        case .attitude: ["roll", "pitch"]
        case .battery: ["volts"]
        case .current: ["amps"]
        case .loss: ["linkLoss"]
        case .age: ["dataAge"]
        case .signal: ["rssi"]
        case .vibration: ["vibration"]
        case .motors: ["motor1", "motor2", "motor3", "motor4"]
        }
    }
}

struct FlightChartsView: View {
    var record: FlightRecord
    var analytics: FlightAnalytics
    @State private var chart: FlightChart = .height

    var body: some View {
        let available = FlightChart.allCases.filter { c in c.keys.contains { analytics.series[$0] != nil } }
        let shown = available.contains(chart) ? chart : (available.first ?? .height)
        VStack(alignment: .leading, spacing: 6) {
            Picker("Chart", selection: $chart) {
                ForEach(available) { Text($0.title).tag($0) }
            }
            .pickerStyle(.menu)
            .fixedSize()
            let series = shown.keys.compactMap { analytics.series[$0] }
            Chart {
                ForEach(record.linkGaps.indices, id: \.self) { i in
                    let gap = record.linkGaps[i]
                    RectangleMark(xStart: .value("s", gap.at), xEnd: .value("s", gap.at + max(gap.seconds, 0.2)))
                        .foregroundStyle(.orange.opacity(0.18))
                }
                ForEach(analytics.timeline.filter { [.failsafe, .error, .armed, .disarmed].contains($0.kind) }) { event in
                    RuleMark(x: .value("s", event.t))
                        .foregroundStyle(event.kind == .failsafe || event.kind == .error ? Color.red.opacity(0.5) : Color.secondary.opacity(0.35))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
                ForEach(series, id: \.name) { line in
                    // One line per run without a hole (`FlightSeries.segments`), all in the reading's colour.
                    let runs = line.segments()
                    ForEach(runs.indices, id: \.self) { r in
                        ForEach(runs[r].indices, id: \.self) { i in
                            LineMark(x: .value("s", runs[r][i].t), y: .value(line.unit, runs[r][i].value), series: .value("run", "\(line.name) \(r)"))
                                .foregroundStyle(by: .value("reading", "\(line.name), \(line.unit)"))
                                .interpolationMethod(.linear)
                        }
                    }
                }
            }
            .chartXAxisLabel("seconds")
            .frame(height: 200)
            Text("Dashed lines: arming, disarming, errors and failsafes (red). Orange bands: no data from the aircraft.")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }
}

extension FlightEvent.Kind {
    var symbol: String {
        switch self {
        case .armed: "power"
        case .disarmed: "power.dotted"
        case .mode: "arrow.triangle.swap"
        case .takeOff: "arrow.up.circle"
        case .landing: "arrow.down.circle"
        case .failsafe: "exclamationmark.shield.fill"
        case .error: "xmark.octagon.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .info: "info.circle"
        case .linkGap: "wifi.exclamationmark"
        case .note: "text.bubble"
        }
    }

    var color: Color {
        switch self {
        case .failsafe, .error: .red
        case .warning, .linkGap: .orange
        case .armed, .disarmed, .takeOff, .landing: .accentColor
        case .mode: .blue
        case .info, .note: .secondary
        }
    }
}

/// One time line: arming, modes, take-off and landing, the controller's texts, the program's notes, link gaps.
struct FlightTimelineView: View {
    var events: [FlightEvent]
    @State private var problemsOnly = false

    var body: some View {
        let shown = problemsOnly ? events.filter(\.isProblem) : events
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Time line (\(events.count) events)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Toggle("Problems only", isOn: $problemsOnly).font(.caption)
                    #if os(macOS)
                    .toggleStyle(.checkbox)
                    #endif
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(shown) { event in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(verbatim: String(format: "%7.1f s", event.t)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            Image(systemName: event.kind.symbol).foregroundStyle(event.kind.color).font(.caption).frame(width: 16)
                            Text(verbatim: event.text).font(.callout).foregroundStyle(event.isProblem ? event.kind.color : Color.primary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    if shown.isEmpty { Text("Nothing to show.").font(.callout).foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 220)
        }
    }
}

/// Two flights side by side (the selected one first).
struct FlightCompareCard: View {
    var a: FlightRecord
    var b: FlightRecord

    var body: some View {
        Card(title: "Compared", systemImage: "rectangle.split.2x1") {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 4) {
                GridRow {
                    Text(verbatim: "")
                    Text(a.startedAt.formatted(date: .abbreviated, time: .shortened)).gridColumnAlignment(.trailing)
                    Text(b.startedAt.formatted(date: .abbreviated, time: .shortened)).gridColumnAlignment(.trailing)
                    Text("difference").gridColumnAlignment(.trailing)
                }
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(FlightComparison(a, b).rows) { row in
                    GridRow {
                        Text(verbatim: row.unit.isEmpty ? row.name : "\(row.name) (\(row.unit))").foregroundStyle(.secondary)
                        Text(verbatim: value(row.a)).monospacedDigit()
                        Text(verbatim: value(row.b)).monospacedDigit()
                        Text(verbatim: row.difference.map { ($0 > 0 ? "+" : "") + value($0) } ?? "—").monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            }
            .font(.callout)
        }
    }

    private func value(_ v: Double?) -> String {
        guard let v else { return "—" }
        return abs(v) >= 100 ? String(format: "%.0f", v) : String(format: "%.2f", v)
    }
}

/// A text file to save (report in Markdown, samples in CSV).
struct TextFile: FileDocument {
    static let readableContentTypes: [UTType] = [.plainText, .commaSeparatedText]
    var text: String

    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws {
        text = configuration.file.regularFileContents.flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: Data(text.utf8)) }
}

/// "Export report" and "Export samples".
struct FlightExportButtons: View {
    var record: FlightRecord
    @State private var file: TextFile?
    @State private var type: UTType = .plainText
    @State private var name = ""
    @State private var exporting = false

    var body: some View {
        HStack {
            Button {
                file = TextFile(text: FlightReport.markdown(record, product: Brand.name, aircraft: "Q450-P1"))
                type = UTType(filenameExtension: "md") ?? .plainText
                name = baseName + "-report.md"
                exporting = true
            } label: { Label("Export report", systemImage: "doc.richtext") }
            Button {
                file = TextFile(text: FlightReport.csv(record))
                type = .commaSeparatedText
                name = baseName + "-samples.csv"
                exporting = true
            } label: { Label("Export samples (CSV)", systemImage: "tablecells") }
            Spacer()
        }
        .fileExporter(isPresented: $exporting, document: file, contentType: type, defaultFilename: name) { _ in }
    }

    private var baseName: String { record.id.replacingOccurrences(of: ".csv", with: "") }
}
