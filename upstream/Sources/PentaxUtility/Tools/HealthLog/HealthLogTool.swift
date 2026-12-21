import AppKit
import ImageKit
import PTPKit
import SwiftUI

/// A running history of each camera body: shutter count, temperature,
/// firmware, battery level, hot pixels and dust, exportable to CSV.
struct HealthLogTool: View {
    @ObservedObject var session: CameraSession
    @ObservedObject var model: HealthLogModel
    @ObservedObject var hotPixels: HotPixelModel
    @ObservedObject var dust: DustCheckModel
    @ObservedObject var bodies: BodyRegistry
    /// The body shown, by its key. Empty means the connected or newest body.
    @State private var chosenBody = ""
    @State private var dropTargeted = false
    @State private var renaming: CameraBody?
    @State private var newName = ""

    var body: some View {
        let bodies = model.bodies(hotPixels: hotPixels.history, dust: dust.history)
        let key = shownBody(bodies)
        let rows = model.rows(for: key, hotPixels: hotPixels.history, dust: dust.history)
        let name = bodies.first { $0.key == key }?.name ?? "Camera"
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                CameraHeader(session: session)
                ProblemBanner(session: session)
                Text("A running history of each camera body, built as you use the app: the firmware when it connects, the battery level when Camera Info is read, the shutter count and temperature from the first photo of each session, and the results of Hot Pixel and Dust checks.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if bodies.isEmpty {
                    Text("Nothing yet. Connect a camera and take a photo, read Camera Info, or add a photo below.")
                        .foregroundStyle(.secondary)
                } else {
                    if bodies.count > 1 {
                        Picker("Camera", selection: Binding(get: { key ?? "" }, set: { chosenBody = $0 })) {
                            ForEach(bodies, id: \.key) { item in
                                Text(item.name).tag(item.key)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 520)
                    }
                    if let key { bodySection(key) }
                    summarySection(HealthLog.summary(rows), name: name, overUSB: Self.connectsOverUSB(rows))
                }
                addSection(rows: rows, name: name)
                historySection(rows)
                Text("Kept on this Mac only, one history per camera body. Two bodies of the same model are told apart by a code made from the serial number with a key that stays on this Mac; the serial number itself isn't saved. The shutter count is the one the camera writes into each photo; it doesn't count live view and may be reset by a service.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .alert("Name this camera", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Like Main K-1", text: $newName)
            Button("Save") {
                if let body = renaming { self.bodies.setNickname(newName, for: body.id) }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        } message: {
            Text("The name shows in the Health Log, Hot Pixel Check and Sensor Dust Check. Leave it empty to go back to the model name.")
        }
    }

    // MARK: The body

    /// The body's name and ID, and which body older history belongs to when
    /// there are two of the same model.
    @ViewBuilder private func bodySection(_ key: String) -> some View {
        if let body = bodies.directory.body(forGroup: key) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Text("Body \(body.id)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .help("Made from the camera's serial number with a key kept on this Mac. The serial number isn't saved.")
                    Button(body.nickname == nil ? "Name This Camera…" : "Rename…") {
                        newName = body.nickname ?? ""
                        renaming = body
                    }
                    .buttonStyle(.link)
                }
                if let choice = model.olderHistoryChoice(for: key, hotPixels: hotPixels.history, dust: dust.history) {
                    Picker("History from before 0.9.6 belongs to", selection: Binding(
                        get: { choice.owner },
                        set: { bodies.setOlderHistoryOwner($0, model: body.model) })) {
                        ForEach(choice.bodies) { item in
                            Text(bodies.name(model: item.model, bodyID: item.id)).tag(item.id)
                        }
                    }
                    .frame(maxWidth: 420)
                    Text("Earlier versions kept one history per model, so those readings can't tell your bodies apart. They go with the body you pick here.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// The chosen body, else the connected one, else the newest.
    private func shownBody(_ bodies: [(key: String, name: String)]) -> String? {
        if !chosenBody.isEmpty, bodies.contains(where: { $0.key == chosenBody }) { return chosenBody }
        if let camera = session.camera {
            let connected = self.bodies.groupKey(model: camera.deviceModel.isEmpty ? camera.displayName : camera.deviceModel,
                                                 bodyID: model.connectionBodyID)
            if bodies.contains(where: { $0.key == connected }) { return connected }
        }
        return bodies.first?.key
    }

    // MARK: Summary

    /// False for a body that this app can't connect to over USB, like the
    /// K10D, whose history comes only from photos and checks. True while no
    /// row names the model, so the usual hints show.
    private static func connectsOverUSB(_ rows: [HealthEntry]) -> Bool {
        if rows.contains(where: { $0.source == .connection || $0.source == .cameraInfo }) { return true }
        let named = rows.filter { !$0.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.model != "Unknown camera" }
        return named.isEmpty || named.contains { PentaxModel.connectsOverUSB(model: $0.model) }
    }

    private func summarySection(_ s: HealthSummary, name: String, overUSB: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(name).font(.headline)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 8) {
                row("Shutter count",
                    s.shutterCount.map { $0.value.formatted() },
                    shutterNote(s),
                    missing: overUSB
                        ? "Not read yet. Take a photo while the camera is connected, or add a photo below."
                        : "Not read yet. Add a photo below.")
                row("Temperature",
                    s.temperature.map { "\($0.value) °C" },
                    s.temperature.map { (reading: HealthReading<Int>) -> String in
                        var text = Self.when(reading)
                        if let warm = s.warmest, warm.value > reading.value {
                            text += ". Warmest so far \(warm.value) °C, \(warm.date.formatted(date: .abbreviated, time: .omitted))"
                        }
                        return text
                    },
                    missing: "Not read yet. It comes from the same photos as the shutter count.")
                row("Firmware", s.firmware?.value, s.firmware.map { Self.when($0) },
                    missing: overUSB
                        ? "Not read yet. It is noted when the camera connects."
                        : "Not available. This app can't connect to this body over USB, which is where the firmware is read.")
                row("Battery level", s.batteryPercent.map { "\($0.value)%" },
                    s.batteryPercent.map { Self.when($0) + ", as the camera reports it over USB" },
                    missing: !overUSB
                        ? "Not available. This app can't connect to this body over USB, which is where the battery level is read."
                        : session.camera == nil
                        ? "Not read yet. Connect the camera and press Read Camera Now."
                        : "Not read yet. Press Read Camera Now.")
                row("Battery health", "Not available",
                    "The camera doesn't report battery wear or charge cycles over USB, so this isn't guessed. The camera's own battery menu or the charger is the place to check.",
                    missing: "")
                row("Hot pixels", s.hotPixels.map { $0.value.formatted() },
                    s.hotPixels.map { (reading: HealthReading<Int>) -> String in
                        var text = Self.when(reading)
                        if let before = s.previousHotPixels { text += ". \(before.value) at the check before" }
                        return text
                    },
                    missing: "Run a Hot Pixel Check to add it.")
                row("Sensor dust", s.dustSpots.map { "\($0.value) spots" },
                    s.dustSpots.map { (reading: HealthReading<Int>) -> String in
                        var text = Self.when(reading)
                        if let dark = s.darkDustSpots, dark > 0 { text += ". \(dark) dark" }
                        if let before = s.previousDustSpots { text += ". \(before.value) at the check before" }
                        return text
                    },
                    missing: "Run a Sensor Dust Check to add it.")
            }
        }
    }

    private func shutterNote(_ s: HealthSummary) -> String? {
        guard let reading = s.shutterCount else { return nil }
        var text = Self.when(reading)
        if let shots = s.shotsSinceFirst, let first = s.firstShutterCount {
            text += ". \(HealthLog.shots(shots)) since the count of \(first.value.formatted())"
        }
        return text
    }

    private static func when<Value: Sendable & Equatable>(_ reading: HealthReading<Value>) -> String {
        "From \(reading.source.title), \(reading.date.formatted(date: .abbreviated, time: .shortened))"
    }

    @ViewBuilder private func row(_ title: String, _ value: String?, _ note: String?, missing: String) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            if let value {
                Text(value).font(.body.monospacedDigit().weight(.semibold))
            } else {
                Text("—").foregroundStyle(.secondary)
            }
            Text(value == nil ? missing : (note ?? ""))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Adding readings and exporting

    private func addSection(rows: [HealthEntry], name: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Button {
                    model.readCameraNow()
                } label: {
                    Label("Read Camera Now", systemImage: "arrow.clockwise")
                }
                .disabled(session.camera == nil || session.readingCameraInfo)
                .help("Reads the firmware and battery level from the connected camera")
                if session.readingCameraInfo { ProgressView().controlSize(.small) }
                Button("Add a Photo…") { choosePhoto() }
                    .help("Reads the shutter count and temperature from a photo")
                Spacer()
                Button("Export CSV…") { model.exportCSV(rows, name: name) }
                    .disabled(rows.isEmpty)
                    .help("Saves this camera's history as a CSV file")
                Button("Export All Cameras…") {
                    model.exportCSV(model.rows(for: nil, hotPixels: hotPixels.history, dust: dust.history), name: "All cameras")
                }
                .disabled(model.bodies(hotPixels: hotPixels.history, dust: dust.history).count < 2)
            }
            HStack(spacing: 8) {
                if let reading = model.readingPhoto {
                    ProgressView().controlSize(.small)
                    Text("Reading \(reading)…").foregroundStyle(.secondary)
                } else {
                    Text("Drop a PEF, DNG or JPEG here to add its shutter count and temperature.").foregroundStyle(.secondary)
                }
                Spacer()
            }
            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            .padding(.horizontal, 10)
            .background(RoundedRectangle(cornerRadius: 8).strokeBorder(dropTargeted ? Color.accentColor : Color.secondary.opacity(0.3),
                                                                        style: StrokeStyle(lineWidth: dropTargeted ? 2 : 1, dash: [5, 4])))
            .dropDestination(for: URL.self) { urls, _ in
                let photos = urls.filter { ImageFormats.isCandidate($0) }
                guard !photos.isEmpty else { return false }
                for photo in photos { model.addPhoto(photo) }
                return true
            } isTargeted: { dropTargeted = $0 }
            if let message = model.message {
                Text(message).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func choosePhoto() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.directoryURL = session.settings.folderURL
        panel.message = "Choose photos to add their shutter count and temperature to the health log."
        if panel.runModal() == .OK {
            for url in panel.urls { model.addPhoto(url) }
        }
    }

    // MARK: History

    @ViewBuilder private func historySection(_ rows: [HealthEntry]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("History").font(.headline)
                Spacer()
                if rows.count > 200 {
                    Text("Newest 200 of \(rows.count) shown; the CSV has them all.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if rows.isEmpty {
                Text("Readings are added here as they come in.").foregroundStyle(.secondary)
            } else {
                ForEach(Array(rows.reversed().prefix(200))) { entry in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(entry.date.formatted(date: .abbreviated, time: .shortened))
                            .monospacedDigit()
                            .frame(width: 170, alignment: .leading)
                        Text(entry.source.title).frame(width: 120, alignment: .leading)
                        Text(HealthLogModel.line(entry))
                        if let detail = entry.detail {
                            Text(detail).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        if entry.source == .hotPixelCheck || entry.source == .dustCheck {
                            Text("Kept in \(entry.source.title)")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        } else {
                            Button {
                                model.delete(entry)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .help("Delete this row from the health log")
                        }
                    }
                    .font(.callout)
                }
            }
        }
    }
}
