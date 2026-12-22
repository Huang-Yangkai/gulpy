import AppKit
import Metal
import MetalKit
import simd

/// A picture of the screen behind the pet.
struct BackdropPicture {
    let texture: MTLTexture
    /// The part of the screen it shows, in global coordinates (points, y down).
    let rect: CGRect
    /// Kept alive for as long as the texture is drawn from.
    let owner: AnyObject?

    init(texture: MTLTexture, rect: CGRect, owner: AnyObject? = nil) {
        self.texture = texture
        self.rect = rect
        self.owner = owner
    }
}

/// Where the body is this frame: what the glass needs to know from the scene.
public struct GlassPose {
    /// The soft body's grid, a row at a time from the bottom: x, y where each node is drawn and
    /// z, w where it rests, all in frame units.
    public var grid: [SIMD4<Float>]
    /// The cell of the lens sheet that goes with the body's present frame.
    public var cell: Int
    /// Frame coordinates (0…1 from the frame's bottom-left) to scene points.
    public var origin: CGPoint
    public var xAxis: CGVector
    public var yAxis: CGVector
    /// The body inside the frame, in frame units (y up).
    public var body: CGRect

    public init(grid: [SIMD4<Float>], cell: Int, origin: CGPoint, xAxis: CGVector, yAxis: CGVector, body: CGRect) {
        self.grid = grid
        self.cell = cell
        self.origin = origin
        self.xAxis = xAxis
        self.yAxis = yAxis
        self.body = body
    }
}

/// Everything the shader is told for one frame; see `GlassShader`.
struct GlassUniforms {
    var spriteOrigin = SIMD2<Float>.zero
    var spriteAxisX = SIMD2<Float>.zero
    var spriteAxisY = SIMD2<Float>.zero
    var halfScene = SIMD2<Float>.zero
    var backdropOrigin = SIMD2<Float>.zero
    var backdropStep = SIMD2<Float>.zero
    var frameRect = SIMD4<Float>.zero
    var tint = SIMD4<Float>.zero
    var body = SIMD4<Float>.zero
    var lighting = SIMD4<Float>.zero
    var optics = SIMD4<Float>.zero
    var field = SIMD4<Float>.zero
}

/// Draws the pet's body as glass over whatever is behind the window.
///
/// This is done here rather than in the scene because a picture of the screen changes every frame,
/// and handing SpriteKit a new texture each time costs far too much. Metal takes the picture as it
/// comes from the capture, without a copy.
@MainActor
public final class GlassRenderer {
    /// How strong the glass is. Its colour is the pet's own. Values are 0…1 unless said.
    public struct Look: Equatable {
        /// How strongly light is bent: 1 is as drawn, 0 shows the desktop as it is.
        public var strength: Float = 1
        /// How much of its colour the glass gives to the light passing through.
        public var tintAmount: Float = 0.55
        /// How much of its own colour shows whatever is behind it: 0 is clear glass, seen by the
        /// light passing through alone.
        public var wash: Float = 0
        /// How much it lights up by itself where it is dark behind it. Over white this changes nothing.
        public var glow: Float = 0.42
        /// The same glass with less or more colour to it: 0 is nearly clear, 0.5 as it is, 1 as full
        /// as it gets, with only a little of what is behind it to be seen.
        func withColour(_ depth: Float) -> Look {
            var look = self
            let times = 2 * min(max(depth, 0), 1), more = max(times - 1, 0)
            look.tintAmount = min(tintAmount * (0.35 + 0.65 * times), 1)
            look.wash = min(wash * times + 0.2 * more * (1 - wash), 0.85)
            look.glow = glow * times
            return look
        }

        /// How solid the pet is; follows the opacity setting.
        var opacity: Float = 1
        /// The glass's colour; follows the body colour.
        var tint = SIMD3<Float>(0.486, 0.902, 0.733)
    }

    static var isSupported: Bool { MTLCreateSystemDefaultDevice() != nil }

    let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let pipelineState: MTLRenderPipelineState
    /// The passes of the window server's glass, by what they draw.
    private let serverPipelines: [WindowServerGlassView.Pass: MTLRenderPipelineState]
    private let indices: MTLBuffer
    private let nodeCount: Int
    private let indexCount: Int
    private let artworkSampler: MTLSamplerState
    private let screenSampler: MTLSamplerState
    private let blank: MTLTexture
    private var lens: MTLTexture?
    private var lensSource: URL?
    private var lensKept: CGFloat = 1
    private var lensGrid = PetGrid(columns: 1, rows: 1)

