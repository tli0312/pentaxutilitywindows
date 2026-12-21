import AppKit
import ImageKit
import PTPKit
import SwiftUI

/// Scanning negatives with the camera: live view shown as a positive for
/// framing, and each shot turned into a 16-bit positive TIFF.
struct FilmScanTool: View {
    @ObservedObject var session: CameraSession
    @ObservedObject var model: FilmScanModel
    @ObservedObject var liveView: LiveViewModel
    @State private var showing: Showing = .lastShot
    @State private var dropTargeted = false
    @State private var showSetup = true

    enum Showing: String, CaseIterable {
        case live = "Live"
        case lastShot = "Last shot"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CameraHeader(session: session) { headerButtons }
            ProblemBanner(session: session)
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    pictureBar
                    picture
                    pictureFooter
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        filmSection
                        baseSection
                        adjustSection
                        outputSection
                        setupSection
                    }
                    .padding(.trailing, 6)
                }
                .frame(width: 310)
            }
        }
        .padding(18)
        .frame(minWidth: 760, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { model.toolVisible = true }
        // Live view keeps the mirror up and uses the battery, so it stops when
        // you leave this tool.
        .onDisappear {
            model.toolVisible = false
            if session.liveViewActive { session.setLiveView(false) }
        }
        .onReceive(liveView.$frame) { frame in
            if showing == .live { model.liveFrame(frame) }
        }
        .onChange(of: session.liveViewActive) { _, on in showing = on ? .live : .lastShot }
        .onChange(of: model.lastSource) { _, _ in
            if !session.liveViewActive { showing = .lastShot }
        }
    }

    // MARK: Header

    @ViewBuilder private var headerButtons: some View {
        if session.isTethered {
            if session.liveViewActive {
                Button("Stop Live View") { session.setLiveView(false) }
            } else {
                Button("Start Live View") { session.setLiveView(true) }
            }
            Button("Shoot") { shoot() }
                .buttonStyle(.borderedProminent)
                .disabled(!session.canShoot)
                .keyboardShortcut(.return, modifiers: .command)
                .help("Takes the frame into the session folder. With Convert each new shot on, its positive follows.")
        }
    }

    private func shoot() {
        if session.liveViewActive { session.setLiveView(false) }
        session.takePhoto()
    }

    // MARK: Picture

    private var pictureBar: some View {
        HStack(spacing: 10) {
            Picker("", selection: $showing) {
                ForEach(Showing.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Button { model.rotate() } label: { Image(systemName: "rotate.right") }
                .help("Turn a quarter turn clockwise")
            Button { model.toggleMirror() } label: { Image(systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right") }
                .help("Flip left to right, for a negative shot from the emulsion side")
            Spacer()
            if model.waitingForRaw {
                ProgressView().controlSize(.small)
                Text("Waiting for the RAW file…").font(.callout).foregroundStyle(.secondary)
            } else if let name = model.working {
                ProgressView().controlSize(.small)
                Text(model.batchTotal > 0 ? "Converting \(model.batchDone + 1) of \(model.batchTotal): \(name)" : "Converting \(name)…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder private var picture: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.85))
            switch showing {
            case .live:
                if let image = model.livePreview, session.liveViewActive {
                    Image(decorative: image, scale: 1).resizable().interpolation(.medium).aspectRatio(contentMode: .fit)
                } else {
                    placeholder(session.isTethered ? "Start live view to frame the negative." : "Connect the camera in Pentax control mode for live view, or drop a scan here.")
                }
            case .lastShot:
                if let image = model.preview {
                    GeometryReader { geo in
                        let fitted = fit(CGSize(width: image.width, height: image.height), in: geo.size)
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .interpolation(.medium)
                            .frame(width: fitted.width, height: fitted.height)
                            .onTapGesture(coordinateSpace: .local) { point in
                                guard model.pickingBase else { return }
                                model.pickBase(atX: point.x / max(1, fitted.width),
                                               y: point.y / max(1, fitted.height))
                            }
                            .position(x: fitted.midX, y: fitted.midY)
                    }
                } else {
                    placeholder("Shoot a frame, or drop a RAW or JPEG scan here, to see it as a positive.")
                }
            }
        }
        .frame(minHeight: 360)
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(dropTargeted ? Color.accentColor : .clear, lineWidth: 2))
        .dropDestination(for: URL.self) { urls, _ in
            let scans = urls.filter { ImageFormats.isCandidate($0) }
            guard !scans.isEmpty else { return false }
            for url in scans { model.convert(url) }
            showing = .lastShot
            return true
        } isTargeted: { dropTargeted = $0 }
    }

    private func placeholder(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.white.opacity(0.7))
            .multilineTextAlignment(.center)
            .padding(30)
    }

    private func fit(_ size: CGSize, in box: CGSize) -> CGRect {
        guard size.width > 0, size.height > 0, box.width > 0, box.height > 0 else { return .zero }
        let scale = min(box.width / size.width, box.height / size.height)
        let w = size.width * scale, h = size.height * scale
        return CGRect(x: (box.width - w) / 2, y: (box.height - h) / 2, width: w, height: h)
    }

    @ViewBuilder private var pictureFooter: some View {
        if showing == .live && session.liveViewActive {
            Text("Live view is the camera's own small JPEG, balanced frame by frame. Use it to frame and focus; the saved positive is made from the RAW file.")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else if model.pickingBase {
            Text("Click the bare film edge: the clear orange strip between frames or beside the sprocket holes.")
                .font(.callout)
                .foregroundStyle(Color.accentColor)
        } else if let source = model.lastSource {
            HStack(spacing: 8) {
                Text(source.lastPathComponent).font(.callout)
                if let output = model.lastOutput {
                    Text("→ \(output.lastPathComponent)").font(.callout).foregroundStyle(.secondary)
                    Button("Show in Finder") { model.revealOutput() }.controlSize(.small)
                }
                Spacer()
            }
        }
        if let message = model.message {
            Text(message).font(.callout).foregroundStyle(.orange)
        }
    }

    // MARK: Controls

    private var filmSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Film").font(.headline)
            Picker("", selection: $model.recipe.kind) {
                ForEach(FilmKind.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            Button("New Roll") { model.newRoll() }
                .help("Forgets the picked base and locked colour")
        }
    }

    private var baseSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Film base").font(.headline)
            HStack(spacing: 8) {
                swatch
                Text(model.baseIsPicked ? "Picked by hand" : "Found in each frame")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Button(model.pickingBase ? "Cancel" : "Pick Base…") {
                    model.pickingBase.toggle()
                    if model.pickingBase { showing = .lastShot }
                }
                .disabled(model.preview == nil && !model.pickingBase)
                if model.baseIsPicked {
                    Button("Find Automatically") { model.forgetBase() }
                }
            }
            Text("Finding it works when some clear film edge is in the frame and no bare light shows. If the sprocket holes or light around the film are in the frame, pick the base by hand once per roll.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Divider()
            Toggle("Same colour for the whole roll", isOn: Binding(
                get: { model.colourIsLocked },
                set: { $0 ? model.lockColour() : model.unlockColour() }))
                .disabled(!model.colourIsLocked && model.preview == nil)
            Text(model.colourIsLocked
                 ? "Every frame uses the colour of the frame you locked. Good for a roll shot in the same light."
                 : "Each frame is balanced on its own. Turn this on with a well balanced frame showing to keep its colour.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var swatch: some View {
        if let base = model.shownBase {
            let top = max(base.r, base.g, base.b, 1e-6)
            RoundedRectangle(cornerRadius: 4)
                .fill(Color(.sRGBLinear, red: Double(base.r / top), green: Double(base.g / top), blue: Double(base.b / top)))
                .frame(width: 34, height: 20)
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.secondary.opacity(0.4)))
        } else {
            RoundedRectangle(cornerRadius: 4)
                .strokeBorder(Color.secondary.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                .frame(width: 34, height: 20)
        }
    }

    private var adjustSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Adjust").font(.headline)
                Spacer()
                Button("Reset") { model.resetAdjustments() }
                    .controlSize(.small)
                    .disabled(model.recipe.adjustments == NegativeAdjustments())
            }
            slider("Brightness", $model.recipe.adjustments.brightness)
            slider("Contrast", $model.recipe.adjustments.contrast)
            if model.recipe.kind == .colour {
                slider("Warmth", $model.recipe.adjustments.warmth)
                slider("Tint", $model.recipe.adjustments.tint)
            }
            Text("The preview follows the sliders. Convert Again saves the shot with them.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func slider(_ title: String, _ value: Binding<Float>) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.callout).frame(width: 80, alignment: .leading)
            Slider(value: value, in: -1...1)
            Text(String(format: "%+.2f", value.wrappedValue))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 40, alignment: .trailing)
        }
    }

    private var outputSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Saving").font(.headline)
            Toggle("Convert each new shot", isOn: $model.autoConvert)
            HStack(spacing: 8) {
                Button("Convert Again") { model.convertAgain() }
                    .disabled(model.lastSource == nil || model.isBusy)
                Button("Convert Folder…") { chooseFolder() }
                    .disabled(model.batchTotal > 0)
                if model.batchTotal > 0 {
                    Button("Stop") { model.cancelBatch() }
                }
            }
            if model.batchTotal > 0 {
                ProgressView(value: Double(model.batchDone), total: Double(max(1, model.batchTotal)))
            }
            Text("Positives are saved as 16-bit TIFF files in a Positives folder beside each scan, named like IMGP1234-positive.tif. A K-1 frame is about 200 MB. Converting a frame again replaces its TIFF.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var setupSection: some View {
        DisclosureGroup("Setting up", isExpanded: $showSetup) {
            VStack(alignment: .leading, spacing: 4) {
                Text("• An even light under the film: a light pad or a phone screen at full white, with the room dark.")
                Text("• A holder that keeps the film flat and square to the lens. A macro lens at 1:1 fills the frame with 35 mm.")
                Text("• Shoot RAW or RAW+JPEG at base ISO, f/5.6 to f/8, with the self-timer or tethered shutter.")
                Text("• Expose so the clear film edge is bright but not clipped: check the histogram in Live View.")
                Text("• Pick the base on the first frame of each roll, then lock the colour once a frame looks right.")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.top, 4)
        }
        .font(.callout)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "Choose a folder of negative scans. Each one is converted with the current settings."
        if panel.runModal() == .OK, let url = panel.url {
            model.convertFolder(url)
            showing = .lastShot
        }
    }
}
