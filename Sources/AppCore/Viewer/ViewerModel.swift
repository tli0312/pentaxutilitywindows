// The viewer window's state, ported from the Mac's
// Viewer/ViewerWindowController.swift: which photo shows, following new
// shots, RAW+JPEG pairs and the info line. The WinUI window draws the photo,
// zooms and goes full screen; this side says which file to show and makes a
// picture it can draw for RAW files.

import CameraKitWin
import Foundation
import ImageKit
import ImagingBridge
import ToolKit

@CoreActor
public final class ViewerModel: CorePart {
    public let partName = "viewer"

    enum StartMode: String { case newest, waitForNext }
    enum ShowReason { case initial, newShot, refresh, navigate }

    private weak var session: Session?
    private var monitor: FolderMonitor?
    private var monitorToken = UUID()
    private var shots = ImageKit.Session()
    private var folderStatus: FolderStatus = .scanning
    private var folderURL: URL
    private var currentKey: String?
    private var currentURL: URL?
    private var lastIndex = 0
    private var waitingForNext = false
    private var loadError: String?
    private var open = false
    private var image: ImageMessage?
    private var loadToken = UUID()
    private var wantsFull = false
    private var maxPixel = 3840

    private let d = Defaults.standard
    var startMode: StartMode {
        get { StartMode(rawValue: d.string(forKey: "viewer.startMode") ?? "") ?? .newest }
        set { d.set(newValue.rawValue, forKey: "viewer.startMode") }
    }
    var pairPreference: PairPreference {
        get { PairPreference(rawValue: d.string(forKey: "viewer.pairPreference") ?? "") ?? .jpeg }
        set { d.set(newValue.rawValue, forKey: "viewer.pairPreference") }
    }
    var startInFullScreen: Bool {
        get { d.bool(forKey: "viewer.startInFullScreen") }
        set { d.set(newValue, forKey: "viewer.startInFullScreen") }
    }
    var followNewShots: Bool {
        get { (d.object(forKey: "viewer.followNewShots") as? NSNumber)?.boolValue ?? true }
        set { d.set(newValue, forKey: "viewer.followNewShots") }
    }
    var pinInfo: Bool {
        get { d.bool(forKey: "viewer.pinInfo") }
        set { d.set(newValue, forKey: "viewer.pinInfo") }
    }
    var keepDisplayAwake: Bool {
        get { (d.object(forKey: "viewer.keepDisplayAwake") as? NSNumber)?.boolValue ?? true }
        set { d.set(newValue, forKey: "viewer.keepDisplayAwake") }
    }

    init(session: Session) {
        self.session = session
        folderURL = session.settings.folderURL
    }

    // MARK: Opening and the folder

    func openViewer() {
        open = true
        waitingForNext = startMode == .waitForNext
        startMonitoring()
    }

    func closeViewer() {
        open = false
        monitor?.stop()
        monitor = nil
        publish()
    }

    /// The save folder changed in the app's settings.
    func saveFolderChanged() {
        guard let session else { return }
        let folder = session.settings.folderURL
        guard folder.standardizedFileURL.path != folderURL.standardizedFileURL.path else { return }
        folderURL = folder
        if open { startMonitoring() }
    }

    private func startMonitoring() {
        monitor?.stop()
        shots = ImageKit.Session()
        currentKey = nil
        currentURL = nil
        image = nil
        loadError = nil
        folderStatus = .scanning
        if folderURL.standardizedFileURL.path == URL(fileURLWithPath: AppSettings.defaultFolder()).standardizedFileURL.path {
            // The usual save folder: create it if this PC doesn't have it yet.
            try? FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        }
        let token = UUID()
        monitorToken = token
        let monitor = FolderMonitor(folder: folderURL)
        monitor.onUpdate = { update in
            Task { @CoreActor in
                guard let viewer = ToolModels.viewer, viewer.monitorToken == token else { return }
                viewer.apply(update)
            }
        }
        self.monitor = monitor
        publish()
        monitor.start()
    }

