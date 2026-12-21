import AppKit
import ImageKit
import PTPKit
import SwiftUI

/// Merging Pentax Pixel Shift photos into one full-colour 16-bit TIFF, from
/// the camera as they are taken or from files you drop or choose.
struct PixelShiftTool: View {
    @ObservedObject var session: CameraSession
    @ObservedObject var model: PixelShiftModel
    @State private var dropTargeted = false
    @State private var showTips = true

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
                        motionSection
                        exposureSection
                        savingSection
                        tipsSection
                    }
                    .padding(.trailing, 6)
                }
                .frame(width: 310)
            }
        }
        .padding(18)
        .frame(minWidth: 760, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { model.toolVisible = true }
        .onDisappear { model.toolVisible = false }
    }

    // MARK: Header

    @ViewBuilder private var headerButtons: some View {
        if session.isTethered {
            Button("Shoot") {
                if session.liveViewActive { session.setLiveView(false) }
                session.takePhoto()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.return, modifiers: .command)
            .help("Takes a photo. With Pixel Shift Resolution on in the camera and Merge each new shot on here, the merged TIFF follows.")
        }
    }

    // MARK: Picture

    private var pictureBar: some View {
        HStack(spacing: 10) {
            Toggle("Show movement", isOn: $model.showMotion)
                .toggleStyle(.checkbox)
                .disabled(model.preview == nil || model.savedWith?.motion == .off)
                .help("Tints red the places filled from a single frame because something moved")
            Spacer()
            if let name = model.working {
                ProgressView().controlSize(.small)
                Text(model.batchTotal > 0 ? "Merging \(model.batchDone + 1) of \(model.batchTotal): \(name)" : "Merging \(name)…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private var picture: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.85))
            if let image = model.preview {
                Image(decorative: image, scale: 1).resizable().interpolation(.medium).aspectRatio(contentMode: .fit)
            } else {
                Text(session.isTethered
                     ? "Turn on Pixel Shift Resolution in the camera and shoot, or drop a Pixel Shift PEF or DNG file here."
                     : "Drop a Pixel Shift PEF or DNG file here, or connect the camera to merge each shot as it is taken.")
                    .foregroundStyle(.white.opacity(0.7))
                    .multilineTextAlignment(.center)
                    .padding(30)
            }
        }
        .frame(minHeight: 360)
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(dropTargeted ? Color.accentColor : .clear, lineWidth: 2))
        .dropDestination(for: URL.self) { urls, _ in
            let raws = urls.filter { ImageFormats.isRaw($0) }
            guard !raws.isEmpty else { return false }
            for url in raws { model.merge(url) }
            return true
        } isTargeted: { dropTargeted = $0 }
    }

    @ViewBuilder private var pictureFooter: some View {
        if let source = model.lastSource {
            HStack(spacing: 8) {
                Text(source.lastPathComponent).font(.callout)
                if let output = model.lastOutput {
                    Text("→ \(output.lastPathComponent)").font(.callout).foregroundStyle(.secondary)
                    Button("Show in Finder") { model.revealOutput() }.controlSize(.small)
                }
                Spacer()
            }
        }
        if let details = model.details {
            Text(details).font(.caption).foregroundStyle(.secondary)
        }
        if let message = model.message {
            Text(message).font(.callout).foregroundStyle(.orange)
        }
    }

    // MARK: Controls

    private var motionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Motion correction").font(.headline)
            Picker("", selection: $model.settings.motion) {
                Text("Off").tag(MotionCorrection.off)
                Text("Low").tag(MotionCorrection.low)
                Text("Normal").tag(MotionCorrection.normal)
                Text("High").tag(MotionCorrection.high)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            Text("Where something moved between the four frames, such as leaves or water, the picture is filled from the first frame alone, so it shows no colour fringes there. High catches smaller movement; Off merges everything, for a still subject on a tripod.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var exposureSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Exposure").font(.headline)
                Spacer()
                Button("Reset") { model.settings.exposure = 0 }
                    .controlSize(.small)
                    .disabled(model.settings.exposure == 0)
            }
            HStack(spacing: 8) {
                Slider(value: $model.settings.exposure, in: -2...3, step: 0.1)
                Text(String(format: "%+.1f EV", model.settings.exposure))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 52, alignment: .trailing)
            }
            Text("The TIFF keeps the camera's white balance and colour with no tone curve, so it can look flatter and darker than the camera's JPEG. The preview follows the slider; Merge Again saves with it.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var savingSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Saving").font(.headline)
            Toggle("Merge each new shot", isOn: $model.autoMerge)
            HStack(spacing: 8) {
                Button("Merge Again") { model.mergeAgain() }
                    .disabled(model.lastSource == nil || model.isBusy)
                Button("Merge File…") { chooseFile() }
                Button("Merge Folder…") { chooseFolder() }
                    .disabled(model.batchTotal > 0)
                if model.batchTotal > 0 {
                    Button("Stop") { model.cancelBatch() }
                }
            }
            if model.batchTotal > 0 {
                ProgressView(value: Double(model.batchDone), total: Double(max(1, model.batchTotal)))
            }
            if model.settingsChanged {
                Text("The settings changed since this picture was saved. Merge Again to save it with them.")
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)
            }
            Text("Merged pictures are saved as 16-bit TIFF files in a Pixel Shift folder beside each RAW file, named like IMGP1234-pixelshift.tif. A K-1 picture is about 200 MB. Merging a file again replaces its TIFF.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var tipsSection: some View {
        DisclosureGroup("Shooting tips", isExpanded: $showTips) {
            VStack(alignment: .leading, spacing: 4) {
                Text("• Turn on Pixel Shift Resolution in the camera's shooting menu, and shoot RAW (PEF or DNG).")
                Text("• Use a sturdy tripod and the self-timer or the Shoot button here. The camera takes four frames, so anything that moves will need motion correction.")
                Text("• The merged TIFF has no demosaicing: each pixel has its own red, green and blue, so fine detail and colour are cleaner than in a single shot.")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.top, 4)
        }
        .font(.callout)
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.message = "Choose Pixel Shift RAW files (PEF or DNG) to merge."
        if panel.runModal() == .OK {
            for url in panel.urls where ImageFormats.isRaw(url) { model.merge(url) }
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "Choose a folder. Every Pixel Shift RAW file in it is merged with the current settings."
        if panel.runModal() == .OK, let url = panel.url {
            model.mergeFolder(url)
        }
    }
}
