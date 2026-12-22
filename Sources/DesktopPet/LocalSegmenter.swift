import Foundation
import Vision
import CoreImage
import CoreGraphics

enum SegmentationError: Error {
    case noSubject
    case cgImageCreationFailed
    case maskGenerationFailed
    case imageSaveFailed
}

protocol LocalSegmenting {
    func segmentPet(from imageURL: URL, outputDirectory: URL) async throws -> SegmentedPet
}

struct SegmentedPet {
    let originalURL: URL
    let maskURL: URL
    let cutoutURL: URL
}

final class LocalSegmenter: LocalSegmenting {
    private var context: CIContext { .photoWork }

    func segmentPet(from imageURL: URL, outputDirectory: URL) async throws -> SegmentedPet {
        guard let source = CGImageSourceCreateWithURL(imageURL as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw SegmentationError.cgImageCreationFailed
        }

        try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try handler.perform([request])

        guard let result = request.results?.first as? VNInstanceMaskObservation,
              !result.allInstances.isEmpty else {
            throw SegmentationError.maskGenerationFailed
        }

        let maskPixelBuffer = try result.generateScaledMaskForImage(
            forInstances: result.allInstances,
            from: handler
        )

        let ciMask = CIImage(cvPixelBuffer: maskPixelBuffer)
        let ciImage = CIImage(cgImage: cgImage)

        let transparentBackground = CIImage(color: .clear).cropped(to: ciImage.extent)
        let masked = ciImage.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputMaskImageKey: ciMask,
            kCIInputBackgroundImageKey: transparentBackground
        ])

        let outputURL = outputDirectory.appendingPathComponent("cutout.png")
        let colorSpace = cgImage.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        try context.writePNGRepresentation(of: masked, to: outputURL, format: .RGBA8, colorSpace: colorSpace)

        let maskPNGURL = outputDirectory.appendingPathComponent("mask.png")
        try context.writePNGRepresentation(of: ciMask, to: maskPNGURL, format: .RGBA8, colorSpace: colorSpace)

        return SegmentedPet(originalURL: imageURL, maskURL: maskPNGURL, cutoutURL: outputURL)
    }
}