    /// `columns` by `rows` is the soft body's grid (see `JellyField`), whose nodes are drawn as triangles.
    init?(columns: Int, rows: Int) {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: GlassShader.source, options: nil),
              let vertex = library.makeFunction(name: "glassVertex"),
              let fragment = library.makeFunction(name: "glassFragment") else { return nil }
        func pipeline(_ fragment: MTLFunction?, blended: Bool) -> MTLRenderPipelineState? {
            guard let fragment else { return nil }
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = vertex
            descriptor.fragmentFunction = fragment
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            if blended {
                // The window is transparent, so the glass is blended over what is behind it, premultiplied.
                let attachment = descriptor.colorAttachments[0]!
                attachment.isBlendingEnabled = true
                attachment.rgbBlendOperation = .add
                attachment.sourceRGBBlendFactor = .one
                attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
                attachment.sourceAlphaBlendFactor = .one
                attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
            return try? device.makeRenderPipelineState(descriptor: descriptor)
        }
        guard let pipelineState = pipeline(fragment, blended: true) else { return nil }
        // A displacement map is numbers rather than colours: written as they are, never blended.
        var serverPipelines: [WindowServerGlassView.Pass: MTLRenderPipelineState] = [:]
        for pass in WindowServerGlassView.Pass.allCases {
            serverPipelines[pass] = pipeline(library.makeFunction(name: pass.function), blended: pass != .displacement)
        }

        let artwork = MTLSamplerDescriptor()
        artwork.minFilter = .linear
        artwork.magFilter = .linear
        artwork.sAddressMode = .clampToEdge
        artwork.tAddressMode = .clampToEdge
        let screen = MTLSamplerDescriptor()
        screen.minFilter = .linear
        screen.magFilter = .linear
        // Past the edge of the picture its last row is repeated: less jarring than a hole while the
        // picture is still on its way when the pet is dragged quickly.
        screen.sAddressMode = .clampToEdge
        screen.tAddressMode = .clampToEdge
        guard let artworkSampler = device.makeSamplerState(descriptor: artwork),
              let screenSampler = device.makeSamplerState(descriptor: screen) else { return nil }

        let blankDescriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false)
        blankDescriptor.usage = [.shaderRead]
        guard let blank = device.makeTexture(descriptor: blankDescriptor) else { return nil }

        // Two triangles for every cell of the grid.
        nodeCount = (columns + 1) * (rows + 1)
        var triangles: [UInt16] = []
        for row in 0..<rows {
            for column in 0..<columns {
                let lowerLeft = UInt16(row * (columns + 1) + column)
                let lowerRight = lowerLeft + 1
                let upperLeft = lowerLeft + UInt16(columns + 1)
                let upperRight = upperLeft + 1
                triangles += [lowerLeft, lowerRight, upperRight, lowerLeft, upperRight, upperLeft]
            }
        }
        indexCount = triangles.count
        guard let indices = device.makeBuffer(bytes: triangles, length: triangles.count * MemoryLayout<UInt16>.stride) else { return nil }

