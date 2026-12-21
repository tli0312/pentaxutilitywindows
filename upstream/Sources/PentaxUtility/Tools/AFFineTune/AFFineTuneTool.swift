import Charts
import ImageKit
import PTPKit
import SwiftUI
import ToolKit

/// Guides a series of test shots, one group per AF Fine Adjustment value you
/// set on the camera, and shows which value gave the sharpest result.
struct AFFineTuneTool: View {
    @ObservedObject var session: CameraSession
    @ObservedObject var model: FineTuneModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                CameraHeader(session: session)
                ProblemBanner(session: session)
                if !session.isTethered {
                    NeedsControlMode(session: session, what: "AF Fine-Tune Helper")
                        .frame(height: 230)
                }
                setupSection
                stepSection
                if let message = model.message {
                    Text(message).foregroundStyle(.orange)
                }
                if session.stuckPhoto {
                    Button("Discard Stuck Photo") { session.discardStuckPhoto() }
                        .help("Lets the camera drop the photo it couldn't send, so it can take the next one. The photo stays on the memory card.")
                }
                if !model.shots.isEmpty {
                    resultSection
                    measureSection
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    // MARK: Setup

    private var setupSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Set up").font(.headline)
            VStack(alignment: .leading, spacing: 3) {
                Text("1. Put the camera on a tripod, facing a flat target with fine detail, such as a focus chart or printed text, at the distance you usually shoot.")
                Text("2. Open the lens to its widest aperture, set AF-S with the centre focus point, and point it at the target.")
                Text("3. In the camera's menu, find AF Fine Adjustment and choose whether it applies to all lenses or only this one.")
                Text("The helper uses the viewfinder's autofocus, which is what fine adjustment changes, so it turns live view off for each shot.")
                    .padding(.top, 2)
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            HStack(spacing: 16) {
                Picker("Values", selection: $model.preset) {
                    ForEach(FineTuneModel.Preset.allCases) { preset in
                        Text(preset.title).tag(preset)
                    }
                }
                .frame(width: 260)
                Stepper("\(model.shotsPerValue) shots each", value: $model.shotsPerValue, in: 1...5)
                Toggle("Turn focus away first", isOn: $model.defocusFirst)
                    .help("Moves the focus a few steps away before each shot, so the camera focuses from scratch every time.")
                Spacer()
                Button(model.phase == .idle ? "Start Series" : "New Series") { model.start() }
                    .disabled(isShooting)
            }
        }
    }

    // MARK: The current step

