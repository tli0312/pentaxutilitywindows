import AppKit
import Charts
import ImageKit
import PTPKit
import SwiftUI

/// Shoots a printed slanted-edge chart at each aperture and measures
/// sharpness (MTF50) in the centre, halfway out and in the corners, and how
/// much darker the corners are.
struct LensTestTool: View {
    @ObservedObject var session: CameraSession
    @ObservedObject var model: LensTestModel
    @State private var showing: Measure = .sharpness
    @State private var dropTargeted = false

    enum Measure: String, CaseIterable {
        case sharpness = "Sharpness"
        case falloff = "Light falloff"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                CameraHeader(session: session)
                ProblemBanner(session: session)
                intro
                seriesSection
                fileSection
                resultSection
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .onAppear { if model.selected.isEmpty { model.suggestApertures() } }
        .onChange(of: session.controls) { _, _ in if model.selected.isEmpty { model.suggestApertures() } }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Print the chart, mount it flat, and fill the frame with it, square to the camera on a tripod, at ISO 100 to 400. For light falloff, light the chart evenly, or shoot an evenly lit white wall. The numbers compare your own lenses and apertures under the same setup; they aren't lab figures.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Save Chart PDF…") { model.saveChart() }
        }
    }

    // MARK: Series

    @ViewBuilder private var seriesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Shoot each aperture").font(.headline)
            if !session.isTethered {
                Text("With the camera in Pentax control mode, the tool sets each aperture and shoots. Without it, drop your own shots below.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else if let control = model.apertureControl, control.allowed.count > 1 {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), alignment: .leading)], alignment: .leading, spacing: 4) {
                    ForEach(Array(zip(control.allowed, control.labels)), id: \.0) { item in
                        Toggle(item.1, isOn: Binding(
                            get: { model.selected.contains(item.0) },
                            set: { on in if on { model.selected.insert(item.0) } else { model.selected.remove(item.0) } }))
                            .toggleStyle(.button)
                            .controlSize(.small)
                    }
                }
                .frame(maxWidth: 640)
                .disabled(model.isShooting)
                HStack(spacing: 12) {
                    Button("Wide Open and Full Stops") { model.suggestApertures() }
                        .controlSize(.small)
                    Picker("Autofocus", selection: $model.focus) {
                        ForEach(LensTestModel.Focus.allCases) { Text($0.title).tag($0) }
                    }
                    .fixedSize()
                    .help("First shot: focus once wide open and keep it. Every shot: refocus at each aperture.")
                }
                .disabled(model.isShooting)
                HStack(spacing: 10) {
                    if model.isShooting {
                        Button("Stop After This Shot") { model.stop() }
                    } else {
                        Button("Start Series") { model.start() }
                            .buttonStyle(.borderedProminent)
                            .keyboardShortcut(.return, modifiers: .command)
                            .disabled(model.selected.isEmpty)
                    }
                    if case .shooting(let shot, let total, let aperture) = model.phase {
                        ProgressView().controlSize(.small)
                        Text("Shot \(shot) of \(total) at \(aperture)…").foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                Text(seriesNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("The camera doesn't offer aperture changes now. Set the lens to its A position, or use a lens with electronic aperture control. You can still drop shots below.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var seriesNote: String {
        var text = "The shots are saved in Lens Tests in the save folder, and the aperture goes back to where it was at the end. Turn Pixel Shift off on the camera first."
        if model.isManualExposure {
            text += " The camera is in M, so the shutter speed follows each aperture to keep the exposure the same, and goes back at the end too."
        }
        return text
    }

    private var fileSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if let name = model.measuringName {
                    ProgressView().controlSize(.small)
                    Text(measuringText(name)).foregroundStyle(.secondary)
                } else {
                    Text("Drop chart shots here (PEF, DNG or JPEG) to measure them.").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Choose…") { choose() }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.horizontal, 10)
            .background(RoundedRectangle(cornerRadius: 8).strokeBorder(dropTargeted ? Color.accentColor : Color.secondary.opacity(0.3),
                                                                        style: StrokeStyle(lineWidth: dropTargeted ? 2 : 1, dash: [5, 4])))
            .dropDestination(for: URL.self) { urls, _ in
                let files = urls.filter { ImageFormats.isCandidate($0) }
                guard !files.isEmpty else { return false }
                model.measure(files)
                return true
            } isTargeted: { dropTargeted = $0 }
            if let message = model.message {
                Text(message).font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func measuringText(_ name: String) -> String {
        let waiting = model.waitingToMeasure
        guard waiting > 0 else { return "Measuring \(name)…" }
        return "Measuring \(name)… \(waiting) more waiting."
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.message = "Choose chart shots to measure."
        if panel.runModal() == .OK { model.measure(panel.urls) }
    }

    // MARK: Results

    @ViewBuilder private var resultSection: some View {
        if !model.results.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Results").font(.headline)
                    Picker("", selection: $showing) {
                        ForEach(Measure.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    Spacer()
                    if model.folder != nil { Button("Show Shots") { model.revealFolder() } }
                    Button("Save CSV…") { model.exportCSV() }
                    Button("Clear") { model.clear() }
                }
                table
                chart.frame(maxWidth: 700, minHeight: 220, maxHeight: 260)
                if let shown = model.shown {
                    zoneMap(shown).frame(maxWidth: 700)
                }
                Text(showing == .sharpness
                     ? "Sharpness is MTF50 in line pairs per picture height (lp/ph): higher is sharper. Each place averages an edge running up and down and one running across. RAW files are read with sharpening and noise reduction off."
                     : "Light falloff is how many stops darker the middle and the corners are than the centre. It's read from the white paper, so it only means something when the chart is lit evenly. macOS may apply the lens's own correction to some RAW files.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var table: some View {
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 4) {
            GridRow {
                Text("Shot").foregroundStyle(.secondary)
                Text("Centre").foregroundStyle(.secondary)
                Text("Middle").foregroundStyle(.secondary)
                Text("Corners").foregroundStyle(.secondary)
                Text("Lens").foregroundStyle(.secondary)
                Text("Note").foregroundStyle(.secondary)
            }
            ForEach(model.results) { result in
                GridRow {
                    Button(result.label) { model.show(result) }
                        .buttonStyle(.link)
                        .help(result.name)
                    Text(value(result, .centre))
                    Text(value(result, .middle))
                    Text(value(result, .corner))
                    Text([result.lens, result.focalLength.map { String(format: "%.0f mm", $0) }].compactMap { $0 }.joined(separator: ", "))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text(result.note ?? "")
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                        .help(result.note ?? "")
                }
                .font(.callout.monospacedDigit())
            }
        }
        .textSelection(.enabled)
    }

    private func value(_ result: LensShotResult, _ ring: LensZone.Ring) -> String {
        switch showing {
        case .sharpness:
            return result.sharpness(ring).map { String(format: "%.0f", $0) } ?? "–"
        case .falloff:
            if ring == .centre { return "0.0 EV" }
            return result.falloff(ring).map { String(format: "%+.1f EV", $0) } ?? "–"
        }
    }

    private struct ChartPoint: Identifiable {
        let id: String
        let shot: String
        let ring: String
        let value: Double
    }

    private var points: [ChartPoint] {
        var seen: [String: Int] = [:]
        var out: [ChartPoint] = []
        for result in model.results {
            var name = result.label
            let n = (seen[name] ?? 0) + 1
            seen[name] = n
            if n > 1 { name += " (\(n))" }
            for ring in LensZone.Ring.allCases {
                let v = showing == .sharpness ? result.sharpness(ring) : (ring == .centre ? 0 : result.falloff(ring))
                if let v { out.append(ChartPoint(id: name + ring.rawValue, shot: name, ring: ringTitle(ring), value: v)) }
            }
        }
        return out
    }

    private func ringTitle(_ ring: LensZone.Ring) -> String {
        switch ring {
        case .centre: return "Centre"
        case .middle: return "Middle"
        case .corner: return "Corners"
        }
    }

    private var chart: some View {
        Chart(points) { point in
            LineMark(x: .value("Shot", point.shot), y: .value(showing == .sharpness ? "lp/ph" : "EV", point.value))
                .foregroundStyle(by: .value("Where", point.ring))
            PointMark(x: .value("Shot", point.shot), y: .value(showing == .sharpness ? "lp/ph" : "EV", point.value))
                .foregroundStyle(by: .value("Where", point.ring))
        }
    }

    private func zoneMap(_ result: LensShotResult) -> some View {
        ZStack {
            if let image = model.preview {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit)
            } else {
                Rectangle().fill(Color.secondary.opacity(0.15)).aspectRatio(1.5, contentMode: .fit)
            }
        }
        .overlay {
            GeometryReader { geo in
                ForEach(result.zones) { zone in
                    let rect = CGRect(x: zone.rect.minX * geo.size.width, y: zone.rect.minY * geo.size.height,
                                      width: zone.rect.width * geo.size.width, height: zone.rect.height * geo.size.height)
                    ZStack {
                        Rectangle().strokeBorder(zone.sharpness == nil ? Color.red : Color.yellow, lineWidth: 1.5)
                        Text(zoneText(result, zone))
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .padding(3)
                            .background(.black.opacity(0.6))
                            .foregroundStyle(.white)
                    }
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
                }
            }
        }
        .help("\(result.name): each box is where it measured. Red means no clean edge was found there, most often because the shot is too dark or the chart doesn't fill that place.")
    }

    private func zoneText(_ result: LensShotResult, _ zone: LensZoneResult) -> String {
        switch showing {
        case .sharpness:
            return zone.sharpness.map { String(format: "%.0f", $0) } ?? "–"
        case .falloff:
            guard let centre = result.zones.first(where: { $0.zone == .centre })?.brightness else { return "–" }
            return LensZone.falloff(centre: centre, value: zone.brightness).map { String(format: "%+.1f", $0) } ?? "–"
        }
    }
}
