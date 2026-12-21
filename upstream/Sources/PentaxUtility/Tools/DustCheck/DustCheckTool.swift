import AppKit
import ImageKit
import PTPKit
import SwiftUI

/// Takes or reads a photo of a plain sky or wall at a small aperture, maps
/// the dust shadows on the sensor, and compares them with earlier checks.
struct DustCheckTool: View {
    @ObservedObject var session: CameraSession
    @ObservedObject var model: DustCheckModel
    /// Watched so a camera's new name shows straight away.
    @ObservedObject var bodies: BodyRegistry
    @State private var dropTargeted = false
    @State private var showEnhanced = true
    @State private var asSeenFromFront = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                CameraHeader(session: session)
                ProblemBanner(session: session)
                Text("Dust on the sensor casts small soft shadows that show in sky and plain backgrounds, more so at small apertures. A check after a day of lens changes tells you whether the sensor needs cleaning, and the history shows which spots are new.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                shotSection
                fileSection
                resultSection
                historySection
                Text("To clean: run Dust Removal in the camera's setup menu, which shakes the sensor, then check again. For spots that stay, use a blower with the camera facing down, then a sensor swab if needed. Turn on \"As seen looking into the camera\" to see where to aim.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    // MARK: Taking a test shot

    @ViewBuilder private var shotSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Take a test shot").font(.headline)
            VStack(alignment: .leading, spacing: 3) {
                Text("1. Set the aperture to f/16, or f/22 to see more. A lens at 50 mm or longer shows dust most clearly.")
                Text("2. Switch the lens to manual focus and turn it so the subject is a blur: closest distance for a sky, infinity for a nearby wall.")
                Text("3. Fill the frame with a clear sky or a plain white wall, holding the camera level.")
                Text("4. Add about +1 EV so the frame is bright but not white. Shoot RAW or RAW+JPEG.")
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            if session.isTethered {
                HStack(spacing: 12) {
                    ForEach(session.controls.filter { $0.kind == .aperture || $0.kind == .exposureComp || $0.kind == .iso }) { control in
                        HStack(spacing: 4) {
                            Text(control.title).font(.callout).foregroundStyle(.secondary)
                            ControlPicker(control: control, width: 100) { value in session.set(control, to: value) }
                        }
                    }
                    Spacer()
                    if model.phase == .waitingForCamera {
                        ProgressView().controlSize(.small)
                        Text("Waiting for the camera…").foregroundStyle(.secondary)
                        Button("Cancel") { model.cancelWaiting() }
                    } else {
                        Button {
                            model.takeTestShot()
                        } label: {
                            Label("Take Test Shot", systemImage: "camera.shutter.button")
                        }
                        .keyboardShortcut(.return, modifiers: [.command])
                        .disabled(isMeasuring)
                    }
                }
                Text("The test shot stays out of your save folder and is deleted when you take the next one. It's taken without autofocus.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text(session.camera == nil
                     ? "Connect a camera in Pentax control mode to take the test shot from here, or read one you took yourself below."
                     : "Taking the test shot from here needs Pentax control mode. You can still read one you took yourself below.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Reading a file

    private var fileSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Or read a test shot").font(.headline)
                Spacer()
                Picker("Sensitivity", selection: $model.sensitivity) {
                    ForEach(DustFinder.Sensitivity.allCases, id: \.self) { level in
                        Text(level.title).tag(level)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 260)
                .help("High also counts very faint spots, which only show in smooth sky at f/16 and smaller.")
                Button("Choose…") { choosePhoto() }
            }
            HStack(spacing: 8) {
                if case .measuring(let name) = model.phase {
                    ProgressView().controlSize(.small)
                    Text("Measuring \(name)…").foregroundStyle(.secondary)
                } else {
                    Text("Drop a PEF, DNG or JPEG of a plain sky or wall here.").foregroundStyle(.secondary)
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
                ForEach(model.warnings, id: \.self) { text in
                    warning(text)
                }
                if !model.latestSaved {
                    Text("This result wasn't kept in the history, so it won't be compared with later checks.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    verdictLine(record.verdict)
                }
                HStack(alignment: .top, spacing: 24) {
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                        GridRow {
                            Text("Dust spots").foregroundStyle(.secondary)
                            Text("\(record.spots.count)\(record.truncated ? "+" : "")")
                                .font(.title2.weight(.semibold).monospacedDigit())
                        }
                        GridRow(alignment: .top) {
                            Text("By darkness").foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(record.count(.dark)) dark (25 % and more): show in sky even at f/5.6 to f/8")
                                Text("\(record.count(.noticeable)) noticeable (15 to 25 %): show in sky from about f/11")
                                Text("\(record.count(.faint)) faint (under 15 %): show only in smooth sky at f/16 and smaller")
                            }
                        }
                        row("Photo", record.photoName)
                        row("Camera", model.cameraName(record))
                        row("Taken at", [record.aperture, record.exposure, record.iso.map { "ISO \($0)" }]
                            .compactMap { $0 }.joined(separator: ", ").nonEmpty ?? "Not recorded")
                        row("Counted from", "\(String(format: "%.1f", record.threshold)) % darker (\(record.sensitivity) sensitivity)")
                        if let comparison = model.comparison {
                            GridRow(alignment: .top) {
                                Text("Since \(comparison.previousDate.formatted(date: .abbreviated, time: .shortened))").foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(comparison.new.count) new").foregroundStyle(comparison.new.isEmpty ? Color.primary : Color.red)
                                    Text("\(comparison.still.count) still there")
                                    Text("\(comparison.gone.count) gone")
                                    if let before = comparison.previousAperture, let now = record.aperture, before != now {
                                        Text("The last check was at \(before) and this one at \(now), so faint spots may differ.")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                    .textSelection(.enabled)
                    darkestList(record)
                }
                if model.comparison == nil && model.onlyEarlierChecksMeasuredDifferently(record) {
                    // Outside the grid: a long line wrapped inside a grid row
                    // could run into the row below it.
                    Text("Earlier checks were measured differently, before 0.9.7, so their spot depths differ and this check isn't compared with them. Your next check will be.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 760, alignment: .leading)
                }
                HStack(spacing: 16) {
                    Toggle("Raised contrast", isOn: $showEnhanced)
                        .disabled(model.enhanced == nil)
                        .help("Shows the photo with the shading taken out and the contrast raised, so the dust stands out. Only for a photo just measured.")
                    Toggle("As seen looking into the camera", isOn: $asSeenFromFront)
                        .help("The lens turns the picture upside down, so looking at the sensor from the front, a spot near the top of the photo sits near the bottom of the sensor. Left and right stay the same.")
                }
                .toggleStyle(.checkbox)
                DustMap(record: record, comparison: model.comparison,
                        picture: showEnhanced ? model.enhanced : nil)
                    .scaleEffect(x: 1, y: asSeenFromFront ? -1 : 1)
                    .frame(maxWidth: 760)
                legend
            }
        }
    }

    private func verdictLine(_ verdict: DustVerdict) -> some View {
        let text: String
        let color: Color
        switch verdict {
        case .clean:
            text = "Looks clean: nothing here would show in a normal photo."
            color = .green
        case .light:
            text = "A few spots: a blower before your next sky or plain-background shoot would help."
            color = .orange
        case .cleanSoon:
            text = "Worth cleaning: spots this dark show in sky even at middle apertures."
            color = .red
        }
        return HStack(spacing: 8) {
            Circle().fill(color).frame(width: 10, height: 10)
            Text(text).font(.callout.weight(.medium))
        }
    }

    private func darkestList(_ record: DustCheckRecord) -> some View {
        let top: [DustSpot] = Array(record.spots.prefix(10))
        return VStack(alignment: .leading, spacing: 2) {
            Text("Darkest").font(.callout.weight(.semibold))
            if top.isEmpty {
                Text("None").foregroundStyle(.secondary)
            }
            ForEach(top, id: \.self) { spot in
                Text("\(DustCheckTool.place(spot, width: record.width, height: record.height)): \(String(format: "%.1f", spot.depth)) %")
                    .font(.callout.monospacedDigit())
            }
            Text("Places are in the photo, not on the sensor.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .textSelection(.enabled)
    }

    /// Where a spot is in the photo, in words, like "top left".
    static func place(_ spot: DustSpot, width: Int, height: Int) -> String {
        let column = min(2, max(0, spot.x * 3 / max(1, width)))
        let row = min(2, max(0, spot.y * 3 / max(1, height)))
        let vertical = ["top", "middle", "bottom"][row]
        let horizontal = ["left", "centre", "right"][column]
        if row == 1 && column == 1 { return "centre" }
        if row == 1 { return "middle \(horizontal)" }
        if column == 1 { return "\(vertical) centre" }
        return "\(vertical) \(horizontal)"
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
            HStack(spacing: 14) {
                legendDot(.red, "Dark")
                legendDot(.orange, "Noticeable")
                legendDot(.teal, "Faint")
            }
            .font(.caption)
        }
    }

    private func legendDot(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 4) {
            Circle().strokeBorder(color, lineWidth: 2).frame(width: 10, height: 10)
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
                    try? FileManager.default.createDirectory(at: DustCheckModel.historyFolder, withIntermediateDirectories: true)
                    NSWorkspace.shared.activateFileViewerSelecting([DustCheckModel.historyFolder])
                }
                .buttonStyle(.link)
            }
            if model.history.isEmpty {
                Text("Checks you run are kept here, on this Mac, so you can see when new dust arrives.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(model.history.prefix(30)) { record in
                    HStack(spacing: 10) {
                        Text(record.date.formatted(date: .abbreviated, time: .shortened))
                            .monospacedDigit()
                            .frame(width: 170, alignment: .leading)
                        Text(model.cameraName(record)).frame(width: 120, alignment: .leading)
                        Text(record.summaryLine).foregroundStyle(.secondary)
                        if record.measuredBeforeLinear {
                            Text("before 0.9.5")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .help("Measured with Apple's tone curve, as builds before 0.9.5 did. Newer checks aren't compared with it.")
                        } else if record.measuredBeforeLinearDepths {
                            Text("before 0.9.7")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .help("Spot depths were measured on sRGB values, as builds before 0.9.7 did. Newer checks aren't compared with it.")
                        }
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
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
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
        panel.message = "Choose a photo of a plain sky or wall taken at f/16 to f/22."
        if panel.runModal() == .OK, let url = panel.url {
            model.measure(url)
        }
    }
}

/// The frame drawn small, with a ring round each dust spot.
struct DustMap: View {
    let record: DustCheckRecord
    let comparison: DustComparison?
    let picture: CGImage?

    var body: some View {
        let newSet: Set<DustSpot> = Set(comparison?.new ?? [])
        let gone: [DustSpot] = comparison?.gone ?? []
        let width = CGFloat(max(1, record.width))
        let height = CGFloat(max(1, record.height))
        let hasComparison = comparison != nil
        return Canvas { context, size in
            let frame = CGRect(origin: .zero, size: size)
            if let picture {
                context.draw(Image(decorative: picture, scale: 1), in: frame)
            } else {
                context.fill(Path(frame), with: .color(Color(white: 0.82)))
            }
            func ring(_ spot: DustSpot) -> CGRect {
                let cx = (CGFloat(spot.x) + 0.5) / width * size.width
                let cy = (CGFloat(spot.y) + 0.5) / height * size.height
                let r = max(4, CGFloat(spot.radius) / width * size.width + 3)
                return CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)
            }
            for spot in gone {
                context.stroke(Path(ellipseIn: ring(spot)), with: .color(.gray),
                               style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
            }
            for spot in record.spots {
                let color: Color
                if hasComparison {
                    color = newSet.contains(spot) ? .red : .orange
                } else {
                    switch spot.grade {
                    case .dark: color = .red
                    case .noticeable: color = .orange
                    case .faint: color = .teal
                    }
                }
                context.stroke(Path(ellipseIn: ring(spot)), with: .color(color), lineWidth: 2)
            }
        }
        .aspectRatio(width / height, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
