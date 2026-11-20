import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Pictures put into a message being written: copied (and, if large, scaled down) into the app's own folder, so
/// drafts, undo send and Send later keep them. Photos become JPEG; pictures with transparency stay PNG.
enum InlineImageStore {
    /// The longest edge a picture is sent at.
    static let maxPixels = 2000
    static let jpegQuality = 0.82

    static var folder: URL {
        let base = LaunchMode.current.inMemory
            ? FileManager.default.temporaryDirectory.appendingPathComponent("LoveLetterTests-\(ProcessInfo.processInfo.processIdentifier)")
            : (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory)
        return base.appendingPathComponent("Outgoing/Inline", isDirectory: true)
    }

    static func isImage(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) ?? false
    }

    static func store(fileAt url: URL) -> URL? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return store(source)
    }

    static func store(data: Data) -> URL? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return store(source)
    }

    private static func store(_ source: CGImageSource) -> URL? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: maxPixels]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let opaque = !usesTransparency(image)
        let type: UTType = opaque ? .jpeg : .png
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(UUID().uuidString.lowercased() + "." + (type.preferredFilenameExtension ?? "img"))
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, opaque ? [kCGImageDestinationLossyCompressionQuality: jpegQuality] as CFDictionary : nil)
        return CGImageDestinationFinalize(destination) ? url : nil
    }

    /// Whether any pixel is see-through (a screenshot has an alpha channel but nothing transparent: that's a photo
    /// for our purposes). Checked on a small copy.
    static func usesTransparency(_ image: CGImage) -> Bool {
        let alpha = image.alphaInfo
        if alpha == .none || alpha == .noneSkipFirst || alpha == .noneSkipLast { return false }
        let side = 64
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let context = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return true }
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        return stride(from: 3, to: pixels.count, by: 4).contains { pixels[$0] < 255 }
    }
}
