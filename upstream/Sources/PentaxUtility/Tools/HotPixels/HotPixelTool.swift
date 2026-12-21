import AppKit
import ImageKit
import PTPKit
import SwiftUI
import ToolKit

/// Takes or reads a dark frame, finds the pixels that stay bright, and
/// compares them with the previous check of the same camera.
struct HotPixelTool: View {
    @ObservedObject var session: CameraSession
    @ObservedObject var model: HotPixelModel
    /// Watched so a camera's new name shows straight away.
    @ObservedObject var bodies: BodyRegistry
    @State private var dropTargeted = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                CameraHeader(session: session)
                ProblemBanner(session: session)
                Text("A hot pixel is a sensor pixel that glows on its own, so it shows as a bright coloured dot in long exposures and night shots. A check now gives you a record to compare with later: after a Pixel Mapping, after a hot summer of long exposures, or when you're looking at a used body. Heat matters, so compare checks taken at a similar camera temperature.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                darkFrameSection
                fileSection
                resultSection
                historySection
                Text("Every sensor has a few hot pixels, and long exposures and heat bring out more. Pentax bodies can map them out: Pixel Mapping in the camera's setup menu. Run a check before and after to see what it changed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    // MARK: Taking a dark frame

    @ViewBuilder private var darkFrameSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Take a dark frame").font(.headline)
            VStack(alignment: .leading, spacing: 3) {
                Text("1. Put the lens cap on, or the body cap, and cover the viewfinder.")
                Text("2. In the camera, turn off Long Exposure NR and High-ISO NR, and shoot RAW or RAW+JPEG.")
                Text("3. Choose the shutter speed and ISO you use for long exposures. 30 s at ISO 1600 is a good start.")
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            if session.isTethered {
                HStack(spacing: 12) {
                    ForEach(session.controls.filter { $0.kind == .shutter || $0.kind == .iso }) { control in
                        HStack(spacing: 4) {
                            Text(control.title).font(.callout).foregroundStyle(.secondary)
                            ControlPicker(control: control, width: 110) { value in session.set(control, to: value) }
                        }
                    }
                    Spacer()
                    if model.phase == .waitingForCamera {
                        ProgressView().controlSize(.small)
                        Text("Waiting for the camera…").foregroundStyle(.secondary)
                        Button("Cancel") { model.cancelWaiting() }
                    } else {
                        Button {
                            model.takeDarkFrame()
                        } label: {
                            Label("Take Dark Frame", systemImage: "camera.shutter.button")
                        }
                        .keyboardShortcut(.return, modifiers: [.command])
                        .disabled(isMeasuring)
                    }
                }
                Text("The dark frame stays out of your save folder and is deleted when you take the next one.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text(session.camera == nil
                     ? "Connect a camera in Pentax control mode to take a dark frame from here, or read one you took yourself below."
                     : "Taking a dark frame from here needs Pentax control mode. You can still read one you took yourself below.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Reading a file

    private var fileSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Or read a dark frame").font(.headline)
                Spacer()
                Picker("Sensitivity", selection: $model.sensitivity) {
                    ForEach(HotPixelFinder.Sensitivity.allCases, id: \.self) { level in
                        Text(level.title).tag(level)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 260)
                .help("High also counts pixels that are only a little brighter than the rest.")
                Button("Choose…") { choosePhoto() }
            }
            HStack(spacing: 8) {
                if case .measuring(let name) = model.phase {
                    ProgressView().controlSize(.small)
                    Text("Measuring \(name)…").foregroundStyle(.secondary)
                } else {
                    Text("Drop a PEF, DNG or JPEG dark frame here.").foregroundStyle(.secondary)
                }
                Spacer()
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.horizontal, 10)
            .background(RoundedRectangle(cornerRadius: 8).strokeBorder(dropTargeted ? Color.accentColor : Color.secondary.opacity(0.3),
                                                                        style: StrokeStyle(lineWidth: dropTargeted ? 2 : 1, dash: [5, 4])))
            .dropDestination(for: URL.self) { urls, _ in
                guard let url = urls.first(where: { ImageFormats.isCandidate($0) }) else { return false }
                model.measure(url)
                return true
            } isTargeted: { dropTargeted = $0 }
            if let message = model.message {
                Text(message).foregroundStyle(.orange)
            }
        }
    }

    private var isMeasuring: Bool {
        if case .measuring = model.phase { return true }
        return false
    }

    // MARK: Result

    @ViewBuilder private var resultSection: some View {
        if let record = model.latest {
            VStack(alignment: .leading, spacing: 10) {
                Text("Result").font(.headline)
                if model.litWarning {
                    warning("This photo is too bright to be a dark frame, so it wasn't saved to the history. Check that the cap is on and the viewfinder is covered.")
                }
                if record.truncated {
                    warning("The count stopped at \(HotPixelFinder.maximumCount). Try Low sensitivity, or check that the photo is a dark frame.")
                }
                HStack(alignment: .top, spacing: 24) {
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                        GridRow {
                            Text("Hot pixels").foregroundStyle(.secondary)
                            Text("\(record.pixels.count)\(record.truncated ? "+" : "")")
                                .font(.title2.weight(.semibold).monospacedDigit())
                        }
                        row("Photo", record.photoName)
                        row("Camera", model.cameraName(record))
                        row("Taken at", [record.exposure, record.iso.map { "ISO \($0)" }].compactMap { $0 }.joined(separator: ", ").nonEmpty ?? "Not recorded")
                        if let temperature = record.temperature { row("Camera temperature", "\(temperature) °C") }
                        bandsRow(record)
                        row("Size", "\(record.width) × \(record.height)")
                        row("Counted from", "level \(record.threshold) of 255 (\(record.sensitivity) sensitivity, background \(String(format: "%.1f", record.backgroundMean)))")
                        if let comparison = model.comparison {
                            GridRow(alignment: .top) {
                                Text("Since \(comparison.previousDate.formatted(date: .abbreviated, time: .shortened))").foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(comparison.new.count) new").foregroundStyle(comparison.new.isEmpty ? Color.primary : Color.red)
                                    Text("\(comparison.still.count) still there")
                                    Text("\(comparison.gone.count) gone")
                                }
                            }
                        }
                    }
                    .textSelection(.enabled)
                    brightestList(record)
                }
                HotPixelMap(record: record, comparison: model.comparison)
                    .frame(maxWidth: 760)
                legend
            }
        }
    }

    private func bandsRow(_ record: HotPixelRecord) -> some View {
        let bands = HotPixelBands(record.pixels)
        return GridRow(alignment: .top) {
            Text("By brightness").foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(bands.bright) very bright (200 and up)")
                if record.threshold < 200 { Text("\(bands.middle) bright (\(max(100, record.threshold)) to 199)") }
                if record.threshold < 100 { Text("\(bands.faint) faint (\(record.threshold) to 99)") }
                Text("The very bright ones are the dots you'd see in a photo. Faint ones usually stay hidden in the noise.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func brightestList(_ record: HotPixelRecord) -> some View {
        let top: [HotPixel] = Array(record.pixels.sorted { $0.level > $1.level }.prefix(10))
        return VStack(alignment: .leading, spacing: 2) {
            Text("Brightest").font(.callout.weight(.semibold))
            if top.isEmpty {
                Text("None").foregroundStyle(.secondary)
            }
            ForEach(top, id: \.self) { pixel in
                Text("x \(pixel.x), y \(pixel.y): \(pixel.level)")
                    .font(.callout.monospacedDigit())
            }
        }
        .textSelection(.enabled)
    }

    @ViewBuilder private var legend: some View {
        if model.comparison != nil {
            HStack(spacing: 14) {
                legendDot(.red, "New since the last check")
                legendDot(.orange, "Still there")
                legendDot(.gray, "Gone")
            }
            .font(.caption)
        } else {
            Text("Each circle is one hot pixel, bigger when brighter. Take another check later to see which ones are new.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func legendDot(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text).foregroundStyle(.secondary)
        }
    }

    // MARK: History

    @ViewBuilder private var historySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("History").font(.headline)
                Spacer()
                Button("Show in Finder") {
                    try? FileManager.default.createDirectory(at: HotPixelModel.historyFolder, withIntermediateDirectories: true)
                    NSWorkspace.shared.activateFileViewerSelecting([HotPixelModel.historyFolder])
                }
                .buttonStyle(.link)
            }
            if model.history.isEmpty {
                Text("Checks you run are kept here, on this Mac, so you can see how the sensor changes.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(model.history.prefix(30)) { record in
                    HStack(spacing: 10) {
                        Text(record.date.formatted(date: .abbreviated, time: .shortened))
                            .monospacedDigit()
                            .frame(width: 170, alignment: .leading)
                        Text(model.cameraName(record)).frame(width: 120, alignment: .leading)
                        Text(record.summaryLine).foregroundStyle(.secondary)
                        Spacer()
                        Button("Show") { model.show(record) }
                            .buttonStyle(.borderless)
                        Button {
                            model.delete(record)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .help("Delete this check from the history")
                    }
                    .font(.callout)
                }
            }
        }
    }

    // MARK: Helpers

    private func warning(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(text).font(.callout)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow(alignment: .top) {
            Text(label).foregroundStyle(.secondary)
            Text(value)
        }
    }

    private func choosePhoto() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose a dark frame: a photo taken with the lens cap on."
        if panel.runModal() == .OK, let url = panel.url {
            model.measure(url)
        }
    }
}

/// The frame drawn small, with a circle at each hot pixel.
struct HotPixelMap: View {
    let record: HotPixelRecord
    let comparison: HotPixelComparison?

    var body: some View {
        let newSet: Set<HotPixel> = Set(comparison?.new ?? [])
        let gone: [HotPixel] = comparison?.gone ?? []
        let width = CGFloat(max(1, record.width))
        let height = CGFloat(max(1, record.height))
        return Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.08)))
            func point(_ p: HotPixel) -> CGPoint {
                CGPoint(x: (CGFloat(p.x) + 0.5) / width * size.width, y: (CGFloat(p.y) + 0.5) / height * size.height)
            }
            for p in gone {
                let c = point(p)
                let rect = CGRect(x: c.x - 3, y: c.y - 3, width: 6, height: 6)
                context.stroke(Path(ellipseIn: rect), with: .color(.gray), lineWidth: 1)
            }
            for p in record.pixels {
                let c = point(p)
                let radius = 1.5 + CGFloat(p.level) / 80
                let rect = CGRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2)
                let color: Color
                if comparison == nil {
                    color = .yellow
                } else {
                    color = newSet.contains(p) ? .red : .orange
                }
                context.fill(Path(ellipseIn: rect), with: .color(color))
            }
        }
        .aspectRatio(width / height, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
