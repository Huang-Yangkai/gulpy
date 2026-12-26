import AppKit
import ImageIO
import SpriteKit
import UniformTypeIdentifiers

/// For development only (`--record`): saves what the pet's window shows, frame by frame, with the
/// time and where the window is, so that how it moves can be filmed without a picture of the screen.
@MainActor
enum FrameRecorder {
    private static var timer: Timer?
    private static let queue = DispatchQueue(label: "FrameRecorder")

    static func start(pet: PetWindowController, into folder: URL, seconds: TimeInterval) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let log = folder.appendingPathComponent("frames.txt")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let handle = try? FileHandle(forWritingTo: log)
        let started = CACurrentMediaTime()
        var number = 0
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { timer in
            MainActor.assumeIsolated {
                let now = CACurrentMediaTime() - started
                guard now < seconds else {
                    timer.invalidate()
                    queue.async { try? handle?.close() }
                    return
                }
                guard let texture = pet.spriteView.texture(from: pet.scene) else { return }
                let frame = pet.window.frame
                let name = String(format: "f%05d.png", number)
                number += 1
                let line = String(format: "%@ %.4f %.1f %.1f %.1f %.1f\n", name, now, frame.minX, frame.minY, frame.width, frame.height)
                // The texture is a snapshot, so it comes out the same whenever it is turned into an image.
                // That is left to the queue: `cgImage()` takes some 90 ms however large the texture, as
                // SpriteKit sets up a new Core Image context for each, and on the main thread it held the
                // timer back to 10 frames a second. The files therefore keep arriving for a while after
                // the recording is over.
                queue.async {
                    let image = texture.cgImage()
                    let url = folder.appendingPathComponent(name) as CFURL
                    if let destination = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil) {
                        CGImageDestinationAddImage(destination, image, nil)
                        CGImageDestinationFinalize(destination)
                    }
                    handle?.write(line.data(using: .utf8)!)
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        Self.timer = timer
    }
}
