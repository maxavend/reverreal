import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum ImageFiles {
    static func image(at url: URL, maxPixel: Int? = nil) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { throw StudioError.invalidImage }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = properties?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties?[kCGImagePropertyPixelHeight] as? Int ?? 0
        guard width > 0, height > 0, width <= 50_000, height <= 50_000 else { throw StudioError.invalidImage }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(maxPixel ?? max(width, height), max(width, height)),
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw StudioError.invalidImage
        }
        return image
    }

    static func encode(_ image: CGImage, format: UTType = .png) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, format.identifier as CFString, 1, nil)
        else { throw StudioError.invalidImage }
        let options = [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary
        CGImageDestinationAddImage(destination, image, format == .jpeg ? options : nil)
        guard CGImageDestinationFinalize(destination) else { throw StudioError.invalidImage }
        return data as Data
    }

    /// Eight-bit sRGB pixels. The helper reads and writes untagged PNG files, so wide-gamut
    /// photos are converted before they reach it and results keep their colors.
    static func standardRGB(_ image: CGImage) throws -> CGImage {
        if image.colorSpace?.name == CGColorSpace.sRGB, image.bitsPerComponent == 8 { return image }
        return try redrawn(image, width: image.width, height: image.height)
    }

    /// Resamples to exact pixel dimensions, in sRGB.
    static func resized(_ image: CGImage, width: Int, height: Int) throws -> CGImage {
        if width == image.width, height == image.height { return try standardRGB(image) }
        return try redrawn(image, width: width, height: height)
    }

    private static func redrawn(_ image: CGImage, width: Int, height: Int) throws -> CGImage {
        let opaque = [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        let alpha = opaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast
        guard width > 0, height > 0, let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: colorSpace, bitmapInfo: alpha.rawValue)
        else { throw StudioError.invalidImage }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let result = context.makeImage() else { throw StudioError.invalidImage }
        return result
    }

    static func fitted(_ image: CGImage, width: Int, height: Int) throws -> CGImage {
        guard width != image.width || height != image.height else { return image }
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw StudioError.invalidImage }
        let scale = max(Double(width) / Double(image.width), Double(height) / Double(image.height))
        let scaledWidth = Double(image.width) * scale
        let scaledHeight = Double(image.height) * scale
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: (Double(width) - scaledWidth) / 2, y: (Double(height) - scaledHeight) / 2,
                                       width: scaledWidth, height: scaledHeight))
        guard let fitted = context.makeImage() else { throw StudioError.invalidImage }
        return fitted
    }
}
