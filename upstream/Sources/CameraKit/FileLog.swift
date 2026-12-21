import Foundation

/// Writes a timestamped session log to ~/Library/Logs/<app>, named after the
/// app it runs in (PentaxUtility, or another app on the engine such as PentaxAI).
public final class FileLog: @unchecked Sendable {
    public static let folder: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs", isDirectory: true)
        .appendingPathComponent(SystemInfo.appName, isDirectory: true)

    public let url: URL
    private let queue = DispatchQueue(label: "PentaxUtility.log")
    private var handle: FileHandle?
    private let stamp: DateFormatter

    public init() {
        let names = DateFormatter()
        names.locale = Locale(identifier: "en_US_POSIX")
        names.dateFormat = "yyyyMMdd-HHmmss"
        stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "HH:mm:ss.SSS"
        url = FileLog.folder.appendingPathComponent("\(SystemInfo.appName)-\(names.string(from: Date())).log")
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
    /// The running app's name from its bundle, such as "PentaxUtility" or
    /// "PentaxAI"; "PentaxUtility" when there is no app bundle (tests, swift run).
    public static var appName: String {
        let name = Bundle.main.infoDictionary?["CFBundleName"] as? String ?? ""
        let safe = name.filter { $0.isLetter || $0.isNumber || $0 == " " || $0 == "-" }
        return safe.isEmpty ? "PentaxUtility" : safe
    }

    public static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "dev"
        let build = info?["CFBundleVersion"] as? String ?? "0"
        return "\(short) (\(build))"
    }

    public static var macModel: String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        guard size > 0 else { return "unknown" }
        var buffer = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.model", &buffer, &size, nil, 0)
        return String(cString: buffer)
    }

    public static var summary: String {
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "x86_64"
        #endif
        return "\(appName) \(appVersion), macOS \(os), \(macModel), \(arch)"
    }
}
