import AppKit
import Charts
import ImageKit
import PTPKit
import SwiftUI

/// Measures how big the stars are while you focus: the half-flux radius of
/// the stars in a box you draw, from live view or from test shots, with a
/// graph so the best point shows while you turn the ring or step focus.
struct StarFocusTool: View {
    @ObservedObject var session: CameraSession
    @ObservedObject var model: StarFocusModel
    @ObservedObject var liveView: LiveViewModel
    @State private var graphBy: GraphBy = .time
    @State private var dragStart: CGPoint?
    @State private var dragNow: CGPoint?

    enum GraphBy: String, CaseIterable {
        case time = "Reading"
        case position = "Focus position"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CameraHeader(session: session) { headerButtons }
            ProblemBanner(session: session)
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    pictureBar
                    picture
                    focusBar
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        readingSection
                        graphSection
                        shotSection
                        sweepSection
                        notesSection
                    }
                    .padding(.trailing, 6)
                }
                .frame(width: 340)
            }
        }
        .padding(18)
        .frame(minWidth: 800, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { model.toolVisible = true }
        .onDisappear {
            model.toolVisible = false
            if session.liveViewActive && !model.isBusy { session.setLiveView(false) }
        }
        .onReceive(liveView.$frame) { frame in
            if session.liveViewActive { model.liveFrame(frame) }
        }
    }

    // MARK: Header

    @ViewBuilder private var headerButtons: some View {
        if session.isTethered {
            if session.liveViewActive {
                Button("Stop Live View") { session.setLiveView(false) }
            } else {
                Button("Start Live View") { session.setLiveView(true) }
                    .disabled(model.isBusy)
            }
        }
    }

    // MARK: Picture

    private var pictureBar: some View {
        HStack(spacing: 10) {
            Picker("Measure", selection: $model.source) {
                ForEach(StarFocusModel.Source.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .fixedSize()
            .disabled(model.isBusy)
            Spacer()
            Text("Drag on the picture to draw the box.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Whole Frame") { model.wholeFrame() }
                .controlSize(.small)
        }
    }

    private var shownImage: CGImage? {
        if model.source == .liveView, session.liveViewActive, let frame = liveView.frame { return frame }
        return model.shotPreview
    }

    private var picture: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.9))
                if let image = shownImage {
                    let rect = Self.fit(CGSize(width: image.width, height: image.height), in: geo.size)
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .interpolation(.medium)
                        .frame(width: rect.width, height: rect.height)
                        .offset(x: rect.minX, y: rect.minY)
                    overlay(in: rect)
                        .contentShape(Rectangle())
                        .gesture(boxDrag(in: rect))
                } else {
                    placeholder
                        .frame(width: geo.size.width, height: geo.size.height)
                }
            }
        }
        .frame(minHeight: 340)
    }

    @ViewBuilder private var placeholder: some View {
        VStack(spacing: 10) {
            if model.measuring || model.isBusy {
                ProgressView().controlSize(.small)
                Text(model.isBusy ? "Waiting for the test shot…" : "Measuring…")
            } else if model.source == .liveView {
                Text(session.isTethered
                     ? "Start live view, point at a bright star and draw a box around it."
                     : "Put the camera in Pentax control mode to use live view.")
            } else {
                Text(session.isTethered
                     ? "Take a test shot. Its stars are measured at full resolution."
                     : "Put the camera in Pentax control mode to take test shots.")
            }
        }
        .foregroundStyle(.white.opacity(0.75))
        .multilineTextAlignment(.center)
        .padding(30)
    }

    /// The box, the box being drawn, and a circle on each measured star.
    private func overlay(in rect: CGRect) -> some View {
        let drawing = dragStart.flatMap { a in dragNow.map { b in Self.box(a, b) } }
        let box = drawing ?? model.box
        return ZStack(alignment: .topLeading) {
            Color.clear
            Path { p in p.addRect(Self.place(box, in: rect)) }
                .stroke(Color.yellow, style: StrokeStyle(lineWidth: 1.5, dash: drawing == nil ? [] : [5, 4]))
            if drawing == nil, let m = model.measured, m.width > 0, m.height > 0 {
                let scale = m.box.width * rect.width / CGFloat(m.width)
                ForEach(Array(m.stars.enumerated()), id: \.offset) { item in
                    let star = item.element
                    let fx = m.box.minX + (CGFloat(star.x) + 0.5) / CGFloat(m.width) * m.box.width
                    let fy = m.box.minY + (CGFloat(star.y) + 0.5) / CGFloat(m.height) * m.box.height
                    let r = max(4, CGFloat(star.hfr) * 2 * scale)
                    Circle()
                        .stroke(star.saturated ? Color.orange : Color.green, lineWidth: 1)
                        .frame(width: 2 * r, height: 2 * r)
                        .position(x: rect.minX + fx * rect.width, y: rect.minY + fy * rect.height)
                }
            }
        }
        .allowsHitTesting(true)
    }

    private func boxDrag(in rect: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                if dragStart == nil { dragStart = Self.fraction(value.startLocation, in: rect) }
                dragNow = Self.fraction(value.location, in: rect)
            }
            .onEnded { value in
                if let start = dragStart {
                    model.setBox(from: start, to: Self.fraction(value.location, in: rect))
                }
                dragStart = nil
                dragNow = nil
            }
    }

    /// Where an image of `size` sits when fitted into `space`, centred.
    static func fit(_ size: CGSize, in space: CGSize) -> CGRect {
        guard size.width > 0, size.height > 0, space.width > 0, space.height > 0 else { return .zero }
        let scale = min(space.width / size.width, space.height / size.height)
        let w = size.width * scale, h = size.height * scale
        return CGRect(x: (space.width - w) / 2, y: (space.height - h) / 2, width: w, height: h)
    }

    static func fraction(_ point: CGPoint, in rect: CGRect) -> CGPoint {
        guard rect.width > 0, rect.height > 0 else { return .zero }
        return CGPoint(x: min(1, max(0, (point.x - rect.minX) / rect.width)),
                       y: min(1, max(0, (point.y - rect.minY) / rect.height)))
    }

    static func box(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    static func place(_ box: CGRect, in rect: CGRect) -> CGRect {
        CGRect(x: rect.minX + box.minX * rect.width, y: rect.minY + box.minY * rect.height,
               width: box.width * rect.width, height: box.height * rect.height)
    }

    // MARK: Focus

    private var focusBar: some View {
        HStack(spacing: 6) {
            Text("Focus").font(.headline)
            focusButton("◀◀◀", -5, .leftArrow, .shift, "Nearer, large step (⇧←)")
            focusButton("◀◀", -2, .leftArrow, .option, "Nearer (⌥←)")
            focusButton("◀", -1, .leftArrow, [], "Nearer, one step (←)")
            focusButton("▶", 1, .rightArrow, [], "Farther, one step (→)")
            focusButton("▶▶", 2, .rightArrow, .option, "Farther (⌥→)")
            focusButton("▶▶▶", 5, .rightArrow, .shift, "Farther, large step (⇧→)")
            Spacer()
            Text("Position \(model.position)")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
            Button("Set to 0") { model.zeroPosition() }
                .controlSize(.small)
                .help("Calls where focus is now position 0 and clears the readings.")
        }
        .disabled(!session.isTethered || model.isBusy)
    }

    private func focusButton(_ title: String, _ steps: Int, _ key: KeyEquivalent, _ modifiers: EventModifiers, _ help: String) -> some View {
        Button(title) { model.move(steps) }
            .keyboardShortcut(key, modifiers: modifiers)
            .help(help + ". Needs an autofocus lens; with a manual lens, turn the ring and watch the number.")
    }

    // MARK: Reading

    private var readingSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Star size").font(.headline)
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                if let last = model.readings.last {
                    Text(String(format: "%.2f", last.hfr))
                        .font(.system(size: 40, weight: .semibold, design: .rounded).monospacedDigit())
                    VStack(alignment: .leading, spacing: 2) {
                        Text("pixels, half-flux radius")
                        Text("\(last.stars) star\(last.stars == 1 ? "" : "s") measured")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                } else {
                    Text("–").font(.system(size: 40, weight: .semibold, design: .rounded))
                    Text("Smaller is sharper.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if let best = model.bestReading {
                Text(String(format: "Smallest so far: %.2f, at position ", best.hfr) + "\(best.position)")
                    .font(.callout.monospacedDigit())
            }
            if let message = model.message {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.offerResweep && model.phase == .idle {
                Button("Sweep Again Here") {
                    model.source = .testShots
                    model.findBestFocus()
                }
                .disabled(!session.isTethered || model.isBusy)
            }
        }
    }

    // MARK: Graph

    private struct Point: Identifiable {
        let id: Int
        let x: Double
        let hfr: Double
    }

    private var points: [StarFocusTool.Point] {
        let recent = model.readings.suffix(200)
        return recent.map { r in
            StarFocusTool.Point(id: r.id, x: graphBy == .time ? Double(r.id) : Double(r.position), hfr: r.hfr)
        }
    }

    private var graphSection: some View {
        let shown = points
        let best: Double? = model.bestReading?.hfr
        let top: Double = max(2, (shown.map { $0.hfr }.max() ?? 2) * 1.15)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Picker("Graph by", selection: $graphBy) {
                    ForEach(GraphBy.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                Button("Clear") { model.clearReadings() }
                    .controlSize(.small)
                    .disabled(model.readings.isEmpty || model.isBusy)
            }
            Chart {
                ForEach(shown) { item in
                    if graphBy == .time {
                        LineMark(x: .value("Reading", item.x), y: .value("Star size", item.hfr))
                            .foregroundStyle(Color.accentColor)
                    }
                    PointMark(x: .value(graphBy.rawValue, item.x), y: .value("Star size", item.hfr))
                        .symbolSize(18)
                        .foregroundStyle(Color.accentColor)
                }
                if let best {
                    RuleMark(y: .value("Smallest", best))
                        .foregroundStyle(Color.green)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
                if graphBy == .position, let found = model.best {
                    RuleMark(x: .value("Best focus", found.position))
                        .foregroundStyle(Color.orange)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
            }
            .chartYScale(domain: 0.0...top)
            .chartXAxisLabel(graphBy.rawValue)
            .chartYAxisLabel("Star size, px")
            .frame(height: 200)
        }
    }

    // MARK: Test shots

    private var shotSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Test shots").font(.headline)
            Text("Full resolution, so faint stars count too and the number is steadier than in live view. Set the exposure on the camera, a few seconds at a high ISO is usually enough.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                if model.phase == .shooting {
                    Button("Stop") { model.stop() }
                    ProgressView().controlSize(.small)
                } else {
                    Button("Take Test Shot") {
                        model.source = .testShots
                        model.shoot()
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!session.isTethered || model.isBusy)
                }
                Toggle("Repeat", isOn: $model.repeatShots)
                    .help("Keeps taking test shots one after another until you press Stop, so you can turn the ring between them.")
            }
            if let crop = model.shotBox {
                Image(decorative: crop, scale: 1)
                    .resizable()
                    .interpolation(.none)
                    .aspectRatio(contentMode: .fit)
                    .frame(maxHeight: 160)
                    .background(Color.black)
                    .help("The box from the last test shot, at full size.")
            }
        }
    }

    // MARK: Sweep

    private var sweepSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Find best focus").font(.headline)
            Text("With an autofocus lens, the camera steps focus through a range centred on where it is now, takes a test shot at each step, and moves to where the stars were smallest. Focus roughly first, on a bright star in live view.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Stepper("Shots: \(model.sweepShots)", value: $model.sweepShots, in: StarFocusModel.sweepRange)
            Stepper("Steps between shots: \(model.stepSize)", value: $model.stepSize, in: StarFocusModel.stepRange)
            Stepper(String(format: "Settle after moving: %.1f s", model.settle), value: $model.settle, in: 0...5, step: 0.5)
            HStack(spacing: 10) {
                if case .sweeping(let shot, let total) = model.phase {
                    Button("Stop") { model.stop() }
                    ProgressView(value: Double(shot - 1), total: Double(max(1, total)))
                        .frame(width: 120)
                    Text("Shot \(shot) of \(total)").font(.caption.monospacedDigit())
                } else {
                    Button("Find Best Focus") {
                        model.source = .testShots
                        model.findBestFocus()
                    }
                    .disabled(!session.isTethered || model.isBusy)
                }
            }
        }
        .disabled(model.phase == .shooting)
    }

    // MARK: Notes

    private var notesSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Good to know").font(.headline)
            Text("The number compares focus from one reading to the next; it depends on the lens, exposure and seeing, so it isn't an absolute measure. Live view is only 720 × 480 and shows bright stars only. Test shots are measured from the JPEG when the camera saves one, which is much faster; very bright stars can clip there (orange circles) and are left out when enough others are measured. Wind and poor seeing make the number jump, so look at the trend, not one reading.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
