import AppKit
import Foundation

/// A folder for one series of shots, inside the save folder, so the series
/// stays together and apart from your other photos.
enum SeriesFolder {
    static func make(in base: URL, tool: String, date: Date = Date()) -> URL? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let folder = base.appendingPathComponent(tool, isDirectory: true)
            .appendingPathComponent(formatter.string(from: date), isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder
        } catch {
            return nil
        }
    }

    /// Moves a downloaded file into the folder, keeping its name unless that
    /// name is taken.
    static func move(_ url: URL, into folder: URL) -> URL? {
        let fm = FileManager.default
        let name = (url.lastPathComponent as NSString).deletingPathExtension
        let ext = url.pathExtension
        var target = folder.appendingPathComponent(url.lastPathComponent)
        var n = 2
        while fm.fileExists(atPath: target.path) {
            target = folder.appendingPathComponent("\(name)-\(n)" + (ext.isEmpty ? "" : ".\(ext)"))
            n += 1
        }
        do {
            try fm.moveItem(at: url, to: target)
            return target
        } catch {
            return nil
        }
    }

    @MainActor static func reveal(_ urls: [URL]) {
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }
}