    private func apply(_ update: FolderUpdate) {
        shots = update.session
        folderStatus = update.status
        if update.isInitialScan {
            if !waitingForNext, !shots.isEmpty {
                show(shotAt: shots.count - 1, reason: .initial)
            } else {
                publish()
            }
            return
        }
        let newIndexes = update.newShotKeys.compactMap { shots.index(ofKey: $0) }
        if let newest = newIndexes.max(), followNewShots || currentKey == nil {
            waitingForNext = false
            show(shotAt: newest, reason: .newShot)
            return
        }
        if let key = currentKey {
            if let index = shots.index(ofKey: key) {
                let file = shots.shots[index].displayFile(preferring: pairPreference)
                let rewritten = file.map { update.finishedPaths.contains($0.standardizedFileURL.path) } ?? false
                if file?.path != currentURL?.path || rewritten {
                    show(shotAt: index, reason: .refresh)
                } else {
                    lastIndex = index
                    publish()
                }
            } else if !shots.isEmpty {
                show(shotAt: min(lastIndex, shots.count - 1), reason: .navigate)
            } else {
                clearPhoto()
            }
        } else {
            publish()
        }
    }

    private func clearPhoto() {
        currentKey = nil
        currentURL = nil
        image = nil
        loadError = nil
        loadToken = UUID()
        publish()
    }

    // MARK: Showing a photo

    private var currentIndex: Int? { currentKey.flatMap { shots.index(ofKey: $0) } }
    private var flashInfo = false

    private func show(shotAt index: Int, reason: ShowReason) {
        guard shots.shots.indices.contains(index) else { return }
        let shot = shots.shots[index]
        guard let url = shot.displayFile(preferring: pairPreference) else { return }
        currentKey = shot.key
        currentURL = url
        lastIndex = index
        loadError = nil
        flashInfo = reason != .refresh
        loadCurrent()
        publish()
        flashInfo = false
    }

    struct ImageMessage: Encodable {
        let key: String
        let path: String
        /// Quarter turns clockwise the window applies when drawing.
        let rotation: Int
        let mirror: Bool
        let width: Int
        let height: Int
        let fullWidth: Int
        let fullHeight: Int
        let isFull: Bool
        let isRaw: Bool
    }

    private func loadCurrent(attempt: Int = 0, full: Bool? = nil) {
        guard let url = currentURL, let key = currentKey else { return }
        let token = UUID()
        loadToken = token
        let wantFull = full ?? wantsFull
        let maxPixel = self.maxPixel
        Task { @CoreActor in
            let result = await Task.detached(priority: .userInitiated) { () -> ImageMessage? in
                ViewerImages.load(url, key: key, maxPixel: maxPixel, full: wantFull)
            }.value
            guard self.loadToken == token else { return }
            guard let result else {
                self.handleLoadFailure(url: url, attempt: attempt)
                return
            }
            self.image = result
            self.loadError = nil
            self.publish()
            if wantFull, !result.isFull { self.loadCurrent(full: true) }
        }
    }

    private func handleLoadFailure(url: URL, attempt: Int) {
        let modified = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        let isRecent = modified.map { Date().timeIntervalSince($0) < 10 } ?? false
        if isRecent, attempt < 3 {
            Task { @CoreActor in
                try? await Task.sleep(nanoseconds: 700_000_000)
                guard self.currentURL?.path == url.path else { return }
                self.loadCurrent(attempt: attempt + 1)
            }
            return
        }
        image = nil
        loadError = "Can't open \(url.lastPathComponent).\nWindows couldn't decode this file."
        publish()
    }

    // MARK: Moving between photos

    func goPrevious() {
        guard let index = currentIndex ?? (shots.isEmpty ? nil : shots.count) else { return }
        if index > 0 { waitingForNext = false; show(shotAt: index - 1, reason: .navigate) }
    }

    func goNext() {
        guard let index = currentIndex else { return }
        if index < shots.count - 1 { show(shotAt: index + 1, reason: .navigate) }
    }

    func goFirst() {
        guard !shots.isEmpty else { return }
        waitingForNext = false
        show(shotAt: 0, reason: .navigate)
    }

