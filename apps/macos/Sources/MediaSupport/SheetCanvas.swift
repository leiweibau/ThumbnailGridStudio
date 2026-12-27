import AppKit

public struct SheetCanvas {
    public static let previewLimit: CGFloat = 1600
    public static let maxPixels: CGFloat = 32_000_000
    public static let maxSide: CGFloat = 16_384

    public static func accepts(_ size: CGSize) -> Bool {
        let w = ceil(size.width), h = ceil(size.height)
        return w > 0 && h > 0 && w <= maxSide && h <= maxSide && w * h <= maxPixels
    }

    private let context: CGContext

    // A pixel-sized bitmap instead of lockFocus(), which allocates a Retina surface.
    public init(size: CGSize, scale: CGFloat = 1) throws {
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        guard Self.accepts(target),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let bitmap = CGContext(data: nil, width: max(1, Int(target.width.rounded())),
                                     height: max(1, Int(target.height.rounded())), bitsPerComponent: 8,
                                     bytesPerRow: 0, space: space,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw CocoaError(.fileWriteOutOfSpace) }
        context = bitmap
        bitmap.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: false)
    }

    public func finish() throws -> NSImage {
        NSGraphicsContext.restoreGraphicsState()
        guard let image = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        return NSImage(cgImage: image, size: .zero)
    }

    public static func preview(_ image: NSImage) throws -> NSImage {
        let scale = previewLimit / max(image.size.width, image.size.height)
        guard scale < 1 else { return image }
        let canvas = try SheetCanvas(size: image.size, scale: scale)
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(in: CGRect(origin: .zero, size: image.size))
        return try canvas.finish()
    }
}
