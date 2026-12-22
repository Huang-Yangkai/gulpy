import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum CharacterPackError: Error {
    case frameUnreadable(String)
    case sheetCreationFailed
    case sheetWriteFailed
    case manifestWriteFailed
}

/// Turns the frame files `AssetBuilder` writes into a character pack the pet engine can load:
/// one 4×2 sprite sheet plus a `pet.json` that maps the engine's states onto its cells.
enum CharacterPackComposer {
    static let columns = 4
    static let rows = 2

    /// Frame name for each cell, rows going left to right and top to bottom:
    /// idle, breathing, blink, joy · walk left ×2, walk right ×2, dozing.
    static let frameGrid = [
        ["idle_1", "idle_2", "blink_1", "idle_1"],
        ["walk_1", "walk_2", "walk_1", "blink_1"],
    ]

    static let stateFrames: [String: [Int]] = [
        PetVisualState.idle.rawValue: [0, 1],
        PetVisualState.talking.rawValue: [2, 0],
        PetVisualState.happy.rawValue: [3, 0, 3],
        PetVisualState.walkLeft.rawValue: [4, 5],
        PetVisualState.walkRight.rawValue: [6, 7],
        PetVisualState.confused.rawValue: [2, 0],
        PetVisualState.sleepy.rawValue: [7],
        // hungry and bored are left out on purpose: the engine then falls back to the idle cells.
    ]

    /// Writes `pet.json` and `spritesheet.png` into `directory` and returns the manifest.
    /// `framesIn` is the folder `AssetBuilder.buildAtlas` wrote to.
    static func writePack(id: String, name: String, framesIn atlasDirectory: URL, to directory: URL) throws -> PetManifest {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let frames: [CGImage] = try frameGrid.joined().map { frameName in
            let url = atlasDirectory.appendingPathComponent("\(frameName).png")
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                throw CharacterPackError.frameUnreadable(frameName)
            }
            return image
        }
        let cellWidth = frames.map(\.width).max() ?? 0
        let cellHeight = frames.map(\.height).max() ?? 0

        guard cellWidth > 0, cellHeight > 0,
              let context = CGContext(
                data: nil,
                width: cellWidth * columns,
                height: cellHeight * rows,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            throw CharacterPackError.sheetCreationFailed
        }
        for (index, frame) in frames.enumerated() {
            let column = index % columns
            let topRow = index / columns
            // Core Graphics has its origin at the bottom left, so the first grid row goes on top.
            let cellX = column * cellWidth
            let cellY = (rows - 1 - topRow) * cellHeight
            context.draw(
                frame,
                in: CGRect(
                    x: cellX + (cellWidth - frame.width) / 2,
                    y: cellY + (cellHeight - frame.height) / 2,
                    width: frame.width,
                    height: frame.height
                )
            )
        }
        guard let sheet = context.makeImage() else { throw CharacterPackError.sheetCreationFailed }

        let sheetURL = directory.appendingPathComponent("spritesheet.png")
        guard let destination = CGImageDestinationCreateWithURL(
            sheetURL as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw CharacterPackError.sheetWriteFailed
        }
        CGImageDestinationAddImage(destination, sheet, nil)
        guard CGImageDestinationFinalize(destination) else { throw CharacterPackError.sheetWriteFailed }

        let manifest = PetManifest(
            id: id,
            displayName: name,
            pixelArt: false,
            spriteSheet: "spritesheet.png",
            grid: PetGrid(columns: columns, rows: rows),
            stateFrames: stateFrames,
            frameDuration: 0.24,
            walkFrameDuration: 0.30,
            hitPadding: nil,
            hitArea: nil,
            eyeTracking: nil,
            detailsSheet: nil,
            tintBaseColor: nil,
            glassSheet: nil,
            lensSheet: nil,
            body: nil
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try encoder.encode(manifest).write(
                to: directory.appendingPathComponent("pet.json"),
                options: .atomic
            )
        } catch {
            throw CharacterPackError.manifestWriteFailed
        }
        return manifest
    }
}
