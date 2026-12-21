import AppKit
import ImageKit

/// The viewer window: shows the newest photo in the save folder as soon as it
/// has finished copying. It owns the window, the folder monitor and the
/// window's menu, and decides which photo is on screen. (This was Tether
/// Viewer's AppController; the viewer is now a window of PentaxUtility.)
@MainActor
final class ViewerWindowController: NSObject, NSWindowDelegate, NSMenuDelegate, NSMenuItemValidation, CanvasKeyHandler {
    private enum ShowReason { case initial, newShot, navigate, refresh }

    private let settings = ViewerSettings()
    private var folderURL: URL
    private var window: NSWindow!
    private var canvas: ImageCanvasView!
    private let loader = ImageLoader()

    private var monitor: FolderMonitor?
    private var monitorToken = UUID()
    private var activity: NSObjectProtocol?

    private var session = Session()
    private var folderStatus: FolderStatus = .scanning
    private var currentKey: String?
    private var currentURL: URL?
    private var lastIndex = 0
    private var displayed: LoadedImage?
    private var loadError: String?
    private var loadToken = UUID()
    private var waitingForNext: Bool
    private var pendingScreenMove: (screen: NSScreen, fullScreen: Bool)?
    private var infoGeneration = 0
    private var lastMaxPixel = 0
    private var hasBeenShown = false