    func goNewest() {
        guard !shots.isEmpty else { return }
        waitingForNext = false
        show(shotAt: shots.count - 1, reason: .navigate)
    }

    func setPairPreference(_ preference: PairPreference) {
        pairPreference = preference
        if let index = currentIndex { show(shotAt: index, reason: .refresh) } else { publish() }
    }

    // MARK: Bridge

    struct State: Encodable {
        let open: Bool
        let folder: String
        let status: String
        let count: Int
        let index: Int?
        let name: String?
        let arrival: Date?
        let isOlder: Bool
        let placeholder: String?
        let message: String?
        let image: ImageMessage?
        let flashInfo: Bool
        let startMode: String
        let pairPreference: String
        let startInFullScreen: Bool
        let followNewShots: Bool
        let pinInfo: Bool
        let keepDisplayAwake: Bool
        let currentPath: String?
    }

    private func placeholder() -> String {
        let folder = folderURL.displayPath
        switch folderStatus {
        case .scanning:
            return "Looking for photos in\n\(folder)"
        case .missing:
            return "Folder not found:\n\(folder)\n\nChoose the save folder with File > Choose Save Folder (Ctrl+O)."
        case .unreadable:
            return "Can't read the folder\n\(folder)\n\nChoose another save folder with File > Choose Save Folder (Ctrl+O)."
        case .ok:
            if shots.isEmpty {
                return "No photos in \(folder) yet.\n\nEach new photo appears here as soon as it has finished copying."
            }
            let earlier = shots.count == 1 ? "1 earlier photo is" : "\(shots.count) earlier photos are"
            return "Waiting for the next photo in\n\(folder)\n\n\(earlier) in this folder. Press ← to look back."
        }
    }

    public func handle(_ action: String, _ args: Args) {
        switch action {
        case "open": openViewer()
        case "close": closeViewer()
        case "previous": goPrevious()
        case "next": goNext()
        case "first": goFirst()
        case "newest": goNewest()
        case "setMaxPixel": if let v = args.int("value"), v > 0 { maxPixel = min(8192, v) }
        case "setZoomActual":
            wantsFull = args.bool("value") ?? false
            if wantsFull, let image, !image.isFull { loadCurrent(full: true) }
            publish()
        case "setStartMode": if let v = args.string("value"), let m = StartMode(rawValue: v) { startMode = m; publish() }
        case "setPairPreference": if let v = args.string("value"), let p = PairPreference(rawValue: v) { setPairPreference(p) }
        case "setStartInFullScreen": startInFullScreen = args.bool("value") ?? false; publish()
        case "setFollowNewShots": followNewShots = args.bool("value") ?? true; publish()
        case "setPinInfo": pinInfo = args.bool("value") ?? false; publish()
        case "setKeepDisplayAwake": keepDisplayAwake = args.bool("value") ?? true; publish()
        case "reload": loadCurrent()
        default: break
        }
    }

    public func publish() {
        let index = currentIndex
        let shot = index.map { shots.shots[$0] }
        EventSink.shared.send("state", part: partName, value: State(
            open: open, folder: folderURL.displayPath, status: folderStatus.rawValue, count: shots.count, index: index,
            name: shot?.displayName(preferring: pairPreference), arrival: shot?.arrival,
            isOlder: index.map { $0 < shots.count - 1 } ?? false,
            placeholder: index == nil ? placeholder() : nil, message: loadError,
            image: image?.key == currentKey ? image : nil, flashInfo: flashInfo,
            startMode: startMode.rawValue, pairPreference: pairPreference.rawValue,
            startInFullScreen: startInFullScreen, followNewShots: followNewShots, pinInfo: pinInfo,
            keepDisplayAwake: keepDisplayAwake, currentPath: currentURL?.path))
    }
}

/// Makes something the window can draw for each photo. JPEG, PNG and TIFF
/// files are drawn as they are (Windows decodes them), turned by their EXIF
/// orientation. A RAW file shows its embedded camera preview when that is big
/// enough, and LibRaw's full development at 100%.
enum ViewerImages {
    static var folder: URL { Preview.folder.appendingPathComponent("Viewer", isDirectory: true) }

