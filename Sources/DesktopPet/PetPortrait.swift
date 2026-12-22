import ImageIO
import SwiftUI

/// A still picture of the pet as it is just now: its colour, and the face of its mood.
struct PetPortrait: View {
    let character: PetCharacter?
    let mood: PetState.Mood
    /// `nil` for the artwork's own colour.
    let colour: NSColor?
    @State private var cache = PortraitCache()

    var body: some View {
        if let character, let image = cache.picture(of: character, mood: mood, colour: colour) {
            Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFit()
                .accessibilityLabel("\(character.manifest.displayName)，\(mood.displayName)")
        } else {
            Image(systemName: "pawprint.fill").resizable().scaledToFit().foregroundStyle(.tertiary).padding(20)
        }
    }
}

/// Keeps the few small pictures a portrait is put together from, so that dragging a colour about
/// does not read the sheets again. They go when the panel does.
@MainActor
final class PortraitCache {
    private var body: CGImage?
    private var face: CGImage?
    private var source = ""
    private var made: CGImage?
    private var madeFor = ""

    func picture(of character: PetCharacter, mood: PetState.Mood, colour: NSColor?) -> CGImage? {
        let manifest = character.manifest
        let cell = manifest.frames(for: .resting(for: mood)).first ?? 0
        let wantedSource = "\(character.directoryURL.path)#\(cell)"
        if wantedSource != source {
            source = wantedSource
            madeFor = ""
            body = Self.cell(cell, of: character.spriteSheetURL, manifest: manifest)
            face = character.detailsSheetURL.flatMap { Self.cell(cell, of: $0, manifest: manifest) }
        }
        let wanted = "\(source)|\(colour?.hexString ?? "")"
        if wanted == madeFor { return made }
        madeFor = wanted
        made = body.flatMap { body in
            var painted = body
            if let colour, let base = manifest.tintBaseColor { painted = PetScene.recolor(body, baseHex: base, to: colour) ?? body }
            return Self.layered(painted, face, backed: true)
        }
        return made
    }

    /// One frame of a sheet, cut down to the pet and a little room about it. The sheet is only read
    /// at the size it takes for a small picture.
    private static func cell(_ index: Int, of url: URL, manifest: PetManifest) -> CGImage? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 1800]
        guard let file = CGImageSourceCreateWithURL(url as CFURL, nil),
              let sheet = CGImageSourceCreateThumbnailAtIndex(file, 0, options as CFDictionary) else { return nil }
        let width = CGFloat(sheet.width) / CGFloat(manifest.grid.columns), height = CGFloat(sheet.height) / CGFloat(manifest.grid.rows)
        var rect = CGRect(x: CGFloat(index % manifest.grid.columns) * width, y: CGFloat(index / manifest.grid.columns) * height,
                          width: width, height: height)
        if let body = manifest.body {
            // Room above for the marks some moods have over the head.
            let part = CGRect(x: body.x - 0.06, y: 1 - body.y - body.height - 0.2, width: body.width + 0.12, height: body.height + 0.24)
                .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            rect = CGRect(x: rect.minX + part.minX * width, y: rect.minY + part.minY * height, width: part.width * width, height: part.height * height)
        }
        // Drawn afresh, so that the whole sheet is not kept for the sake of a corner of it.
        return sheet.cropping(to: rect.integral).flatMap { layered($0, nil) }
    }

    private static func layered(_ below: CGImage, _ above: CGImage?, backed: Bool = false) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: below.width, height: below.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let all = CGRect(x: 0, y: 0, width: below.width, height: below.height)
        if backed {
            // The body is half clear, and on a dark panel would look dull: it gets some white behind it.
            context.saveGState()
            context.draw(below, in: all)
            context.setBlendMode(.sourceAtop)
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(all)
            context.restoreGState()
        }
        context.draw(below, in: all)
        if let above { context.draw(above, in: all) }
        return context.makeImage()
    }
}