    private let displayMenu = NSMenu(title: "Show on Display")
    private let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .medium
        return formatter
    }()

    init(folder: URL) {
        self.folderURL = folder
        self.waitingForNext = ViewerSettings().startMode == .waitForNext
        super.init()
    }

    // MARK: - Opening and closing

    /// Shows the window, creating it the first time.
    func showWindow() {
        if window == nil {
            createWindow()
            NotificationCenter.default.addObserver(
                self, selector: #selector(screensChanged),
                name: NSApplication.didChangeScreenParametersNotification, object: nil
            )
        }
        if monitor == nil {
            updateActivity()
            startMonitoring()
        }
        let firstShow = !hasBeenShown
        if firstShow {
            hasBeenShown = true
            moveWindow(to: initialScreen())
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        if firstShow, settings.startInFullScreen, !isFullScreen {
            DispatchQueue.main.async { self.window.toggleFullScreen(nil) }
        }
    }

    /// Shows a different folder, after the save folder changed.
    func setFolder(_ folder: URL) {
        guard folder.standardizedFileURL.path != folderURL.standardizedFileURL.path else { return }
        folderURL = folder
        waitingForNext = false
        if monitor != nil { startMonitoring() }
    }

    /// Stops watching the folder. The window stays as it is.
    func stop() {
        monitor?.stop()
        monitor = nil
        monitorToken = UUID()
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }

    func windowWillClose(_ notification: Notification) {
        stop()
    }

    /// Keeps macOS from pausing the app (App Nap) while the viewer is open but
    /// hidden behind other windows, so a new photo is ready the moment you look;
    /// optionally keeps the display on.
    private func updateActivity() {
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        var activityOptions: ProcessInfo.ActivityOptions = [.userInitiatedAllowingIdleSystemSleep]
        if settings.keepDisplayAwake { activityOptions.insert(.idleDisplaySleepDisabled) }
        activity = ProcessInfo.processInfo.beginActivity(options: activityOptions, reason: "Watching for new photos")
    }

    // MARK: - Window

    private func createWindow() {
        let rect = NSRect(x: 0, y: 0, width: 1200, height: 800)
        window = NSWindow(
            contentRect: rect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Viewer"
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.fullScreenPrimary]
        window.backgroundColor = .black
        window.minSize = NSSize(width: 480, height: 320)
        window.delegate = self

        canvas = ImageCanvasView(frame: rect)
        canvas.keyHandler = self
        canvas.onZoomChange = { [weak self] mode in self?.zoomChanged(to: mode) }
        canvas.menu = buildContextMenu()
        window.contentView = canvas
        window.makeFirstResponder(canvas)
    }

    private var isFullScreen: Bool { window.styleMask.contains(.fullScreen) }

    private func initialScreen() -> NSScreen {
        let screens = NSScreen.screens
        if let id = settings.displayID, let match = screens.first(where: { $0.displayID == id }) { return match }
        if let name = settings.displayName, let match = screens.first(where: { $0.localizedName == name }) { return match }
        return NSScreen.main ?? screens.first!
    }

    private func moveWindow(to screen: NSScreen) {
        let visible = screen.visibleFrame
        let size = NSSize(width: (visible.width * 0.75).rounded(), height: (visible.height * 0.75).rounded())
        let origin = NSPoint(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2)
        window.setFrame(NSRect(origin: origin, size: size), display: true)
    }

    /// Puts the viewer on `screen`, full screen or not. A full-screen window has to
    /// leave full screen before it can move, so that case finishes in windowDidExitFullScreen.
    private func show(on screen: NSScreen, fullScreen: Bool) {
        let sameScreen = window.screen?.displayID == screen.displayID
        if isFullScreen {
            if sameScreen {
                if !fullScreen { window.toggleFullScreen(nil) }
            } else {
                pendingScreenMove = (screen, fullScreen)
                window.toggleFullScreen(nil)
            }
            return
        }
        if !sameScreen { moveWindow(to: screen) }
        if fullScreen { window.toggleFullScreen(nil) }
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        NSCursor.setHiddenUntilMouseMoves(true)
        reloadIfScreenSizeChanged()
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        if let move = pendingScreenMove {
            pendingScreenMove = nil
            DispatchQueue.main.async { self.show(on: move.screen, fullScreen: move.fullScreen) }
        }
    }

    func windowDidChangeScreen(_ notification: Notification) {
        if let screen = window.screen {
            settings.displayID = screen.displayID
            settings.displayName = screen.localizedName
        }
        reloadIfScreenSizeChanged()
    }

    @objc private func screensChanged() {
        rebuildDisplayMenu()
        reloadIfScreenSizeChanged()
    }

    // MARK: - Folder

    private func startMonitoring() {
        monitor?.stop()
        session = Session()
        currentKey = nil
        currentURL = nil
        displayed = nil
        loadError = nil
        folderStatus = .scanning
        canvas.setImage(nil, fullPixelSize: .zero)

        let usualFolder = (NSHomeDirectory() as NSString).appendingPathComponent("Pictures/Temp")
        if folderURL.standardizedFileURL.path == (usualFolder as NSString).standardizingPath {
            // The usual save folder: create it if this Mac doesn't have it yet.
            try? FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        }

        let token = UUID()
        monitorToken = token
        let monitor = FolderMonitor(folder: folderURL)
        monitor.onUpdate = { [weak self] update in
            guard let self, self.monitorToken == token else { return }
            self.apply(update)
        }
        self.monitor = monitor
        refreshChrome()
        monitor.start()
    }

    private func apply(_ update: FolderUpdate) {
        session = update.session
        folderStatus = update.status

        if update.isInitialScan {
            if !waitingForNext, !session.isEmpty {
                show(shotAt: session.count - 1, reason: .initial)
            } else {
                refreshChrome()
            }
            return
        }

        // A new photo: jump to it, or end the wait for the next one.
        let newIndexes = update.newShotKeys.compactMap { session.index(ofKey: $0) }
        if let newest = newIndexes.max(), settings.followNewShots || currentKey == nil {
            waitingForNext = false
            show(shotAt: newest, reason: .newShot)
            return
        }

        if let key = currentKey {
            if let index = session.index(ofKey: key) {
                let file = session.shots[index].displayFile(preferring: settings.pairPreference)
                let rewritten = file.map { update.finishedPaths.contains($0.standardizedFileURL.path) } ?? false
                if file?.path != currentURL?.path || rewritten {
                    // The other half of a RAW+JPEG pair arrived, or the file was rewritten.
                    show(shotAt: index, reason: .refresh)
                } else {
                    lastIndex = index
                    refreshChrome()
                }
            } else if !session.isEmpty {
                // The photo on screen was deleted or moved away: show its neighbour.
                show(shotAt: min(lastIndex, session.count - 1), reason: .navigate)
            } else {
                clearPhoto()
            }
        } else {
            refreshChrome()
        }
    }

    private func clearPhoto() {
        currentKey = nil
        currentURL = nil
        displayed = nil
        loadError = nil
        loadToken = UUID()
        canvas.setImage(nil, fullPixelSize: .zero)
        refreshChrome()
    }

    // MARK: - Showing a photo

    private var currentIndex: Int? { currentKey.flatMap { session.index(ofKey: $0) } }

    private func show(shotAt index: Int, reason: ShowReason) {
        guard session.shots.indices.contains(index) else { return }
        let shot = session.shots[index]
        guard let url = shot.displayFile(preferring: settings.pairPreference) else { return }
        currentKey = shot.key
        currentURL = url
        lastIndex = index
        loadError = nil
        loadCurrent()
        refreshChrome(flashInfo: reason != .refresh)
        prefetchNeighbours(of: index)
        if isFullScreen, reason != .refresh { NSCursor.setHiddenUntilMouseMoves(true) }
    }

    /// Loads the photo on screen. The previous photo stays visible until the new one
    /// is decoded, so there is no flash of black between shots.
    private func loadCurrent(attempt: Int = 0) {
        guard let url = currentURL else { return }
        let token = UUID()
        loadToken = token
        let wantsFull = canvas.zoom == .actual
        loader.load(url, maxPixelSize: displayMaxPixel()) { [weak self] result in
            guard let self, self.loadToken == token else { return }
            guard let result else {
                self.handleLoadFailure(url: url, attempt: attempt)
                return
            }
            self.display(result)
            if wantsFull, !result.isFullResolution { self.loadFullResolution() }
        }
    }

    private func loadFullResolution() {
        guard let url = currentURL else { return }
        let token = loadToken
        loader.load(url, maxPixelSize: nil) { [weak self] result in
            guard let self, self.loadToken == token, let result, self.currentURL?.path == url.path else { return }
            self.display(result)
        }
    }

    private func display(_ result: LoadedImage) {
        displayed = result
        loadError = nil
        canvas.setImage(result.image, fullPixelSize: result.fullPixelSize)
        refreshChrome()
    }

    private func handleLoadFailure(url: URL, attempt: Int) {
        let modified = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        let isRecent = modified.map { Date().timeIntervalSince($0) < 10 } ?? false
        if isRecent, attempt < 3 {
            // A file that has only just settled can still be finishing; try again shortly.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
                guard let self, self.currentURL?.path == url.path else { return }
                self.loadCurrent(attempt: attempt + 1)
            }
            return
        }
        displayed = nil
        canvas.setImage(nil, fullPixelSize: .zero)
        loadError = "Can't open \(url.lastPathComponent).\nmacOS couldn't decode this file."
        refreshChrome()
    }

    private func prefetchNeighbours(of index: Int) {
        let maxPixel = displayMaxPixel()
        for neighbour in [index - 1, index + 1] where session.shots.indices.contains(neighbour) {
            if let url = session.shots[neighbour].displayFile(preferring: settings.pairPreference) {
                loader.prefetch(url, maxPixelSize: maxPixel)
            }
        }
    }

    private func zoomChanged(to mode: ZoomMode) {
        if mode == .actual, let displayed, !displayed.isFullResolution {
            loadFullResolution()
        }
        refreshChrome()
    }

    /// Photos are decoded at the screen's pixel size; 100% zoom loads the full image.
    private func displayMaxPixel() -> Int {
        let screen = window.screen ?? NSScreen.main
        let scale = screen?.backingScaleFactor ?? 2
        let size = screen?.frame.size ?? NSSize(width: 1920, height: 1080)
        return min(8192, Int(max(size.width, size.height) * scale))
    }

    private func reloadIfScreenSizeChanged() {
        let maxPixel = displayMaxPixel()
        guard maxPixel != lastMaxPixel else { return }
        lastMaxPixel = maxPixel
        if currentURL != nil { loadCurrent() }
    }

    // MARK: - Info bar, title and messages

    private func refreshChrome(flashInfo: Bool = false) {
        let folderText = (folderURL.path as NSString).abbreviatingWithTildeInPath
        if let index = currentIndex {
            let shot = session.shots[index]
            let name = shot.displayName(preferring: settings.pairPreference)
            window.title = "\(name) — \(index + 1) of \(session.count)"
            var info = "\(name)     \(index + 1) of \(session.count)     \(timeFormatter.string(from: shot.arrival))"
            if canvas.zoom == .actual { info += "     100%" }
            if index < session.count - 1 { info += "     Older photo · End shows the newest" }
            canvas.setInfo(info)
            canvas.setMessage(loadError)
        } else {
            window.title = "Viewer — \(folderText)"
            canvas.setInfo(nil)
            canvas.setMessage(placeholder(folderText))
        }
        updateInfoVisibility(flash: flashInfo)
    }

    private func placeholder(_ folder: String) -> String {
        switch folderStatus {
        case .scanning:
            return "Looking for photos in\n\(folder)"
        case .missing:
            return "Folder not found:\n\(folder)\n\nChoose the save folder with File > Choose Save Folder (⌘O)."
        case .unreadable:
            return "Can't read the folder\n\(folder)\n\nChoose another save folder with File > Choose Save Folder (⌘O)."
        case .ok:
            if session.isEmpty {
                return "No photos in \(folder) yet.\n\nEach new photo appears here as soon as it has finished copying."
            }
            let earlier = session.count == 1 ? "1 earlier photo is" : "\(session.count) earlier photos are"
            return "Waiting for the next photo in\n\(folder)\n\n\(earlier) in this folder. Press ← to look back."
        }
    }

    private func updateInfoVisibility(flash: Bool) {
        if settings.pinInfo {
            canvas.setInfoVisible(true, animated: false)
            return
        }
        guard flash else { return }
        infoGeneration += 1
        let generation = infoGeneration
        canvas.setInfoVisible(true, animated: false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self, self.infoGeneration == generation, !self.settings.pinInfo else { return }
            self.canvas.setInfoVisible(false, animated: true)
        }
    }

    // MARK: - Keyboard

    func canvas(_ canvas: ImageCanvasView, handleKey event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        switch event.keyCode {
        case 123: goPrevious(nil)            // ←
        case 124: goNext(nil)                // →
        case 115: goFirst(nil)               // Home
        case 119: goNewest(nil)              // End
        case 53: escapePressed()             // Esc
        case 49: canvas.toggleZoom(at: nil)  // Space
        default:
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "z": canvas.toggleZoom(at: nil)
            case "f": window.toggleFullScreen(nil)
            case "i": toggleInfo(nil)
            case "l": goNewest(nil)
            default: return false
            }
        }
        return true
    }

    private func escapePressed() {
        if isFullScreen {
            window.toggleFullScreen(nil)
        } else if canvas.zoom == .actual {
            canvas.setZoom(.fit)
        }
    }

    // MARK: - Menu actions

    @objc func goPrevious(_ sender: Any?) {
        guard !session.isEmpty else { return }
        let index = currentIndex ?? session.count // while waiting, ← shows the newest existing photo
        if index > 0 { waitingForNext = false; show(shotAt: index - 1, reason: .navigate) }
    }

    @objc func goNext(_ sender: Any?) {
        guard let index = currentIndex, index + 1 < session.count else { return }
        show(shotAt: index + 1, reason: .navigate)
    }

    @objc func goFirst(_ sender: Any?) {
        guard !session.isEmpty else { return }
        waitingForNext = false
        show(shotAt: 0, reason: .navigate)
    }

    @objc func goNewest(_ sender: Any?) {
        guard !session.isEmpty else { return }
        waitingForNext = false
        show(shotAt: session.count - 1, reason: .navigate)
    }

    @objc func zoomActual(_ sender: Any?) { canvas.setZoom(.actual) }
    @objc func zoomFit(_ sender: Any?) { canvas.setZoom(.fit) }

    @objc func toggleInfo(_ sender: Any?) {
        settings.pinInfo.toggle()
        canvas.setInfoVisible(settings.pinInfo, animated: !settings.pinInfo)
    }

    @objc func toggleFollow(_ sender: Any?) { settings.followNewShots.toggle() }
    @objc func toggleStartFullScreen(_ sender: Any?) { settings.startInFullScreen.toggle() }

    @objc func toggleKeepAwake(_ sender: Any?) {
        settings.keepDisplayAwake.toggle()
        updateActivity()
    }

    @objc func setStartNewest(_ sender: Any?) { settings.startMode = .newest }
    @objc func setStartWait(_ sender: Any?) { settings.startMode = .waitForNext }

    @objc func preferJPEG(_ sender: Any?) { setPairPreference(.jpeg) }
    @objc func preferRAW(_ sender: Any?) { setPairPreference(.raw) }

    private func setPairPreference(_ preference: PairPreference) {
        settings.pairPreference = preference
        if let index = currentIndex { show(shotAt: index, reason: .refresh) }
    }

    /// The viewer shows the app's save folder, so choosing a folder here
    /// changes where photos are saved too.
    @objc func chooseFolder(_ sender: Any?) {
        CameraSession.shared.chooseFolder()
    }

    @objc func showFolderInFinder(_ sender: Any?) {
        NSWorkspace.shared.open(folderURL)
    }

    @objc func showPhotoInFinder(_ sender: Any?) {
        guard let url = currentURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc func chooseDisplay(_ sender: NSMenuItem) {
        let screens = NSScreen.screens
        guard screens.indices.contains(sender.tag) else { return }
        let screen = screens[sender.tag]
        settings.displayID = screen.displayID
        settings.displayName = screen.localizedName
        show(on: screen, fullScreen: isFullScreen)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(toggleFollow(_:)): menuItem.state = settings.followNewShots ? .on : .off
        case #selector(toggleStartFullScreen(_:)): menuItem.state = settings.startInFullScreen ? .on : .off
        case #selector(toggleKeepAwake(_:)): menuItem.state = settings.keepDisplayAwake ? .on : .off
        case #selector(toggleInfo(_:)): menuItem.state = settings.pinInfo ? .on : .off
        case #selector(setStartNewest(_:)): menuItem.state = settings.startMode == .newest ? .on : .off
        case #selector(setStartWait(_:)): menuItem.state = settings.startMode == .waitForNext ? .on : .off
        case #selector(preferJPEG(_:)): menuItem.state = settings.pairPreference == .jpeg ? .on : .off
        case #selector(preferRAW(_:)): menuItem.state = settings.pairPreference == .raw ? .on : .off
        case #selector(zoomActual(_:)): menuItem.state = canvas.zoom == .actual ? .on : .off; return currentURL != nil
        case #selector(zoomFit(_:)): menuItem.state = canvas.zoom == .fit ? .on : .off; return currentURL != nil
        case #selector(showPhotoInFinder(_:)): return currentURL != nil
        case #selector(goPrevious(_:)): return !session.isEmpty && (currentIndex ?? session.count) > 0
        case #selector(goNext(_:)): return (currentIndex.map { $0 + 1 < session.count }) ?? false
        case #selector(goFirst(_:)), #selector(goNewest(_:)): return !session.isEmpty
        case #selector(chooseDisplay(_:)):
            let screens = NSScreen.screens
            let isCurrent = screens.indices.contains(menuItem.tag) && screens[menuItem.tag].displayID == window.screen?.displayID
            menuItem.state = isCurrent ? .on : .off
        default: break
        }
        return true
    }

    // MARK: - Menus

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === displayMenu { rebuildDisplayMenu() }
    }

    private func rebuildDisplayMenu() {
        displayMenu.removeAllItems()
        for (i, screen) in NSScreen.screens.enumerated() {
            let item = NSMenuItem(
                title: "\(i + 1). \(screen.localizedName)",
                action: #selector(chooseDisplay(_:)),
                keyEquivalent: ""
            )
            item.tag = i
            item.target = self
            displayMenu.addItem(item)
        }
    }

    /// The viewer's choices, on its window's right-click menu. The main menu
    /// belongs to the main window, so these items have no shortcuts; the
    /// viewer's own keys (arrows, Home, End, Space, Z, F, I, L, Esc) still work.
    private func buildContextMenu() -> NSMenu {
        let menu = NSMenu(title: "Viewer")

        menu.addItem(item("Previous Photo", #selector(goPrevious(_:))))
        menu.addItem(item("Next Photo", #selector(goNext(_:))))
        menu.addItem(item("First Photo", #selector(goFirst(_:))))
        menu.addItem(item("Newest Photo", #selector(goNewest(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Actual Size (100%)", #selector(zoomActual(_:))))
        menu.addItem(item("Fit to Window", #selector(zoomFit(_:))))
        menu.addItem(item("Always Show Info Bar", #selector(toggleInfo(_:))))
        menu.addItem(withTitle: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "")
        let displayItem = NSMenuItem(title: "Show on Display", action: nil, keyEquivalent: "")
        displayMenu.delegate = self
        displayItem.submenu = displayMenu
        menu.addItem(displayItem)
        rebuildDisplayMenu()
        menu.addItem(.separator())
        menu.addItem(item("Choose Save Folder…", #selector(chooseFolder(_:))))
        menu.addItem(item("Show Folder in Finder", #selector(showFolderInFinder(_:))))
        menu.addItem(item("Show Photo in Finder", #selector(showPhotoInFinder(_:))))
        menu.addItem(.separator())

        let opts = NSMenu(title: "Options")
        opts.addItem(item("Jump to Each New Photo", #selector(toggleFollow(_:))))
        opts.addItem(item("Open in Full Screen", #selector(toggleStartFullScreen(_:))))
        opts.addItem(item("Keep Display Awake", #selector(toggleKeepAwake(_:))))
        opts.addItem(.separator())
        opts.addItem(NSMenuItem.sectionHeader(title: "On Opening"))
        opts.addItem(item("Show the Newest Photo", #selector(setStartNewest(_:))))
        opts.addItem(item("Wait for the Next Photo", #selector(setStartWait(_:))))
        opts.addItem(.separator())
        opts.addItem(NSMenuItem.sectionHeader(title: "RAW+JPEG Pairs"))
        opts.addItem(item("Show the JPEG (faster)", #selector(preferJPEG(_:))))
        opts.addItem(item("Show the RAW", #selector(preferRAW(_:))))
        let optsItem = NSMenuItem(title: "Options", action: nil, keyEquivalent: "")
        optsItem.submenu = opts
        menu.addItem(optsItem)

        return menu
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }
}
