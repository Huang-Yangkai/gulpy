import AppKit
import ImageIO
import Metal
import UniformTypeIdentifiers

// Not part of what the app does for the user: for working on the glass on a screen that cannot be
// looked at, as while it is locked, `--glass-photo out.png` draws the pet into a picture instead.

extension PetWindowController {
    /// The pet as it is this moment, drawn into a picture instead of the window: the test pattern,
    /// the glass over it, and the scene over that, two pixels to a point.
    func writeGlassPhoto(to url: URL) {
        guard let glass, let pattern = backdrop as? PatternBackdropSource, let backdrop = pattern.picture else {
            print("glass photo: the pet is not drawn as glass over the test pattern")
            return
        }
        // The pet as it sits still and calm, so that pictures taken one after another can be compared.
        scene.setState(.idle)
        scene.settleBody()
        guard let pose = scene.glassPose() else { return }
        let scale: CGFloat = 2
        let points = hostView.bounds.size
        let width = Int(points.width * scale), height = Int(points.height * scale)
        let onScreen = ScreenGeometry.rect(of: window)
        // The part of the picture that lies behind the window.
        let crop = CGRect(x: (onScreen.minX - backdrop.rect.minX) * scale, y: (onScreen.minY - backdrop.rect.minY) * scale,
                          width: onScreen.width * scale, height: onScreen.height * scale)
        let patternLayer = pattern.image.flatMap { $0.cropping(to: crop) }

        // The glass, drawn into a texture of its own.
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        guard let target = glass.device.makeTexture(descriptor: descriptor),
              let commands = glass.device.makeCommandQueue()?.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        glass.draw(into: commands, target: pass, size: points, pose: pose, look: glassLook, backdrop: backdrop, window: onScreen)
        commands.commit()
        commands.waitUntilCompleted()
        let glassLayer = Self.image(from: target, width: width, height: height)

        // The scene is the sprite view's own, so it is the view that is asked to draw it.
        var sceneLayer: CGImage?
        if let texture = spriteView.texture(from: scene) {
            let image = texture.cgImage()
            let full = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                 space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            full?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            sceneLayer = full?.makeImage()
        }

        // Put together: the pattern the picture was taken of, the glass, then the scene. Every
        // layer's first row is the top of the window, as it is of the context they go into.
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        for layer in [patternLayer, glassLayer, sceneLayer] {
            if let layer { context.draw(layer, in: CGRect(x: 0, y: 0, width: width, height: height)) }
        }
        guard let picture = context.makeImage(),
              Self.write(picture, to: url) else { return }
        print("glass photo: \(width)x\(height) written to \(url.path)")
        // The layers on their own too, next to it, for seeing where something comes from.
        let stem = url.deletingPathExtension(), suffix = url.pathExtension
        for (name, layer) in [("glass", glassLayer), ("scene", sceneLayer), ("pattern", patternLayer)] {
            if let layer { _ = Self.write(layer, to: stem.appendingPathExtension("\(name).\(suffix)")) }
        }
    }

    private static func write(_ image: CGImage, to url: URL) -> Bool {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination)
    }

    /// The pixels a texture holds, as an image whose first row is the top.
    private static func image(from texture: MTLTexture, width: Int, height: Int) -> CGImage? {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        // Metal's rows run from the top, and the first byte of each pixel is blue.
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
