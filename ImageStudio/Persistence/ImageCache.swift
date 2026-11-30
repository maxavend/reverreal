import CoreGraphics
import Foundation

/// Display-sized bitmaps decoded from the library, kept between scrolls and relaunch-free
/// navigation. A published file never changes, so its URL and the requested size identify it.
final class ImageCache: @unchecked Sendable {
    static let shared = ImageCache()

    private final class Entry {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }

    private let cache = NSCache<NSString, Entry>()

    private init() {
        // A sixty-fourth of physical memory, between 64 and 384 MB. NSCache also
        // evicts on its own when macOS reports memory pressure.
        let megabytes = Int(ProcessInfo.processInfo.physicalMemory / (64 * 1024 * 1024))
        cache.totalCostLimit = min(384, max(64, megabytes)) * 1024 * 1024
    }

    private func key(_ url: URL, _ maxPixel: Int?) -> NSString {
        "\(url.path)#\(maxPixel ?? 0)" as NSString
    }

    func image(at url: URL, maxPixel: Int?) -> CGImage? {
        cache.object(forKey: key(url, maxPixel))?.image
    }

    func insert(_ image: CGImage, at url: URL, maxPixel: Int?) {
        cache.setObject(Entry(image), forKey: key(url, maxPixel), cost: image.bytesPerRow * image.height)
    }
}
