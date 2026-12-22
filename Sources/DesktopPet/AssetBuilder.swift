import Foundation
import CoreImage
import CoreGraphics

enum AssetBuilderError: Error {
    case sourceImageNotFound
    case atlasCreationFailed
}

struct BuiltAtlas {
    let directory: URL
    let frameNames: [String]
    let states: [String]
}

final class AssetBuilder {
    private var context: CIContext { .photoWork }
    private let size = CGSize(width: 120, height: 120)

    func buildAtlas(from sourceImage: URL, outputDirectory: URL) throws -> BuiltAtlas {
        guard let source = CGImageSourceCreateWithURL(sourceImage as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw AssetBuilderError.sourceImageNotFound
        }

        try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

        let base = CIImage(cgImage: cgImage)
        let colorSpace = cgImage.colorSpace ?? CGColorSpaceCreateDeviceRGB()

        var frameNames: [String] = []

        func writeFrame(named name: String, transform: (CIImage) -> CIImage) throws {
            let transformed = transform(base)
            let scale = min(size.width / transformed.extent.width, size.height / transformed.extent.height)
            let scaled = transformed.applyingFilter("CILanczosScaleTransform", parameters: [
                "inputScale": scale,
                "inputAspectRatio": 1.0
            ])
            let cropRect = CGRect(
                x: (scaled.extent.width - size.width) / 2,
                y: (scaled.extent.height - size.height) / 2,
                width: size.width,
                height: size.height
            )
            let cropped = scaled.cropped(to: cropRect)
            let outputURL = outputDirectory.appendingPathComponent("\(name).png")
            try context.writePNGRepresentation(of: cropped, to: outputURL, format: .RGBA8, colorSpace: colorSpace)
            frameNames.append(name)
        }

        try writeFrame(named: "idle_1") { $0 }
        try writeFrame(named: "idle_2") { image in
            image.applyingFilter("CIBumpDistortion", parameters: [
                "inputCenter": CIVector(x: image.extent.midX, y: image.extent.midY),
                "inputRadius": 40,
                "inputScale": 0.05
            ])
        }
        try writeFrame(named: "blink_1") { $0.applyingFilter("CIGaussianBlur", parameters: ["inputRadius": 1]) }
        try writeFrame(named: "walk_1") { $0 }
        try writeFrame(named: "walk_2") { image in
            image.applyingFilter("CIPerspectiveTransform", parameters: [
                "inputTopLeft": CIVector(x: 0, y: image.extent.height),
                "inputTopRight": CIVector(x: image.extent.width * 0.9, y: image.extent.height),
                "inputBottomLeft": CIVector(x: image.extent.width * 0.1, y: 0),
                "inputBottomRight": CIVector(x: image.extent.width, y: 0)
            ])
        }

        let states = Array(Set(frameNames.map { String($0.split(separator: "_").first ?? "idle") })).sorted()
        return BuiltAtlas(directory: outputDirectory, frameNames: frameNames, states: states)
    }
}

extension CIContext {
    /// The one context the work on a photo is done with (cutting the pet out, the cartoon look, the
    /// sprite sheet). Made the first time a photo is turned into a pet rather than at launch: each
    /// context sets up a Metal pipeline of its own, and most launches never need one.
    static let photoWork = CIContext()
}