        self.device = device
        self.commandQueue = queue
        self.pipelineState = pipelineState
        self.serverPipelines = serverPipelines
        self.indices = indices
        self.artworkSampler = artworkSampler
        self.screenSampler = screenSampler
        self.blank = blank
    }

    /// Whether a lens sheet is loaded.
    var hasLens: Bool { lens != nil }

    /// The lens sheet of a character, loaded once at each resolution. It is itself at half the body
    /// sheets' resolution, and small as it is (4.5 MB) it is kept whole except for the smallest pets,
    /// where three quarters of it still give the glass a finer edge than the screen shows. Taken
    /// down further, the glass's outline grows softer and wider than the body's by a pixel or two.
    func loadLens(from character: PetCharacter, kept: CGFloat) {
        let kept = kept >= 0.5 ? 1 : 0.75
        guard let url = character.lensSheetURL, url != lensSource || kept != lensKept else { return }
        lens = CGImageSourceCreateWithURL(url as CFURL, nil)
            .flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
            .map { PetScene.reduced($0, to: PetScene.SheetDetail(kept: kept), grid: character.manifest.grid) }
            .flatMap { Self.texture(from: $0, on: device) }
        lensSource = lens == nil ? nil : url
        lensKept = kept
        lensGrid = character.manifest.grid
    }

    /// Draws the body into `view`. `window` is the window's place on the screen, in global
    /// coordinates (points, y down).
    func draw(in view: MTKView, pose: GlassPose, look: Look, backdrop: BackdropPicture?, window: CGRect) {
        // Asked of a view whose window is not on show, the drawable can be a long time coming.
        guard view.window?.occlusionState.contains(.visible) == true,
              let drawable = view.currentDrawable, let target = view.currentRenderPassDescriptor,
              let commands = commandQueue.makeCommandBuffer() else { return }
        draw(into: commands, target: target, size: view.bounds.size, pose: pose, look: look, backdrop: backdrop, window: window)
        commands.present(drawable)
        commands.commit()
    }

    /// Draws the body into `target`, which is cleared first. `size` is the scene's size in points,
    /// and `window` the window's place on the screen, in global coordinates (points, y down).
    func draw(into commands: MTLCommandBuffer, target: MTLRenderPassDescriptor, size: CGSize,
              pose: GlassPose, look: Look, backdrop: BackdropPicture?, window: CGRect) {
        encode(pipelineState, into: commands, target: target, size: size, pose: pose, look: look, backdrop: backdrop, window: window)
    }

    /// Whether the window server's glass can be drawn here: the passes compiled.
    var canDrawForTheWindowServer: Bool { serverPipelines.count == WindowServerGlassView.Pass.allCases.count }

    /// Draws the window server's glass: the displacement map it bends the picture behind the window
    /// by, and the colour and the rim over it, each into its own layer of `view`.
    func draw(in view: WindowServerGlassView, pose: GlassPose, look: Look) {
        guard view.window?.occlusionState.contains(.visible) == true else { return }
        // Standing still, it only breathes: most frames would come out just like the one before.
        let picture = WindowServerGlassView.Picture(pose: pose, look: look, lens: lens)
        if let shown = view.shown, shown.looksLike(picture) { return }
        guard let commands = commandQueue.makeCommandBuffer() else { return }
        var drawn = 0
        for pass in WindowServerGlassView.Pass.allCases {
            let layer = view.layer(for: pass)
            guard layer.drawableSize.width >= 1, layer.drawableSize.height >= 1, let drawable = layer.nextDrawable() else { continue }
            let target = MTLRenderPassDescriptor()
            target.colorAttachments[0].texture = drawable.texture
            target.colorAttachments[0].loadAction = .clear
            target.colorAttachments[0].storeAction = .store
            target.colorAttachments[0].clearColor = pass.clearColor
            draw(pass, into: commands, target: target, size: view.bounds.size, pose: pose, look: look, field: view.field)
            commands.present(drawable)
            drawn += 1
        }
        if drawn > 0 { commands.commit() }
        view.shown = drawn == WindowServerGlassView.Pass.allCases.count ? picture : nil
    }

    /// One pass of the window server's glass into `target`, which is cleared first. `size` is the
    /// scene's size in points, and `field` how many points a full step of the map moves the picture by.
    func draw(_ pass: WindowServerGlassView.Pass, into commands: MTLCommandBuffer, target: MTLRenderPassDescriptor,
              size: CGSize, pose: GlassPose, look: Look, field: CGFloat) {
        guard let pipeline = serverPipelines[pass] else { return }
        encode(pipeline, into: commands, target: target, size: size, pose: pose, look: look, backdrop: nil,
               window: CGRect(origin: .zero, size: size), field: field)
    }

    private func encode(_ pipeline: MTLRenderPipelineState, into commands: MTLCommandBuffer, target: MTLRenderPassDescriptor,
                        size: CGSize, pose: GlassPose, look: Look, backdrop: BackdropPicture?, window: CGRect, field: CGFloat = 0) {
        guard let lens, pose.grid.count == nodeCount,
              let encoder = commands.makeRenderCommandEncoder(descriptor: target) else { return }
        var uniforms = Self.uniforms(pose: pose, look: look, sceneSize: size, window: window,
                                     backdrop: backdrop, grid: lensGrid)
        uniforms.field.x = Float(field)
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBytes(pose.grid, length: MemoryLayout<SIMD4<Float>>.stride * pose.grid.count, index: 0)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<GlassUniforms>.stride, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<GlassUniforms>.stride, index: 1)
        encoder.setFragmentTexture(lens, index: 0)
        encoder.setFragmentTexture(backdrop?.texture ?? blank, index: 1)
        encoder.setFragmentSamplerState(artworkSampler, index: 0)
        encoder.setFragmentSamplerState(screenSampler, index: 1)
        encoder.drawIndexedPrimitives(type: .triangle, indexCount: indexCount, indexType: .uint16,
                                      indexBuffer: indices, indexBufferOffset: 0)
        encoder.endEncoding()
        if let backdrop {
            // The picture is the capture's own storage, and is only held until this has been drawn.
            commands.addCompletedHandler { _ in withExtendedLifetime(backdrop) {} }
        }
    }

    /// Works out what the shader is told for a frame. `window` is the window's place on the screen,
    /// in global coordinates (points, y down).
    static func uniforms(pose: GlassPose, look: Look, sceneSize: CGSize, window: CGRect,
                         backdrop: BackdropPicture?, grid: PetGrid) -> GlassUniforms {
        var uniforms = GlassUniforms()
        func point(_ x: CGFloat, _ y: CGFloat) -> SIMD2<Float> { SIMD2(Float(x), Float(y)) }
        uniforms.spriteOrigin = point(pose.origin.x, pose.origin.y)
        uniforms.spriteAxisX = point(pose.xAxis.dx, pose.xAxis.dy)
        uniforms.spriteAxisY = point(pose.yAxis.dx, pose.yAxis.dy)
        uniforms.halfScene = SIMD2(Float(sceneSize.width / 2), Float(sceneSize.height / 2))

        // Where the window's bottom-left corner is on the picture. The screen's y goes down while
        // the scene's goes up, which is why the step is negative.
        let shown = backdrop?.rect ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        uniforms.backdropOrigin = point((window.minX - shown.minX) / shown.width, (window.maxY - shown.minY) / shown.height)
        uniforms.backdropStep = SIMD2(Float(1 / shown.width), Float(-1 / shown.height))

        let columns = Float(grid.columns), rows = Float(grid.rows)
        uniforms.frameRect = SIMD4(Float(pose.cell % grid.columns) / columns, Float(pose.cell / grid.columns) / rows, 1 / columns, 1 / rows)
        uniforms.tint = SIMD4(look.tint.x, look.tint.y, look.tint.z, look.tintAmount)
        uniforms.body = SIMD4(Float(pose.body.midX), Float(pose.body.midY), Float(pose.body.minY), Float(max(pose.body.height, 0.001)))
        // Light from the upper left, at 35°; how bright the rim; and the frame's shape, 317 by 384
        // in the units frame units are in.
        uniforms.lighting = SIMD4(-0.82, 0.57, 1, 317.0 / 384.0)
        uniforms.field.y = look.wash
        uniforms.field.z = look.glow
        uniforms.optics = SIMD4(look.strength, look.opacity, 1, backdrop == nil ? 0 : 1)
        return uniforms
    }

    /// A texture that holds an image, its first row at the top.
    static func texture(from image: CGImage, on device: MTLDevice) -> MTLTexture? {
        let width = image.width, height = image.height
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = [.shaderRead]
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: data, bytesPerRow: width * 4)
        return texture
    }
}

/// The pane under the sprite view on which the glass is drawn. It is drawn by hand, in step with
/// the scene, and takes no part in mouse events.
final class GlassView: MTKView {
    init(frame: CGRect, device: MTLDevice) {
        super.init(frame: frame, device: device)
        isPaused = true
        enableSetNeedsDisplay = false
        clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        framebufferOnly = true
        colorPixelFormat = .bgra8Unorm
        autoResizeDrawable = true
        layer?.isOpaque = false
    }

    required init(coder: NSCoder) {
        fatalError("GlassView is made in code, not in a nib")
    }

    override var isOpaque: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
