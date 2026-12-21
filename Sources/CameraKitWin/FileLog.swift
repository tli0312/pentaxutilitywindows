// The session log, as the Mac's CameraKit/FileLog.swift writes it, in
// %LOCALAPPDATA%\PentaxUtility\Logs on Windows.

import Foundation

public enum AppFolders {
    /// %LOCALAPPDATA%\PentaxUtility, or a folder in the temporary directory
    /// when that isn't set (tests).
    public static var local: URL {
        if let base = ProcessInfo.processInfo.environment["LOCALAPPDATA"], !base.isEmpty {
            return URL(fileURLWithPath: base, isDirectory: true).appendingPathComponent("PentaxUtility", isDirectory: true)
        }
        return FileManager.default.temporaryDirectory.appendingPathComponent("PentaxUtility", isDirectory: true)
    }

    public static var logs: URL { local.appendingPathComponent("Logs", isDirectory: true) }

    /// Side shots and the focus check go here, as ~/Library/Caches/PentaxUtility does on the Mac.
    public static var cache: URL { local.appendingPathComponent("Cache", isDirectory: true) }

    /// Settings and histories, as Application Support does on the Mac.
    public static var support: URL {
        if let base = ProcessInfo.processInfo.environment["APPDATA"], !base.isEmpty {
            return URL(fileURLWithPath: base, isDirectory: true).appendingPathComponent("PentaxUtility", isDirectory: true)
        }
        return local.appendingPathComponent("Support", isDirectory: true)
    }
}

public final class FileLog: @unchecked Sendable {
    public static var folder: URL { AppFolders.logs }

    public let url: URL
    private let queue = DispatchQueue(label: "PentaxUtility.log")
    private var handle: FileHandle?
    private let stamp: DateFormatter

    public init(prefix: String = "PentaxUtility") {
        let names = DateFormatter()
        names.locale = Locale(identifier: "en_US_POSIX")
        names.dateFormat = "yyyyMMdd-HHmmss"
        stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "HH:mm:ss.SSS"
        url = FileLog.folder.appendingPathComponent("\(prefix)-\(names.string(from: Date())).log")
        try? FileManager.default.createDirectory(at: FileLog.folder, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try? FileHandle(forWritingTo: url)
        FileLog.removeOldLogs()
    }

    public func write(_ line: String) {
        let text = "\(stamp.string(from: Date())) \(line)\n"
        queue.async { [weak self] in
            guard let data = text.data(using: .utf8) else { return }
            try? self?.handle?.write(contentsOf: data)
        }
    }

    public func flush() {
        queue.sync { try? handle?.synchronize() }
    }

    public func writeReport(_ text: String, prefix: String) -> URL? {
        let names = DateFormatter()
        names.locale = Locale(identifier: "en_US_POSIX")
        names.dateFormat = "yyyyMMdd-HHmmss"
        let reportURL = FileLog.folder.appendingPathComponent("\(prefix)-\(names.string(from: Date())).txt")
        do {
            try text.write(to: reportURL, atomically: true, encoding: .utf8)
            return reportURL
        } catch {
            write("Couldn't save report: \(error)")
            return nil
        }
    }

    /// Keeps the newest 30 files.
    private static func removeOldLogs() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let sorted = files.sorted {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return a > b
        }
        for old in sorted.dropFirst(30) { try? fm.removeItem(at: old) }
    }
}

public enum SystemInfo {
    public static var appName: String { "PentaxUtility" }

    /// Set by the app at start, from its own version.
    public static var appVersion: String = "dev"

    /// "Windows 11 (build 26100)". Foundation's own description names the
    /// wrong Windows for newer builds, so it is made from the build number.
    public static var windowsName: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let name = v.majorVersion >= 10 && v.patchVersion >= 22000 ? "Windows 11" : "Windows \(v.majorVersion)"
        return "\(name) (build \(v.patchVersion))"
    }

    public static var summary: String {
        let os = windowsName
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "x86_64"
        #endif
        return "\(appName) for Windows \(appVersion), \(os), \(arch)"
    }
}

extension URL {
    /// The path as Windows shows it, with backslashes ("C:\\Users\\…"),
    /// for logs and the window. Foundation's `path` uses forward slashes.
    public var displayPath: String {
        var p = path.replacingOccurrences(of: "/", with: "\\")
        // "\\C:\\…" from a URL's leading slash
        if p.count > 2, p.first == "\\", Array(p)[2] == ":" { p.removeFirst() }
        return p
    }
}
