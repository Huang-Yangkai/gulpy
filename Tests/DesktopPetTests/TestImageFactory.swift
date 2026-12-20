import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

enum TestImageFactory {
    static func makePNG(
        width: Int = 100,
        height: Int = 100,
        color: CGColor = CGColor(red: 1, green: 0, blue: 0, alpha: 1),
        filename: String = "\(UUID().uuidString).png"
    ) throws -> URL {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw TestFactoryError.contextCreationFailed
        }

        context.setFillColor(color)
        context.fill(CGRect(origin: .zero, size: CGSize(width: width, height: height)))

        guard let image = context.makeImage() else {
            throw TestFactoryError.imageCreationFailed
        }

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw TestFactoryError.destinationCreationFailed
        }

        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw TestFactoryError.destinationFinalizationFailed
        }

        return url
    }

    enum TestFactoryError: Error {
        case contextCreationFailed
        case imageCreationFailed
        case destinationCreationFailed
        case destinationFinalizationFailed
    }
}
