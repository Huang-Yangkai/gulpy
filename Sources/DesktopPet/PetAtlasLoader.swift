import Foundation
import AppKit
import SpriteKit

enum AtlasLoadError: Error {
    case directoryNotFound
    case noFrames
}

final class PetAtlasLoader {
    func loadAnimations(from directory: URL) throws -> [String: SKAction] {
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension.lowercased() == "png" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }

        guard !files.isEmpty else {
            throw AtlasLoadError.noFrames
        }

        var framesByState: [String: [SKTexture]] = [:]
        for file in files {
            let name = file.deletingPathExtension().lastPathComponent
            let state = name.split(separator: "_").first.map(String.init) ?? "idle"
            guard let image = NSImage(contentsOf: file) else { continue }
            let texture = SKTexture(image: image)
            framesByState[state, default: []].append(texture)
        }

        guard !framesByState.isEmpty else {
            throw AtlasLoadError.noFrames
        }

        var animations: [String: SKAction] = [:]
        for (state, textures) in framesByState {
            guard !textures.isEmpty else { continue }
            let action = SKAction.animate(with: textures, timePerFrame: 0.25)
            animations[state] = SKAction.repeatForever(action)
        }
        return animations
    }
}
