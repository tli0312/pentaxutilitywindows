import AppKit

enum ZoomMode {
    case fit     // whole photo on screen
    case actual  // 100%: one photo pixel per screen pixel
}

@MainActor
protocol CanvasKeyHandler: AnyObject {
    func canvas(_ canvas: ImageCanvasView, handleKey event: NSEvent) -> Bool
}

/// Holds the photo in its layer. Zooming and panning only move this view's frame,
/// so the GPU does the scaling and dragging a 36 MP photo stays smooth.
private final class ImageSurfaceView: NSView {
    var image: CGImage? {
        didSet { needsDisplay = true }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        guard let layer else { return }
        layer.contents = image
        layer.contentsGravity = .resize
        layer.minificationFilter = .trilinear
        layer.magnificationFilter = .linear
    }

    // Clicks go to the canvas underneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Black full-window view: the photo, a centred message when there is none,
/// and a small info bar (file name, position in the session, time).
final class ImageCanvasView: NSView {
    weak var keyHandler: CanvasKeyHandler?
    var onZoomChange: ((ZoomMode) -> Void)?

    private(set) var zoom: ZoomMode = .fit
    var hasImage: Bool { surface.image != nil }

    private let surface = ImageSurfaceView(frame: .zero)
    private let messageLabel = NSTextField(wrappingLabelWithString: "")
    private let infoBox = NSView()
    private let infoLabel = NSTextField(labelWithString: "")

    private var fullPixelSize = CGSize.zero
    /// In 100% mode, how far the photo's centre sits from the view's centre, in points.
    private var offset = CGPoint.zero
    private var lastDragPoint: NSPoint?
    private var magnifyTotal: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setUp()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func setUp() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        addSubview(surface)
        surface.isHidden = true

        messageLabel.translatesAutoresizingMaskIntoConstraints = false
        messageLabel.alignment = .center
        messageLabel.textColor = NSColor(white: 0.72, alpha: 1)
        messageLabel.font = .systemFont(ofSize: 20)
        messageLabel.isSelectable = false
        addSubview(messageLabel)

        infoBox.translatesAutoresizingMaskIntoConstraints = false
        infoBox.wantsLayer = true
        infoBox.layer?.backgroundColor = NSColor(white: 0, alpha: 0.62).cgColor
        infoBox.layer?.cornerRadius = 8
        infoBox.alphaValue = 0
        infoLabel.translatesAutoresizingMaskIntoConstraints = false
        infoLabel.textColor = .white
        infoLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        infoLabel.lineBreakMode = .byTruncatingMiddle
        infoLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        infoBox.addSubview(infoLabel)
        addSubview(infoBox)

        NSLayoutConstraint.activate([
            messageLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            messageLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            messageLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 640),
            messageLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24),

