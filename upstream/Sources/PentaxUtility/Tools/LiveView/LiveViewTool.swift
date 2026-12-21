import ImageKit
import PTPKit
import SwiftUI

/// The camera's live view, with a grid, histogram, focus peaking, focus steps
/// and the focus check shot. Over USB the K-1 and KP send 720 × 480 frames
/// with no magnified view, so critical focus is judged on the focus check
/// shot: a full-resolution photo shown at 100% around the focus point.
struct LiveViewTool: View {
    @ObservedObject var session: CameraSession
    @ObservedObject var settings: AppSettings
    @ObservedObject var liveView: LiveViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CameraHeader(session: session) { headerButtons }
            ProblemBanner(session: session)
            if session.isTethered {
                optionsBar
                HStack(alignment: .top, spacing: 12) {
                    picture
                    if settings.liveViewHistogram || settings.liveViewPeaking { sidePanel }
                }
                focusBar
                exposureBar
            } else {
                NeedsControlMode(session: session, what: "Live view")
            }
        }
        .padding(18)
        .frame(minWidth: 640, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // Live view keeps the mirror up and uses the battery, so it stops when
        // you leave this tool.
        .onDisappear { if session.liveViewActive { session.setLiveView(false) } }
    }

    // MARK: Header and options

    @ViewBuilder private var headerButtons: some View {
        if session.isTethered {
            if session.liveViewActive {
                Text(String(format: "%.0f fps", liveView.framesPerSecond))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                Button("Stop Live View") { session.setLiveView(false) }
            } else {
                Button("Start Live View") { session.setLiveView(true) }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    private var optionsBar: some View {
        HStack(spacing: 14) {
            Picker("Grid", selection: $settings.liveViewGrid) {
                Text("None").tag("off")
                Text("Thirds").tag("thirds")
                Text("Fine").tag("fine")
            }
            .pickerStyle(.segmented)
            .fixedSize()
            Toggle("Focus peaking", isOn: $settings.liveViewPeaking)
            if settings.liveViewPeaking {
                Picker("Sensitivity", selection: $settings.liveViewPeakingLevel) {
                    ForEach(FocusPeaking.Level.allCases, id: \.rawValue) { level in
                        Text(level.title).tag(level.rawValue)
                    }
                }
                .fixedSize()
            }
            Toggle("Histogram", isOn: $settings.liveViewHistogram)
            Spacer()
        }
        .font(.callout)
    }

    // MARK: Picture

    @ViewBuilder private var picture: some View {
        switch session.focusCheck {
        case .idle:
            liveFrame
        case .waiting:
            placeholder { ProgressView("Taking the focus check shot…") }
        case .loading(let name):
            placeholder { ProgressView("Opening \(name)…") }
        case .failed(let message):
            placeholder {
                VStack(spacing: 10) {
                    Text(message)
                    Button("Back to Live View") { session.dismissFocusCheck() }
                }
            }
        case .ready(let shot):
            FocusCheckView(shot: shot, point: liveView.focusPoint, zoom: $settings.focusCheckZoom) {
                session.dismissFocusCheck()
            }
        }
    }

    private func placeholder<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(Color.black)
            content()
                .foregroundStyle(.white)
                .environment(\.colorScheme, .dark)
        }
        .frame(maxWidth: .infinity, minHeight: 300, maxHeight: .infinity)
    }

    @ViewBuilder private var liveFrame: some View {
        if session.liveViewActive, let frame = liveView.frame {
            LiveFrameView(frame: frame, peaking: settings.liveViewPeaking ? liveView.peaking : nil,
                          grid: settings.liveViewGrid, focusPoint: $liveView.focusPoint)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if session.liveViewActive {
            placeholder { ProgressView("Waiting for the first frame…") }
        } else {
            placeholder {
                VStack(spacing: 10) {
                    Text("Live view is off.")
                    Button("Start Live View") { session.setLiveView(true) }
                }
            }
        }
    }

    private var sidePanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            if settings.liveViewHistogram {
                Text("Histogram").font(.headline)
                if let h = liveView.histogram {
                    HistogramView(histogram: h)
                        .frame(width: 220, height: 110)
                    Text(clipping(h))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.1))
                        .frame(width: 220, height: 110)
                }
                Text("From the live view frame, which the camera has already processed, so it is a guide to the JPEG rather than the RAW file.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 220, alignment: .leading)
            }
            if settings.liveViewPeaking {
                Text("Peaking").font(.headline)
                Text(liveView.sharpness.map { String(format: "%.2f%% of the frame marked", $0 * 100) } ?? "–")
                    .font(.callout.monospacedDigit())
                Text("Red marks the sharpest edges. The share of the frame marked rises as focus gets closer, for the same scene.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 220, alignment: .leading)
            }
            Spacer(minLength: 0)
        }
        .frame(width: 220)
    }

    private func clipping(_ h: Histogram) -> String {
        String(format: "Bright clipped %.1f%% · dark %.1f%%", h.clippedHighlights * 100, h.clippedShadows * 100)
    }

    // MARK: Focus and shooting

    private var focusBar: some View {
        HStack(spacing: 6) {
            Text("Focus").font(.headline)
            focusButton("◀◀◀", steps: -5, key: .leftArrow, modifiers: .shift, help: "Nearer, large step (⇧←)")
            focusButton("◀◀", steps: -2, key: .leftArrow, modifiers: .option, help: "Nearer (⌥←)")
            focusButton("◀", steps: -1, key: .leftArrow, modifiers: [], help: "Nearer, small step (←)")
            Button("AF") { session.autofocus() }
                .keyboardShortcut("a", modifiers: [])
                .help("Autofocus without taking a photo (A)")
            focusButton("▶", steps: 1, key: .rightArrow, modifiers: [], help: "Farther, small step (→)")
            focusButton("▶▶", steps: 2, key: .rightArrow, modifiers: .option, help: "Farther (⌥→)")
            focusButton("▶▶▶", steps: 5, key: .rightArrow, modifiers: .shift, help: "Farther, large step (⇧→)")
            Toggle("Reverse", isOn: $settings.reverseFocus)
                .onChange(of: settings.reverseFocus) { _, _ in session.settingsChanged() }
                .help("Swap near and far, if a body turns the other way")
            Spacer()
            Button {
                session.takeFocusCheck()
            } label: {
                Label("Focus Check", systemImage: "plus.magnifyingglass")
            }
            .keyboardShortcut("f", modifiers: [])
            .disabled(isWaitingForCamera)
            .help("Take a full-resolution photo without autofocus and show it at 100% around the focus point (F). It isn't saved to your folder.")
            Button {
                session.takePhoto()
            } label: {
                Label("Take Photo", systemImage: "camera.fill")
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.space, modifiers: [])
            .disabled(isWaitingForCamera || !session.canShoot)
            .help(session.canShoot ? "Take a photo and save it to the save folder (Space)" : "This camera can't take photos from the Mac")
        }
    }

    private func focusButton(_ title: String, steps: Int, key: KeyEquivalent, modifiers: EventModifiers, help: String) -> some View {
        Button(title) { session.focus(steps: steps) }
            .keyboardShortcut(key, modifiers: modifiers)
            .help(help)
    }

    private var isWaitingForCamera: Bool {
        switch session.captureState {
        case .idle: return false
        default: return true
        }
    }

    private var exposureBar: some View {
        HStack(spacing: 12) {
            ForEach(session.controls) { control in
                HStack(spacing: 4) {
                    Text(control.title).font(.callout).foregroundStyle(.secondary)
                    ControlPicker(control: control, width: 110) { value in session.set(control, to: value) }
                }
            }
            Spacer()
            Text("Click the picture to choose where the focus check looks.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// One live view frame with the peaking overlay, the grid and the focus point.
/// A click moves the focus point.
struct LiveFrameView: View {
    let frame: CGImage
    let peaking: CGImage?
    let grid: String
    @Binding var focusPoint: CGPoint

    var body: some View {
        let aspect = CGFloat(frame.width) / CGFloat(max(1, frame.height))
        ZStack {
            Color.black
            GeometryReader { geo in
                let size = geo.size
                ZStack {
                    Image(decorative: frame, scale: 1)
                        .resizable()
                        .interpolation(.medium)
                    if let peaking {
                        Image(decorative: peaking, scale: 1)
                            .resizable()
                            .interpolation(.none)
                    }
                    GridOverlay(kind: grid)
                    FocusPointMarker()
                        .position(x: focusPoint.x * size.width, y: focusPoint.y * size.height)
                }
                .contentShape(Rectangle())
                .onTapGesture(coordinateSpace: .local) { location in
                    guard size.width > 0, size.height > 0 else { return }
                    focusPoint = CGPoint(x: min(max(location.x / size.width, 0), 1),
                                         y: min(max(location.y / size.height, 0), 1))
                }
            }
            .aspectRatio(aspect, contentMode: .fit)
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .frame(minHeight: 300)
    }
}

struct GridOverlay: View {
    let kind: String

    var body: some View {
        Canvas { context, size in
            let divisions: Int
            switch kind {
            case "thirds": divisions = 3
            case "fine": divisions = 6
            default: return
            }
            var path = Path()
            for i in 1..<divisions {
                let x = size.width * CGFloat(i) / CGFloat(divisions)
                let y = size.height * CGFloat(i) / CGFloat(divisions)
                path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: size.height))
                path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(path, with: .color(.white.opacity(0.45)), lineWidth: 0.7)
        }
        .allowsHitTesting(false)
    }
}

struct FocusPointMarker: View {
    var body: some View {
        ZStack {
            Rectangle().stroke(Color.black.opacity(0.6), lineWidth: 3)
            Rectangle().stroke(Color.yellow, lineWidth: 1.5)
        }
        .frame(width: 44, height: 30)
        .allowsHitTesting(false)
    }
}

/// Brightness as a filled shape, with red, green and blue as lines.
struct HistogramView: View {
    let histogram: Histogram

    var body: some View {
        Canvas { context, size in
            let peak = CGFloat(max(1, (histogram.luma.dropFirst().dropLast().max() ?? 1)))
            func path(_ bins: [Int], filled: Bool) -> Path {
                var p = Path()
                let step = size.width / 255
                p.move(to: CGPoint(x: 0, y: size.height))
                for (i, n) in bins.enumerated() {
                    let h = min(1, CGFloat(n) / peak) * size.height
                    p.addLine(to: CGPoint(x: CGFloat(i) * step, y: size.height - h))
                }
                if filled {
                    p.addLine(to: CGPoint(x: size.width, y: size.height))
                    p.closeSubpath()
                }
                return p
            }
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black.opacity(0.75)))
            context.fill(path(histogram.luma, filled: true), with: .color(.white.opacity(0.35)))
            context.stroke(path(histogram.red, filled: false), with: .color(.red.opacity(0.8)), lineWidth: 1)
            context.stroke(path(histogram.green, filled: false), with: .color(.green.opacity(0.8)), lineWidth: 1)
            context.stroke(path(histogram.blue, filled: false), with: .color(.blue.opacity(0.9)), lineWidth: 1)
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}

/// The focus check shot at 100% (or 200%) around the focus point.
struct FocusCheckView: View {
    let shot: CameraSession.FocusCheckShot
    let point: CGPoint
    @Binding var zoom: Int
    let onClose: () -> Void

    /// How much of the screen the crop covers, in points.
    private let viewSize = CGSize(width: 720, height: 480)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text("Focus check: \(shot.url.lastPathComponent), \(shot.image.width) × \(shot.image.height)")
                    .font(.callout)
                Picker("", selection: $zoom) {
                    Text("100%").tag(1)
                    Text("200%").tag(2)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                Button("Back to Live View", action: onClose)
                    .keyboardShortcut(.escape, modifiers: [])
            }
            ScrollView([.horizontal, .vertical]) {
                if let crop {
                    Image(decorative: crop, scale: 1)
                        .resizable()
                        .interpolation(.none)
                        .frame(width: CGFloat(crop.width * zoom), height: CGFloat(crop.height * zoom))
                }
            }
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .frame(maxWidth: .infinity, minHeight: 300, maxHeight: .infinity)
            Text("One photo pixel per screen point at 100%. The shot isn't in your save folder and is deleted when you take the next one or quit; it stays on the memory card.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var crop: CGImage? {
        let r = FocusCheckCrop.rect(point: (Double(point.x), Double(point.y)),
                                    imageWidth: shot.image.width, imageHeight: shot.image.height,
                                    cropWidth: Int(viewSize.width) / zoom, cropHeight: Int(viewSize.height) / zoom)
        return shot.image.cropping(to: CGRect(x: r.x, y: r.y, width: r.width, height: r.height))
    }
}