    static func load(_ url: URL, key: String, maxPixel: Int, full: Bool) -> ViewerModel.ImageMessage? {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped), data.count > 0 else { return nil }
        let bytes = [UInt8](data)
        if !ImageFormats.isRaw(url) {
            var w: Int32 = 0, h: Int32 = 0
            var width = 0, height = 0
            if ib_image_size(bytes, bytes.count, &w, &h) != 0 { width = Int(w); height = Int(h) }
            let exif = ExifReader.read(bytes)
            if width == 0, let pw = exif?.pixelWidth, let ph = exif?.pixelHeight { width = pw; height = ph }
            let (rotation, mirror) = turn(exifOrientation: exif?.orientation ?? 1)
            let fw = rotation % 2 == 1 ? height : width, fh = rotation % 2 == 1 ? width : height
            return .init(key: key, path: url.path, rotation: rotation, mirror: mirror, width: fw, height: fh,
                         fullWidth: fw, fullHeight: fh, isFull: true, isRaw: false)
        }
        var fullW: Int32 = 0, fullH: Int32 = 0
        _ = ib_raw_size(bytes, bytes.count, &fullW, &fullH)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if !full {
            var length = 0
            var flip: Int32 = 0
            if let thumb = ib_raw_thumbnail(bytes, bytes.count, &length, &flip), length > 0 {
                defer { ib_free(thumb) }
                let jpeg = [UInt8](UnsafeBufferPointer(start: thumb, count: length))
                var w: Int32 = 0, h: Int32 = 0
                if ib_image_size(jpeg, jpeg.count, &w, &h) != 0, max(Int(w), Int(h)) >= min(maxPixel, 1600) {
                    let target = folder.appendingPathComponent(name(for: url, suffix: "preview", ext: "jpg"))
                    if (try? Data(jpeg).write(to: target, options: .atomic)) != nil {
                        let rotation = flip == 6 ? 1 : flip == 3 ? 2 : flip == 5 ? 3 : 0
                        let dw = rotation % 2 == 1 ? Int(h) : Int(w), dh = rotation % 2 == 1 ? Int(w) : Int(h)
                        return .init(key: key, path: target.path, rotation: rotation, mirror: false, width: dw, height: dh,
                                     fullWidth: Int(fullW), fullHeight: Int(fullH), isFull: false, isRaw: true)
                    }
                }
            }
        }
        // The RAW developed by LibRaw (already upright), full size or half size.
        guard let image = PhotoPixels.renderRaw(bytes, rendering: .camera, halfSize: !full),
              let pixels = PhotoPixels.render(image) else { return nil }
        let shown = full ? pixels : (PhotoPixels.scaled(pixels, maxPixelSize: maxPixel) ?? pixels)
        guard let jpeg = Preview.encode(shown, quality: full ? 95 : 90) else { return nil }
        let target = folder.appendingPathComponent(name(for: url, suffix: full ? "full" : "developed", ext: "jpg"))
        guard (try? jpeg.write(to: target, options: .atomic)) != nil else { return nil }
        return .init(key: key, path: target.path, rotation: 0, mirror: false, width: shown.width, height: shown.height,
                     fullWidth: image.width, fullHeight: image.height, isFull: full, isRaw: true)
    }

    /// EXIF orientation as quarter turns clockwise and a mirror before them.
    static func turn(exifOrientation o: Int) -> (Int, Bool) {
        switch o {
        case 2: return (0, true)
        case 3: return (2, false)
        case 4: return (2, true)
        case 5: return (1, true)
        case 6: return (1, false)
        case 7: return (3, true)
        case 8: return (3, false)
        default: return (0, false)
        }
    }

    static func name(for url: URL, suffix: String, ext: String) -> String {
        var hash: UInt64 = 1469598103934665603
        for b in url.path.utf8 { hash = (hash ^ UInt64(b)) &* 1099511628211 }
        return String(format: "%016llx-%@.%@", hash, suffix, ext)
    }
}