            infoLabel.leadingAnchor.constraint(equalTo: infoBox.leadingAnchor, constant: 12),
            infoLabel.trailingAnchor.constraint(equalTo: infoBox.trailingAnchor, constant: -12),
            infoLabel.topAnchor.constraint(equalTo: infoBox.topAnchor, constant: 6),
            infoLabel.bottomAnchor.constraint(equalTo: infoBox.bottomAnchor, constant: -6),
            infoBox.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            infoBox.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16),
            infoBox.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),
        ])
    }

    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    // MARK: - Content

    func setImage(_ image: CGImage?, fullPixelSize: CGSize) {
        surface.image = image
        self.fullPixelSize = image == nil ? .zero : fullPixelSize
        surface.isHidden = image == nil
        layoutSurface()
    }

    func setMessage(_ text: String?) {
        messageLabel.stringValue = text ?? ""
        messageLabel.isHidden = (text ?? "").isEmpty
    }

    func setInfo(_ text: String?) {
        infoLabel.stringValue = text ?? ""
        if text == nil { setInfoVisible(false, animated: false) }
    }

    func setInfoVisible(_ visible: Bool, animated: Bool) {
        let alpha: CGFloat = visible && !infoLabel.stringValue.isEmpty ? 1 : 0
        if animated {
            NSAnimationContext.beginGrouping()
            NSAnimationContext.current.duration = alpha > 0 ? 0.15 : 0.5
            infoBox.animator().alphaValue = alpha
            NSAnimationContext.endGrouping()
        } else {
            infoBox.alphaValue = alpha
        }
    }

    // MARK: - Zoom and pan

    func toggleZoom(at point: NSPoint?) {
        setZoom(zoom == .fit ? .actual : .fit, at: point)
    }

    func setZoom(_ mode: ZoomMode, at point: NSPoint? = nil) {
        guard mode != zoom else { return }
        if mode == .actual {
            let fit = fitRect()
            if let point, fit.width > 0, fit.height > 0, fit.contains(point) {
                // Keep the spot under the pointer where it is.
                let u = (point.x - fit.minX) / fit.width
                let v = (point.y - fit.minY) / fit.height
                let size = actualSize()
                offset = CGPoint(
                    x: point.x - u * size.width + size.width / 2 - bounds.midX,
                    y: point.y - v * size.height + size.height / 2 - bounds.midY
                )
            } else if point != nil {
                offset = .zero
            }
            // With no point (keyboard), keep the last offset so the same area of the
            // next photo can be compared.
        }
        zoom = mode
        layoutSurface()
        onZoomChange?(mode)
    }

    override func layout() {
        super.layout()
        layoutSurface()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        layoutSurface()
    }

    private var backingScale: CGFloat {
        window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    }

    private func fitRect() -> NSRect {
        guard fullPixelSize.width > 0, fullPixelSize.height > 0, bounds.width > 0, bounds.height > 0 else { return .zero }
        let scale = min(bounds.width / fullPixelSize.width, bounds.height / fullPixelSize.height)
        let width = fullPixelSize.width * scale
        let height = fullPixelSize.height * scale
        return NSRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2, width: width, height: height)
    }

    private func actualSize() -> NSSize {
        NSSize(width: fullPixelSize.width / backingScale, height: fullPixelSize.height / backingScale)
    }

    private func clampOffset() {
        let size = actualSize()
        let maxX = max(0, (size.width - bounds.width) / 2)
        let maxY = max(0, (size.height - bounds.height) / 2)
        offset.x = min(max(offset.x, -maxX), maxX)
        offset.y = min(max(offset.y, -maxY), maxY)
    }

    private func layoutSurface() {
        guard surface.image != nil else { return }
        switch zoom {
        case .fit:
            surface.frame = fitRect()
        case .actual:
            clampOffset()
            let size = actualSize()
            surface.frame = NSRect(
                x: (bounds.midX - size.width / 2 + offset.x).rounded(),
                y: (bounds.midY - size.height / 2 + offset.y).rounded(),
                width: size.width,
                height: size.height
            )
        }
    }

    // MARK: - Mouse and trackpad

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if event.clickCount == 2 {
            toggleZoom(at: convert(event.locationInWindow, from: nil))
            return
        }
        lastDragPoint = event.locationInWindow
    }

    override func mouseDragged(with event: NSEvent) {
        guard zoom == .actual, let last = lastDragPoint else { return }
        let point = event.locationInWindow
        offset.x += point.x - last.x
        offset.y += point.y - last.y
        lastDragPoint = point
        NSCursor.closedHand.set()
        layoutSurface()
    }

    override func mouseUp(with event: NSEvent) {
        lastDragPoint = nil
        NSCursor.arrow.set()
    }

    override func scrollWheel(with event: NSEvent) {
        guard zoom == .actual else {
            super.scrollWheel(with: event)
            return
        }
        let factor: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 12
        offset.x += event.scrollingDeltaX * factor
        offset.y -= event.scrollingDeltaY * factor
        layoutSurface()
    }

    override func magnify(with event: NSEvent) {
        if event.phase == .began { magnifyTotal = 0 }
        magnifyTotal += event.magnification
        if magnifyTotal > 0.2, zoom == .fit {
            setZoom(.actual, at: convert(event.locationInWindow, from: nil))
            magnifyTotal = 0
        } else if magnifyTotal < -0.2, zoom == .actual {
            setZoom(.fit)
            magnifyTotal = 0
        }
    }

    // MARK: - Keyboard

    override func keyDown(with event: NSEvent) {
        if keyHandler?.canvas(self, handleKey: event) == true { return }
        super.keyDown(with: event)
    }
}
