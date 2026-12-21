import AppKit
import PTPKit
import SwiftUI

struct TetherView: View {
    @ObservedObject var session: CameraSession
    @ObservedObject var settings: AppSettings
    @State private var showLog = false

    var body: some View {
        ScrollView {
            content
        }
    }

    /// The tether tool, as PentaxTether's window had it.
    private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if let problem = session.problem { problemBanner(problem) }
            folderRow
            Divider()
            shootSection
            if session.isTethered { exposureSection }
            lastPhotos
            if session.isTethered {
                Text("Live view, focus steps and the focus check shot are in the Live View tool.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            DisclosureGroup("Log", isExpanded: $showLog) { logView }
        }
        .padding(18)
        .frame(minWidth: 520, maxWidth: .infinity, alignment: .topLeading)
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            Circle()
                .fill(statusColor)
                .frame(width: 11, height: 11)
            VStack(alignment: .leading, spacing: 2) {
                Text(session.camera?.displayName ?? "No camera")
                    .font(.title2.weight(.semibold))
                Text(statusLine)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer()
            Button("Open Viewer") { session.openViewer() }
        }
    }

    private var statusColor: Color {
        switch session.mode {
        case .tethered: return .green
        case .basic: return .yellow
        case .connecting: return .orange
        case .searching, .stopped: return .gray
        }
    }

    private var statusLine: String {
        var parts = [session.statusText]
        if session.mode == .basic { parts.append("Pentax control mode isn't active, so only shooting and download are available") }
        if let fw = session.camera?.firmware, !fw.isEmpty { parts.append("firmware \(fw)") }
        return parts.joined(separator: " · ")
    }

    private func problemBanner(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(text).font(.callout).textSelection(.enabled)
            Spacer()
            if session.stuckPhoto {
                Button("Discard Stuck Photo") { session.discardStuckPhoto() }
            }
            Button {
                session.dismissProblem()
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
    }

    private var folderRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "folder")
            Text(settings.folderURL.path)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(settings.folderURL.path)
            Spacer()
            Button("Change…") { session.chooseFolder() }
            Button("Show") { session.revealFolder() }
        }
        .font(.callout)
    }

    // MARK: Shooting

    private var shootSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                Button {
                    session.takePhoto()
                } label: {
                    Label("Take Photo", systemImage: "camera.fill")
                        .font(.title3.weight(.semibold))
                        .frame(minWidth: 170, minHeight: 34)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.space, modifiers: [])
                .disabled(!session.canShoot || isBusy)

                if session.isTethered {
                    Toggle("Autofocus first", isOn: $settings.autofocusOnCapture)
                }
                Spacer()
                captureStatus
            }
            if session.canShoot { intervalRow }
            if let c = session.conditions, session.isTethered {
                Text(readout(c))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var isBusy: Bool {
        if case .downloading = session.captureState { return true }
        return false
    }

    @ViewBuilder private var captureStatus: some View {
        switch session.captureState {
        case .idle:
            EmptyView()
        case .waitingForCamera:
            HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Waiting for the camera…") }
                .font(.callout)
        case .downloading(let name, let received):
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(received > 0 ? "\(name) · \(ByteCountFormatter.string(fromByteCount: Int64(received), countStyle: .file))" : "Downloading \(name)…")
            }
            .font(.callout)
        }
    }

    private var intervalRow: some View {
        HStack(spacing: 10) {
            Text("Interval")
            Stepper(value: $settings.intervalSeconds, in: 2...3600) { Text("every \(settings.intervalSeconds) s") }
                .fixedSize()
            Stepper(value: $settings.intervalCount, in: 1...999) { Text("\(settings.intervalCount) photos") }
                .fixedSize()
            if let remaining = session.intervalRemaining {
                Button("Stop (\(remaining) left)") { session.stopInterval() }
            } else {
                Button("Start") { session.startInterval() }
            }
        }
        .font(.callout)
    }

    private func readout(_ c: PentaxConditions) -> String {
        var parts = [c.exposureModeName]
        if let av = c.apertureText { parts.append(av) }
        if let ev = c.exposureCompText { parts.append(ev) }
        if c.iso > 0 { parts.append("ISO \(c.iso)") }
        if let format = c.writingFormat { parts.append(["JPEG", "RAW", "RAW+JPEG"].indices.contains(Int(format)) ? ["JPEG", "RAW", "RAW+JPEG"][Int(format)] : "format \(format)") }
        if c.afMode == 0 { parts.append("MF") }
        return parts.joined(separator: "  ·  ")
    }

    // MARK: Exposure

    private var exposureSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Exposure").font(.headline)
                Spacer()
                Button {
                    session.refreshControls()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("Read the settings from the camera again")
            }
            if session.controls.isEmpty {
                Text("Reading settings from the camera…").font(.callout).foregroundStyle(.secondary)
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                ForEach(session.controls) { control in
                    GridRow {
                        Text(control.title)
                        ControlPicker(control: control) { value in session.set(control, to: value) }
                    }
                }
            }
            Text("Greyed-out settings are set by the camera's current mode dial position.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Photos

    private var lastPhotos: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Saved this session").font(.headline)
            if session.recentPhotos.isEmpty {
                Text("Nothing yet. Photos appear here and in the viewer as soon as they're saved.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(session.recentPhotos.prefix(5)) { photo in
                    HStack {
                        Text(photo.name).font(.callout.monospaced())
                        Text(photo.detail).font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        if let url = photo.url {
                            Button("Show") { session.reveal(url) }.buttonStyle(.borderless)
                        }
                    }
                }
            }
        }
    }

    // MARK: Log

    private var logView: some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(session.logLines.suffix(200).enumerated()), id: \.offset) { item in
                            Text(item.element)
                                .font(.system(size: 10.5, design: .monospaced))
                                .textSelection(.enabled)
                                .id(item.offset)
                        }
                    }
                }
                .frame(height: 170)
                .onChange(of: session.logLines.count) { _, _ in
                    proxy.scrollTo(min(199, session.logLines.count - 1), anchor: .bottom)
                }
            }
            HStack {
                Button("Run Camera Check") { session.runCameraCheck() }
                Toggle("Detailed log", isOn: $settings.verboseLogging)
                    .onChange(of: settings.verboseLogging) { _, _ in session.settingsChanged() }
                Spacer()
                Button("Show Log Files") { session.revealLogs() }
            }
        }
        .padding(.top, 6)
    }
}

/// A menu of the values the camera says it accepts.
struct ControlPicker: View {
    let control: ExposureControl
    var width: CGFloat = 160
    let onChange: (Int64) -> Void

    var body: some View {
        if control.allowed.count > 1 {
            Picker("", selection: Binding(get: { control.current }, set: { onChange($0) })) {
                if !control.allowed.contains(control.current) {
                    Text(control.currentLabel).tag(control.current)
                }
                ForEach(Array(control.allowed.enumerated()), id: \.offset) { item in
                    Text(control.labels[item.offset]).tag(item.element)
                }
            }
            .labelsHidden()
            .frame(width: width)
            .disabled(!control.changeable)
        } else {
            Text(control.currentLabel).foregroundStyle(.secondary)
        }
    }
}