    @ViewBuilder private var stepSection: some View {
        switch model.phase {
        case .idle:
            EmptyView()
        case .ready(let value):
            panel {
                VStack(alignment: .leading, spacing: 8) {
                    Text(progressText(value)).font(.caption).foregroundStyle(.secondary)
                    Text("Set AF Fine Adjustment to \(FineTuneModel.label(value)) on the camera, then press Shoot.")
                        .font(.title3.weight(.semibold))
                    HStack {
                        Button {
                            model.shoot()
                        } label: {
                            Label("Shoot \(model.shotsPerValue) at \(FineTuneModel.label(value))", systemImage: "camera.shutter.button")
                        }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.return, modifiers: [.command])
                        .disabled(!session.isTethered)
                        Spacer()
                        Button("Finish Now") { model.finishNow() }
                            .buttonStyle(.link)
                            .opacity(model.shots.isEmpty ? 0 : 1)
                    }
                }
            }
        case .shooting(let value):
            panel {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Shooting at \(FineTuneModel.label(value)): shot \(min(model.shotsPerValue, count(value) + 1)) of \(model.shotsPerValue)")
                    Spacer()
                    Button("Stop") { model.stopShooting() }
                }
            }
        case .finished:
            panel {
                VStack(alignment: .leading, spacing: 8) {
                    if let best = model.best {
                        Text("Sharpest at \(FineTuneModel.label(best.value))")
                            .font(.title3.weight(.semibold))
                        Text(bestDetail(best))
                            .foregroundStyle(.secondary)
                        HStack {
                            Button("Refine Around \(FineTuneModel.label(best.value))") { model.refine() }
                                .buttonStyle(.borderedProminent)
                            Button("New Series") { model.start() }
                        }
                    } else {
                        Text("No shot could be measured. Check the photos and try again.")
                    }
                }
            }
        }
    }

    private func bestDetail(_ best: (value: Int, peak: Double)) -> String {
        var text = "Set AF Fine Adjustment to \(FineTuneModel.label(best.value)) on the camera to keep it."
        if abs(best.peak - Double(best.value)) >= 0.25 {
            text += " The curve peaks near \(String(format: "%+.1f", best.peak)), so a refined series one step apart can settle it."
        }
        if model.bestIsAtEdge {
            text += " The sharpest value is at the end of this series, so the best one may lie further out. Refine around it to check."
        }
        return text
    }

    private func progressText(_ value: Int) -> String {
        let index = (model.values.firstIndex(of: value) ?? 0) + 1
        return "Value \(index) of \(model.values.count): \(model.values.map { FineTuneModel.label($0) }.joined(separator: "  "))"
    }

    private func count(_ value: Int) -> Int {
        model.shots.filter { $0.value == value }.count
    }

    private var isShooting: Bool {
        if case .shooting = model.phase { return true }
        return false
    }

    // MARK: Result chart

    private struct ShotPoint: Identifiable {
        let id: UUID
        let value: Double
        let score: Double
    }

    private struct AveragePoint: Identifiable {
        var id: Double { value }
        let value: Double
        let score: Double
    }

    private var resultSection: some View {
        let top: Double = max(model.topScore, 0.000001)
        let points: [ShotPoint] = model.shots.compactMap { shot -> ShotPoint? in
            guard let score = shot.score else { return nil }
            return ShotPoint(id: shot.id, value: Double(shot.value), score: score / top * 100)
        }
        let averages: [AveragePoint] = model.scores.keys.sorted().map { key -> AveragePoint in
            let list: [Double] = model.scores[key] ?? []
            let mean: Double = list.reduce(0, +) / Double(max(1, list.count))
            return AveragePoint(value: Double(key), score: mean / top * 100)
        }
        let peak: Double? = model.best?.peak
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Sharpness").font(.headline)
                if model.measuring > 0 {
                    ProgressView().controlSize(.small)
                    Text("Measuring…").font(.caption).foregroundStyle(.secondary)
                }
            }
            Chart {
                ForEach(averages) { item in
                    LineMark(x: .value("AF Fine Adjustment", item.value), y: .value("Sharpness", item.score))
                        .foregroundStyle(Color.accentColor)
                }
                ForEach(points) { item in
                    PointMark(x: .value("AF Fine Adjustment", item.value), y: .value("Sharpness", item.score))
                        .foregroundStyle(Color.secondary)
                }
                if let peak, model.phase == .finished {
                    RuleMark(x: .value("Peak", peak))
                        .foregroundStyle(Color.green)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
            }
            .chartXScale(domain: xDomain)
            .chartYScale(domain: 0.0...105.0)
            .chartXAxisLabel("AF Fine Adjustment")
            .chartYAxisLabel("Sharpness, % of the best shot")
            .frame(height: 220)
            .frame(maxWidth: 760)
            Text("Each dot is one shot, measured in the square shown on the photo below. The line joins each value's average. Shots of the same value can differ a little, which is why it takes more than one.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var xDomain: ClosedRange<Double> {
        let low = Double(model.values.min() ?? -8) - 1
        let high = Double(model.values.max() ?? 8) + 1
        return low...high
    }

    // MARK: Where it measures

    @ViewBuilder private var measureSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Where it measures").font(.headline)
            if let image = model.lastPreview {
                let extent = CGRect(x: 0, y: 0, width: image.width, height: image.height)
                let patch = PhotoPixels.patch(around: model.measurePoint, in: extent, fraction: FineTuneModel.patchFraction)
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .overlay {
                        GeometryReader { geo in
                            ZStack(alignment: .topLeading) {
                                Rectangle()
                                    .strokeBorder(Color.green, lineWidth: 2)
                                    .frame(width: patch.width * geo.size.width, height: patch.height * geo.size.height)
                                    .offset(x: patch.minX * geo.size.width, y: patch.minY * geo.size.height)
                                Color.clear
                                    .contentShape(Rectangle())
                                    .onTapGesture(coordinateSpace: .local) { location in
                                        guard geo.size.width > 0, geo.size.height > 0 else { return }
                                        model.setMeasurePoint(CGPoint(x: location.x / geo.size.width, y: location.y / geo.size.height))
                                    }
                            }
                        }
                    }
                    .frame(maxWidth: 760, maxHeight: 460)
                Text("The latest shot. Click to measure a different spot; every shot is measured again there. Put the square on detail at the focus point.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("The latest shot shows here once it arrives.").foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Helpers

    private func panel<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.08)))
    }
}
