import AppKit
import ImageKit
import PTPKit
import SwiftUI

/// Shoots a focus stack: a series with the focus moved a set number of
/// steps between shots, saved in its own folder for a stacking app.
struct FocusStackTool: View {
    @ObservedObject var session: CameraSession
    @ObservedObject var model: FocusStackModel
    @ObservedObject var liveView: LiveViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CameraHeader(session: session) { headerButtons }
            ProblemBanner(session: session)
            if session.isTethered {
                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        picture
                        focusBar
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            rangeSection
                            seriesSection
                            resultSection
                            tips
                        }
                        .padding(.trailing, 6)
                    }
                    .frame(width: 320)
                }
            } else {
                NeedsControlMode(session: session, what: "Focus Stacking")
            }
        }
        .padding(18)
        .frame(minWidth: 760, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onDisappear { if session.liveViewActive && !model.isShooting { session.setLiveView(false) } }
    }

    @ViewBuilder private var headerButtons: some View {
        if session.isTethered {
            if session.liveViewActive {
                Button("Stop Live View") { session.setLiveView(false) }
            } else {
                Button("Start Live View") { session.setLiveView(true) }
                    .disabled(model.isShooting)
            }
        }
    }

    // MARK: Picture and focus

    private var picture: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.85))
            if session.liveViewActive, let frame = liveView.frame {
                Image(decorative: frame, scale: 1).resizable().interpolation(.medium).aspectRatio(contentMode: .fit)
            } else if case .shooting(let shot, let total) = model.phase {
                VStack(spacing: 10) {
                    ProgressView(value: Double(shot - 1), total: Double(max(1, total)))
                        .frame(width: 260)
                    Text("Shot \(shot) of \(total)").foregroundStyle(.white)
                }
            } else {
                Text("Start live view to find the near and far ends of the subject.")
                    .foregroundStyle(.white.opacity(0.7))
                    .padding(30)
            }
        }
        .frame(minHeight: 320)
    }

    private var focusBar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("Gaps").font(.headline)
                gapButton("◀◀◀", -5, .leftArrow, .shift, "Nearer by five gaps between shots (⇧←)")
                gapButton("◀", -1, .leftArrow, [], "Nearer by one gap between shots (←)")
                gapButton("▶", 1, .rightArrow, [], "Farther by one gap between shots (→)")
                gapButton("▶▶▶", 5, .rightArrow, .shift, "Farther by five gaps between shots (⇧→)")
                Spacer()
                if let offset = model.markedOffset {
                    Text("Moved \(offset > 0 ? "+" : "")\(offset) gaps").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 6) {
                Text("Fine").font(.headline)
                nudgeButton("◀", -1, .leftArrow, .option, "Nearer by a small move, to set the start (⌥←)")
                nudgeButton("▶", 1, .rightArrow, .option, "Farther by a small move, to set the start (⌥→)")
                Text("One gap is \(model.stepSize) focus steps, the move between two shots.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .disabled(model.isShooting)
    }

    private func gapButton(_ title: String, _ gaps: Int, _ key: KeyEquivalent, _ modifiers: EventModifiers, _ help: String) -> some View {
        Button(title) { model.moveGaps(gaps) }
            .keyboardShortcut(key, modifiers: modifiers)
            .help(help)
    }

    private func nudgeButton(_ title: String, _ steps: Int, _ key: KeyEquivalent, _ modifiers: EventModifiers, _ help: String) -> some View {
        Button(title) { model.nudge(steps) }
            .keyboardShortcut(key, modifiers: modifiers)
            .help(help)
            .disabled(model.markedOffset != nil)
    }

    // MARK: Settings

    private var rangeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("1. Find the range").font(.headline)
            Text("Focus on the nearest part of the subject and press Mark Start. Then move to the farthest part with the gap buttons and press Mark End. Each press moves exactly as far as the series moves between shots, so watch live view: if one gap barely changes the focus, raise Steps between shots before you mark. The series runs back from the end.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                if model.markedOffset == nil {
                    Button("Mark Start") { model.markStart() }
                } else {
                    Button("Mark End") { model.markEnd() }
                        .buttonStyle(.borderedProminent)
                    Button("Cancel") { model.cancelMarking() }
                }
            }
            .disabled(model.isShooting)
            Text("Or skip this: focus on one end, and set the shots and direction yourself.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var seriesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("2. Shoot the series").font(.headline)
            Stepper("Steps between shots: \(model.stepSize)", value: $model.stepSize, in: FocusStackModel.stepRange)
                .help("Fewer steps means more overlap between shots. Close up or at wide apertures, use fewer.")
            Stepper("Shots: \(model.shotCount)", value: $model.shotCount, in: FocusStackModel.shotRange)
            Picker("Direction", selection: $model.direction) {
                ForEach(FocusStackModel.Direction.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .fixedSize()
            HStack {
                Text("Settle")
                Slider(value: $model.settle, in: 0...5, step: 0.5)
                Text(String(format: "%.1f s", model.settle)).font(.callout.monospacedDigit()).frame(width: 44, alignment: .trailing)
            }
            .help("Waits after each focus move before the shot, so the camera stops shaking.")
            Text("Covers \(model.span) focus steps in \(model.shotCount - 1) gaps. The ◀ ▶ gap buttons show one gap in live view.")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                if model.isShooting {
                    Button("Stop After This Shot") { model.stop() }
                } else {
                    Button("Start Series") { model.start() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.return, modifiers: .command)
                }
            }
            if let message = model.message {
                Text(message).font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
        .disabled(model.markedOffset != nil && !model.isShooting)
    }

    @ViewBuilder private var resultSection: some View {
        if let folder = model.folder, !model.files.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("3. Merge").font(.headline)
                Text("\(model.shotsTaken) shots in Focus Stacks/\(folder.lastPathComponent)")
                    .font(.callout)
                HStack(spacing: 8) {
                    Button("Show in Finder") { model.reveal() }
                    Button("Return Focus") { model.returnToStart() }
                        .disabled(model.isShooting)
                        .help("Moves focus back to where the series started")
                }
                if let app = model.stackApp {
                    HStack(spacing: 8) {
                        if !model.rawFiles.isEmpty {
                            Button("Open RAW in \(appName(app))") { model.open(raw: true) }
                        }
                        if !model.jpegFiles.isEmpty {
                            Button("Open JPEG in \(appName(app))") { model.open(raw: false) }
                        }
                    }
                    .disabled(model.isShooting)
                    Button("Choose Another App…") { model.chooseApp() }
                        .controlSize(.small)
                } else {
                    Button("Choose Stacking App…") { model.chooseApp() }
                }
            }
        }
    }

    private func appName(_ url: URL) -> String {
        FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    private var tips: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Tips").font(.callout.weight(.semibold))
            Text("• Use an autofocus lens set to AF; the camera moves the focus itself. Manual focus lenses and macro rails can't be driven.")
            Text("• Set exposure in manual mode so every shot matches, and use a tripod.")
            Text("• A focus step's size depends on the lens and the distance, and small moves can move the lens less than their share. Check one gap with ◀ ▶ in live view before you start.")
            Text("• Before the first shot the lens moves one gap back and forward again, to take up the play in its focus drive.")
            Text("• Merging is done in another app, such as Helicon Focus, Zerene Stacker or Affinity Photo.")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}
