import Foundation

public enum FileNaming {
    /// Keeps a camera-supplied name only if it is a plain file name: printable
    /// ASCII, no path separators, not "." or "..", not hidden.
    public static func safeCameraName(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed.count <= 128, trimmed != ".", trimmed != "..",
              !trimmed.hasPrefix(".") else { return nil }
        for scalar in trimmed.unicodeScalars {
            guard scalar.value >= 0x20, scalar.value < 0x7F, scalar != "/", scalar != "\\", scalar != ":" else { return nil }
        }
        return trimmed
    }

    /// A name that doesn't exist yet in `folder`: IMGP1234.JPG, then IMGP1234-1.JPG, …
    public static func uniqueURL(in folder: URL, fileName: String, exists: (URL) -> Bool) -> URL {
        let first = folder.appendingPathComponent(fileName)
        guard exists(first) else { return first }
        let ext = (fileName as NSString).pathExtension
        let stem = (fileName as NSString).deletingPathExtension
        for n in 1..<10_000 {
            let candidate = folder.appendingPathComponent(ext.isEmpty ? "\(stem)-\(n)" : "\(stem)-\(n).\(ext)")
            if !exists(candidate) { return candidate }
        }
        return folder.appendingPathComponent("\(stem)-\(UUID().uuidString).\(ext)")
    }

    /// Fallback name when the camera gives none.
    public static func generatedName(extension ext: String, date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return "PentaxUtility-\(f.string(from: date)).\(ext)"
    }
}
