import CoreGraphics
import Foundation
import ToolKit

extension PhotoPixels {
    /// A smaller copy for showing on screen. Kept in the app, since it uses
    /// the viewer's decoder.
    static func preview(_ url: URL, maxPixelSize: Int = 1600) -> CGImage? {
        ImageDecoder.decode(url: url, maxPixelSize: maxPixelSize)?.image
    }
}
