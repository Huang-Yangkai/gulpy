import AppKit
import CoreImage
import SpriteKit

struct PetWalkPose {
    let verticalOffset: CGFloat
    let rotation: CGFloat
    let xScale: CGFloat
    let yScale: CGFloat
}

@MainActor
public final class PetScene: SKScene {
    private enum GazeDirection: Int, Hashable {
        case center, right, upRight, up, upLeft, left, downLeft, down, downRight

        var vector: CGVector {
            switch self {
            case .center: return .zero
            case .right: return CGVector(dx: 1, dy: 0)
            case .upRight: return CGVector(dx: 0.707, dy: 0.707)
            case .up: return CGVector(dx: 0, dy: 1)
            case .upLeft: return CGVector(dx: -0.707, dy: 0.707)
            case .left: return CGVector(dx: -1, dy: 0)
            case .downLeft: return CGVector(dx: -0.707, dy: -0.707)
            case .down: return CGVector(dx: 0, dy: -1)
            case .downRight: return CGVector(dx: 0.707, dy: -0.707)
            }
        }
    }

    private struct GazeTextureKey: Hashable {
        let frame: Int
        let direction: GazeDirection
    }

    private let sprite = SKSpriteNode()
    /// Face, blush and highlights, riding on top of the body so that the body can be recoloured alone.
    private let details = SKSpriteNode()
    private var character: PetCharacter?
    private var sheetURL: URL?
    private var sheetTexture: SKTexture?
    private var detailsTexture: SKTexture?
    /// The body sheet as loaded from disk. Only kept while a custom colour is in use, to recolour quickly.
    private var sheetSource: CGImage?
    /// Tells the window controller that something quick is about to move, so that it can raise the frame rate.
    public var onQuickMotion: ((TimeInterval) -> Void)?
    // Looking around: the face layer slides a little, towards the cursor when it is near, otherwise
    // in a glance of its own every few seconds.
    /// How far the face may slide, as a fraction of the body's width and height.
    private static let lookRange = CGPoint(x: 0.035, y: 0.022)
    private var glance: CGPoint = .zero
    private var glanceEndsAt: TimeInterval = 0
    private var nextGlanceAt: TimeInterval = 0
    private var lastLookUpdate: TimeInterval?
    /// `nil` means the artwork's own colours.
    public private(set) var bodyColor: NSColor?
    private var tintWork: DispatchWorkItem?
    private var lastTintAt: CFAbsoluteTime = 0
    /// Core Image must be told to work in sRGB both ways; with its defaults even "no change" shifts colours.
    private static let tintContext = CIContext(options: [.workingColorSpace: NSColorSpace.sRGB, .outputColorSpace: NSColorSpace.sRGB])
    /// Only kept when the pack uses eye tracking, which has to redraw parts of the sheet.
    private var sheetImage: NSImage?
    /// The sheet's alpha channel at low resolution, for hit testing. Row 0 is the top row.
    private var alphaMask: [UInt8] = []
    private var maskWidth = 0
    private var maskHeight = 0
    private var maskCellWidth = 0
    private var maskCellHeight = 0
    public private(set) var visualState: PetVisualState = .idle
    /// Called whenever the look changes, so the window controller can match the frame rate to it.
    public var onVisualStateChange: ((PetVisualState) -> Void)?
    private var eyeTrackingConfig: EyeTrackingConfig?
    private var eyeVisibleStates: Set<String> = []
    private var gazeTextureCache: [GazeTextureKey: SKTexture] = [:]
    private var currentGaze: GazeDirection = .center
    private var lastGazeCheck: TimeInterval = 0
    private var lastGazeChange: TimeInterval = 0
    /// Space under the feet: 10 pt at the normal height, and it grows with the scene so that
    /// every size is simply the normal one scaled up.
    private var spriteBottomPadding: CGFloat { size.height / 23 }
    /// Width ÷ height of one cell of the sprite sheet.
    private var cellAspect: CGFloat = 1
    /// Where the body is in the frame (see `PetManifest.body`). The whole frame until a pack says.
    private var bodyRect = PetRect(x: 0, y: 0, width: 1, height: 1)
    /// How many times the room left in the window the frame has to be drawn at, so that the body
    /// takes up the share of the window it always had.
    private var frameScale: CGFloat = 1
    /// The share of the window's height that the body is drawn at.
    private static let bodyShare: CGFloat = 0.44

    private var bodyHeight: CGFloat { sprite.size.height * CGFloat(bodyRect.height) }
    private var bodyWidth: CGFloat { sprite.size.width * CGFloat(bodyRect.width) }
    /// The body's base line in scene coordinates, with the pet standing on the ground.
    private var bodyBase: CGFloat { spriteBottomPadding + sprite.size.height * CGFloat(bodyRect.y) }

    public override init(size: CGSize) {
        super.init(size: size)
        scaleMode = .resizeFill
        backgroundColor = .clear
        shadowAnchor.addChild(shadowSprite)
        shadowAnchor.zPosition = -1
        addChild(shadowAnchor)
        sprite.anchorPoint = CGPoint(x: 0.5, y: 0.08)
        sprite.position = CGPoint(x: size.width / 2, y: spriteBottomPadding)
        addChild(sprite)
        details.anchorPoint = sprite.anchorPoint
        details.position = .zero
        sprite.addChild(details)
    }

    required init?(coder aDecoder: NSCoder) {
        nil
    }

    public func apply(character: PetCharacter) throws {
        guard let image = NSImage(contentsOf: character.spriteSheetURL) else {
            throw PetPackageError.missingSprite
        }
        self.character = character
        bodyRect = character.manifest.body ?? PetRect(x: 0, y: 0, width: 1, height: 1)
        frameScale = character.manifest.body.map { Self.bodyShare / CGFloat($0.height) } ?? 1
        sheetURL = character.spriteSheetURL
        let filtering = filteringMode(for: character.manifest)
        if let detailsURL = character.detailsSheetURL, let detailsImage = NSImage(contentsOf: detailsURL) {
            let texture = SKTexture(image: detailsImage)
            texture.filteringMode = filtering
            detailsTexture = texture
        } else {
            detailsTexture = nil
        }
        details.isHidden = detailsTexture == nil
        sheetSource = nil
        jelly.calmDown()
        lastJellyWindowOrigin = nil
        sheetTexture = Self.bodyTexture(from: character.spriteSheetURL, tintedTo: bodyColor,
                                        baseHex: character.manifest.tintBaseColor, filtering: filtering, source: &sheetSource)
        // Eye tracking redraws parts of the sheet, so only packs that use it keep the full-size image.
        sheetImage = character.manifest.eyeTracking == nil ? nil : image
        gazeTextureCache.removeAll()
        currentGaze = .center
        buildAlphaMask(from: image, grid: character.manifest.grid)
        cellAspect = (image.size.width / CGFloat(character.manifest.grid.columns)) /
            (image.size.height / CGFloat(character.manifest.grid.rows))
        configureEyeTracking(character.manifest.eyeTracking)
        visualState = .idle
        relayout()
    }

    /// Fits the character to the scene's current size. Also called after the window is resized.
    public func relayout() {
        guard character != nil, sheetTexture != nil else { return }
        // Room under the feet for the shadow, and the same amount of air above the head. A frame
        // with margins around the body is drawn larger, so that the body itself keeps its size.
        let targetHeight = (size.height - spriteBottomPadding * 2) * frameScale
        sprite.size = CGSize(width: targetHeight * cellAspect, height: targetHeight)
        details.size = sprite.size
        layoutShadow()
        setState(visualState)
    }

    // MARK: - Colour and opacity

    /// Recolours the body so that its base colour takes this colour's hue, saturation and brightness.
    /// `nil` returns to the artwork's own colour. Whatever the pack draws on top (face, blush,
    /// highlights) is left alone, and so are packs that do not state a base colour.
    public func setBodyColor(_ color: NSColor?) {
        let color = color?.usingColorSpace(.sRGB)
        guard color != bodyColor else { return }
        bodyColor = color
        // Colour pickers report a stream of small changes while dragged; one recolour per run-loop turn
        // is enough, and no more than about twenty a second.
        tintWork?.cancel()
        let wait = max(0, 0.05 - (CFAbsoluteTimeGetCurrent() - lastTintAt))
        let work = DispatchWorkItem { [weak self] in self?.applyBodyColor() }
        tintWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
    }

    /// How solid the pet is: 1 is fully opaque, lower values let the desktop show through.
    public func setOpacity(_ opacity: Double) {
        shadowOpacity = CGFloat(min(max(opacity, 0), 1))
        sprite.alpha = shadowOpacity
        shadowAnchor.alpha = shadowOpacity
    }

    private func applyBodyColor() {
        guard let character, let url = sheetURL else { return }
        lastTintAt = CFAbsoluteTimeGetCurrent()
        if bodyColor == nil { sheetSource = nil }
        sheetTexture = Self.bodyTexture(from: url, tintedTo: bodyColor, baseHex: character.manifest.tintBaseColor,
                                        filtering: filteringMode(for: character.manifest), source: &sheetSource)
        applyFrameTextures()
    }

    /// The body sheet as a texture, recoloured when the pack allows it and a colour is set.
    /// `source` caches the sheet as loaded from disk, so that repeated recolouring skips the decoding.
    private static func bodyTexture(from url: URL, tintedTo color: NSColor?, baseHex: String?,
                                    filtering: SKTextureFilteringMode, source: inout CGImage?) -> SKTexture? {
        if source == nil {
            source = CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
        }
        guard let original = source else { return nil }
        var image = original
        if let color, let baseHex {
            guard let recoloured = recolor(original, baseHex: baseHex, to: color) else { return nil }
            image = recoloured
        }
        let texture = SKTexture(cgImage: image)
        texture.filteringMode = filtering
        return texture
    }

    /// Recolours `image` so that the colour `baseHex` (#RRGGBB) takes the hue, saturation and brightness
    /// of `color`, keeping the shading around it. Neutral pixels, such as a grey floor shadow, stay neutral.
    static func recolor(_ image: CGImage, baseHex: String, to color: NSColor) -> CGImage? {
        guard let base = NSColor(hex: baseHex) else { return nil }
        let target = color.usingColorSpace(.sRGB) ?? color
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        var baseHue: CGFloat = 0, baseSaturation: CGFloat = 0, baseBrightness: CGFloat = 0
        target.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        base.getHue(&baseHue, saturation: &baseSaturation, brightness: &baseBrightness, alpha: &alpha)
        guard baseBrightness > 0 else { return nil }

        let axis = { (x: CGFloat, y: CGFloat, z: CGFloat) in CIVector(x: x, y: y, z: z, w: 0) }
        let lightness = brightness / baseBrightness
        let filters: [(String, [String: Any])] = [
            ("CIHueAdjust", [kCIInputAngleKey: (hue - baseHue) * 2 * .pi]),
            ("CIColorControls", [kCIInputSaturationKey: saturation / max(baseSaturation, 0.01)]),
            ("CIColorMatrix", ["inputRVector": axis(lightness, 0, 0), "inputGVector": axis(0, lightness, 0),
                              "inputBVector": axis(0, 0, lightness), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)]),
        ]
        var output = CIImage(cgImage: image)
        for (name, parameters) in filters {
            guard let filter = CIFilter(name: name) else { return nil }
            filter.setValue(output, forKey: kCIInputImageKey)
            for (key, value) in parameters { filter.setValue(value, forKey: key) }
            guard let next = filter.outputImage else { return nil }
            output = next
        }
        return tintContext.createCGImage(output, from: output.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    }

    public func setState(_ state: PetVisualState) {
        guard character != nil, sheetTexture != nil else { return }
        visualState = state
        sprite.removeAllActions()
        resetSpritePose()
        // The shadow follows along: faint and small while carried, otherwise on the ground.
        shadowSprite.removeAction(forKey: "shadow")
        if isCarried {
            shadowSprite.setScale(0.72)
            shadowSprite.alpha = 0.5
        } else {
            shadowSprite.setScale(1)
            shadowSprite.alpha = 1
        }
        applyFrameTextures()

        switch state {
        case .idle:
            let isPixelArt = character?.manifest.usesPixelArtFiltering ?? true
            // Smooth art breathes by squashing slightly around its feet; pixel art has to keep its grid.
            let horizontalScale: CGFloat = isPixelArt ? 1.008 : 0.988
            let verticalScale: CGFloat = isPixelArt ? 1.012 : 1.018
            let verticalMovement: CGFloat = isPixelArt ? 1.0 : 0
            let duration: TimeInterval = isPixelArt ? 1.05 : 1.8
            let inhale = SKAction.group([
                .scaleX(to: horizontalScale, duration: duration),
                .scaleY(to: verticalScale, duration: duration),
                .moveBy(x: 0, y: verticalMovement, duration: duration)
            ])
            inhale.timingMode = .easeInEaseOut
            let exhale = SKAction.group([
                .scaleX(to: 1, duration: duration),
                .scaleY(to: 1, duration: duration),
                .moveBy(x: 0, y: -verticalMovement, duration: duration)
            ])
            exhale.timingMode = .easeInEaseOut
            sprite.run(.repeatForever(.sequence([inhale, exhale])), withKey: "breathing")
        case .walkLeft, .walkRight:
            let cycleDuration: TimeInterval = 0.60
            let direction: CGFloat = state == .walkLeft ? -1 : 1
            let restingPosition = sprite.position
            let walkCycle = SKAction.customAction(withDuration: cycleDuration) { node, elapsedTime in
                let pose = Self.walkPose(
                    progress: elapsedTime / CGFloat(cycleDuration),
                    direction: direction
                )
                node.position = CGPoint(
                    x: restingPosition.x,
                    y: restingPosition.y + pose.verticalOffset
                )
                node.zRotation = pose.rotation
                node.xScale = pose.xScale
                node.yScale = pose.yScale
            }
            sprite.run(.repeatForever(walkCycle), withKey: "walk-motion")
            // In step with the two frames: the body is up in the first, and lands in the second.
            // So the shadow shrinks and fades, then spreads out again under the landing.
            shadowSprite.run(.repeatForever(.sequence([
                .group([.scale(to: 0.74, duration: 0.05), .fadeAlpha(to: 0.5, duration: 0.05)]),
                .wait(forDuration: 0.22),
                .group([.scale(to: 1.06, duration: 0.09), .fadeAlpha(to: 1, duration: 0.09)]),
                .scale(to: 1, duration: 0.24),
            ])), withKey: "shadow")
        case .happy:
            let up = SKAction.moveBy(x: 0, y: 9, duration: 0.14)
            up.timingMode = .easeOut
            let down = SKAction.moveBy(x: 0, y: -9, duration: 0.14)
            down.timingMode = .easeIn
            sprite.run(.repeatForever(.sequence([up, down])), withKey: "motion")
        case .confused:
            let left = SKAction.rotate(byAngle: -0.055, duration: 0.22)
            let right = SKAction.rotate(byAngle: 0.11, duration: 0.44)
            let center = SKAction.rotate(toAngle: 0, duration: 0.22)
            sprite.run(.repeatForever(.sequence([left, right, center])), withKey: "motion")
        case .sleepy:
            sprite.run(.repeatForever(.sequence([
                .scale(to: 0.97, duration: 0.8),
                .scale(to: 1.0, duration: 0.8)
            ])), withKey: "motion")
        case .hungry:
            // Paws sideways at the food bowl, then waits a moment.
            let paw = SKAction.sequence([
                .moveBy(x: 3, y: 0, duration: 0.12),
                .moveBy(x: -3, y: 0, duration: 0.12),
                .moveBy(x: 3, y: 0, duration: 0.12),
                .moveBy(x: -3, y: 0, duration: 0.12),
                .wait(forDuration: 0.9)
            ])
            sprite.run(.repeatForever(paw), withKey: "motion")
        case .bored:
            // Sways slowly in place, pivoting on its feet.
            let droop = SKAction.rotate(byAngle: -0.03, duration: 1.1)
            let swing = SKAction.rotate(byAngle: 0.06, duration: 2.2)
            let settle = SKAction.rotate(toAngle: 0, duration: 1.1)
            for action in [droop, swing, settle] { action.timingMode = .easeInEaseOut }
            sprite.run(.repeatForever(.sequence([droop, swing, settle])), withKey: "motion")
        default:
            break
        }
        onVisualStateChange?(state)
    }

    /// The body sprite: for tests and for whoever needs to look at it.
    var body: SKSpriteNode { sprite }

    // MARK: - Ground shadow

    /// A soft shadow on the ground under the pet. It is drawn here rather than in the artwork, so
    /// that it can stay behind while the pet hops or is picked up.
    let shadowSprite = SKSpriteNode(texture: PetScene.shadowTexture())
    private let shadowAnchor = SKNode()
    private var shadowOpacity: CGFloat = 1

    /// A soft black disc, squashed into a flat ellipse by the sprite's size.
    private static func shadowTexture() -> SKTexture {
        let side = 64
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let gradient = CGGradient(colorsSpace: colorSpace, colors: [CGColor(gray: 0, alpha: 0.30), CGColor(gray: 0, alpha: 0.16), CGColor(gray: 0, alpha: 0)] as CFArray, locations: [0, 0.55, 1])!
        let middle = CGPoint(x: side / 2, y: side / 2)
        context.drawRadialGradient(gradient, startCenter: middle, startRadius: 0, endCenter: middle,
                                   endRadius: CGFloat(side) / 2, options: [])
        return SKTexture(cgImage: context.makeImage()!)
    }

    /// The shadow's centre, in scene coordinates.
    var shadowMiddleY: CGFloat { shadowSprite.convert(.zero, to: self).y }

    /// Puts the shadow on the ground under the body, whatever size the pet has.
    private func layoutShadow() {
        guard sprite.size.height > 0 else { return }
        // Just under the body's base and nearly as wide as the body (measured on the bundled artwork).
        shadowAnchor.position = CGPoint(x: size.width / 2, y: bodyBase - bodyHeight * 0.078)
        shadowSprite.size = CGSize(width: bodyWidth * 0.9, height: bodyHeight * 0.133)
    }

    // MARK: - Soft body

    /// The soft body that makes the pet wobble (see `JellyField`): a grid of springs drawn as a
    /// warp over the body and, with the same warp, over the face, so that the two stay together.
    var jelly = JellyField()
    private var lastJellyUpdate: TimeInterval?
    private var lastJellyWindowOrigin: CGPoint?
    /// Whether the pointer is holding the pet up right now.
    public private(set) var isCarried = false
    /// How high the body floats above the ground: while carried, otherwise zero.
    private var lift: CGFloat = 0
    /// How far up the body is lifted when it is picked up, as a share of its height.
    private static let carryLift: Double = 0.102
    /// How hard the dropped body is pulled back down, in body heights per second squared. Kept
    /// well below real gravity: a jelly only ever comes down from its own small height, and
    /// setting it down should be a settle, not a thud.
    private static let landingGravity: Double = 0.5

    /// Whether the body is out of shape or still moving.
    public var isJiggling: Bool { jelly.isActive }
    /// How far the most displaced point of the body is from its place, as a fraction of the body's
    /// size. Zero when the body is in its own shape.
    public var deformation: CGFloat { jelly.largestOffset }

    /// A finger on the body. With `windowPoint` it is poked right there and the dent travels
    /// through the body; without, the whole body is jolted.
    public func playClickReaction(at windowPoint: CGPoint? = nil) {
        if let windowPoint, let unit = unitPoint(forWindow: windowPoint) {
            jelly.poke(at: unit, strength: 4)
        } else {
            jelly.bump(downwards: 3)
        }
        onQuickMotion?(1.4)
    }

    /// A jolt through the body, as after a landing or when it fidgets: it squashes, bulges out
    /// and swings back.
    public func playWobble(intensity: CGFloat = 1) {
        jelly.bump(downwards: 2.4 * intensity)
        onQuickMotion?(1.4)
    }

    /// The pointer grabbed the pet at `windowPoint` and is moving it: from now on that point
    /// follows the mouse and the rest of the body swings after it. Call `endCarry` when it is
    /// let go.
    public func startCarry(at windowPoint: CGPoint) {
        guard !isCarried else { return }
        isCarried = true
        jelly.hold(at: unitPoint(forWindow: windowPoint) ?? CGPoint(x: 0.5, y: 0.6))
        sprite.removeAction(forKey: "breathing")
        if visualState == .sleepy { sprite.removeAction(forKey: "motion") }

        let floor = spriteBottomPadding
        let start = sprite.position.y - floor
        let height = bodyHeight * Self.carryLift
        lift = height
        let riseTime: TimeInterval = 0.18
        let rise = SKAction.customAction(withDuration: riseTime) { node, elapsedTime in
            let t = CGFloat(min(elapsedTime / riseTime, 1))
            // Eases out with a small overshoot, the way something picked up by hand does.
            let c1: CGFloat = 1.70158
            let eased = 1 + (c1 + 1) * pow(t - 1, 3) + c1 * pow(t - 1, 2)
            node.position = CGPoint(x: node.position.x, y: floor + start + (height - start) * eased)
        }
        // Lifted by one point, the rest of the body hangs a little lower: stretched, not squeezed.
        let stretch = SKAction.sequence([
            .scaleX(to: 0.96, y: 1.05, duration: 0.10),
            .scaleX(to: 0.98, y: 1.025, duration: 0.30),
        ])
        sprite.run(.group([rise, stretch]), withKey: "carry")
        shadowSprite.run(.group([.scale(to: 0.72, duration: 0.18), .fadeAlpha(to: 0.5, duration: 0.18)]), withKey: "shadow")
        onQuickMotion?(0.5)
    }

    /// Let go: it falls back onto the ground, which it lands on with a jolt.
    public func endCarry() {
        guard isCarried else { return }
        isCarried = false
        sprite.removeAction(forKey: "carry")
        shadowSprite.removeAction(forKey: "shadow")

        let floor = spriteBottomPadding
        let height = max(sprite.position.y - floor, 0)
        lift = 0
        // The drop from the height it was held at: quick, but not abrupt.
        let fallTime = max(Double((2 * Double(height) / 1600).squareRoot()), 0.07)
        let fall = SKAction.customAction(withDuration: fallTime) { node, elapsedTime in
            let t = CGFloat(min(elapsedTime / fallTime, 1))
            node.position = CGPoint(x: node.position.x, y: floor + height * (1 - t * t))
        }
        let relax = SKAction.scaleX(to: 1, y: 1, duration: fallTime)
        sprite.run(.group([fall, relax]), withKey: "carry")
        shadowSprite.run(.group([.scale(to: 1, duration: fallTime), .fadeAlpha(to: 1, duration: fallTime)]), withKey: "shadow")

        // How hard it lands, as a speed in body heights per second. The pet has only been lifted a
        // tenth of a body height, so set down gently it all but settles. It is worked out in body
        // heights so that a small pet reacts exactly like a big one. Whatever the hand was doing
        // when it let go is already in the body, and simply carries on.
        let landing = CGFloat((2 * Self.landingGravity * Double(Self.carryLift)).squareRoot())
        DispatchQueue.main.asyncAfter(deadline: .now() + fallTime + 0.01) { [weak self] in
            // It may have been picked up again in the meantime; then there is nothing to land.
            guard let self, !self.isCarried else { return }
            self.sprite.removeAction(forKey: "carry")
            self.jelly.settleOntoTheGround()
            self.jelly.bump(downwards: landing)
            self.onQuickMotion?(1.2)
        }
        onQuickMotion?(fallTime + 1.4)
    }

    /// Runs the soft body for this frame: tells it how the window moved, lets it swing, and draws
    /// the shape it is in now.
    private func updateJelly(currentTime: TimeInterval) {
        guard let window = view?.window else { return }
        let step = lastJellyUpdate.map { min(max(currentTime - $0, 0), 0.1) } ?? 1.0 / 60
        lastJellyUpdate = currentTime
        let origin = CGPoint(x: window.frame.minX, y: window.frame.minY)
        var speed: CGVector?
        if let previous = lastJellyWindowOrigin {
            // Points per second: the body feels changes in this, not the movement itself.
            speed = CGVector(dx: (origin.x - previous.x) / CGFloat(step), dy: (origin.y - previous.y) / CGFloat(step))
        }
        lastJellyWindowOrigin = origin
        jelly.advance(by: step, windowVelocity: speed, bodySize: sprite.size)
        applyWarp()
    }

    /// Warps the body and the face into the soft body's current shape while it is out of shape,
    /// and goes back to plain drawing once it has come to rest.
    private func applyWarp() {
        if jelly.isActive {
            let geometry = jelly.warpGeometry()
            sprite.warpGeometry = geometry
            details.warpGeometry = geometry
        } else if sprite.warpGeometry != nil {
            sprite.warpGeometry = nil
            details.warpGeometry = nil
        }
    }

    /// A point in window coordinates, as a point of the sprite's grid (0…1 from its bottom-left).
    private func unitPoint(forWindow windowPoint: CGPoint) -> CGPoint? {
        guard let window = view?.window, sprite.size.width > 0, sprite.size.height > 0 else { return nil }
        let local = sprite.convert(convertPoint(fromView: windowPoint), from: self)
        return CGPoint(
            x: (local.x + sprite.anchorPoint.x * sprite.size.width) / sprite.size.width,
            y: (local.y + sprite.anchorPoint.y * sprite.size.height) / sprite.size.height
        )
    }

    // MARK: - Rising symbols

    /// Lets a few small symbols rise from the pet and fade away, e.g. hearts after a meal.
    public func emit(_ symbol: String, color: NSColor, count: Int = 6) {
        guard let image = Self.symbolImage(symbol, color: color) else { return }
        let texture = SKTexture(cgImage: image)
        let bottom = sprite.position.y - sprite.anchorPoint.y * sprite.size.height + sprite.size.height * CGFloat(bodyRect.y)
        for index in 0..<max(count, 1) {
            let particle = SKSpriteNode(texture: texture)
            let side = bodyHeight * CGFloat.random(in: 0.23...0.36)
            particle.size = CGSize(width: side, height: side)
            particle.alpha = 0
            particle.zPosition = 10
            particle.position = CGPoint(
                x: sprite.position.x + CGFloat.random(in: -0.35...0.35) * bodyWidth,
                y: bottom + CGFloat.random(in: -0.18...0.5) * bodyHeight
            )
            addChild(particle)

            let life = Double.random(in: 0.9...1.3)
            let movement = SKAction.group([
                SKAction.moveBy(x: CGFloat.random(in: -0.15...0.15) * bodyWidth,
                                y: CGFloat.random(in: 0.5...0.96) * bodyHeight, duration: life),
                SKAction.sequence([
                    .fadeAlpha(to: 1, duration: 0.15),
                    .wait(forDuration: max(life - 0.45, 0.1)),
                    .fadeAlpha(to: 0, duration: 0.3),
                ]),
                SKAction.sequence([.scale(to: 1.15, duration: life * 0.3), .scale(to: 0.8, duration: life * 0.7)]),
            ])
            particle.run(.sequence([.wait(forDuration: Double(index) * 0.09), movement, .removeFromParent()]))
        }
        onQuickMotion?(Double(count) * 0.09 + 1.4)
    }

    /// A symbol drawn in the given colour as a small transparent bitmap. SpriteKit cannot be asked to
    /// tint a symbol image itself: it draws it black, whatever the colour and blend factor.
    static func symbolImage(_ symbol: String, color: NSColor, pixels: Int = 96) -> CGImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: 48, weight: .semibold)
        guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration),
            image.size.width > 0, image.size.height > 0,
            let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
            ),
            let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }

        // Fitted into the square, keeping the symbol's own proportions.
        let canvas = CGFloat(pixels)
        var width = canvas, height = canvas
        if image.size.width > image.size.height {
            height = canvas * image.size.height / image.size.width
        } else {
            width = canvas * image.size.width / image.size.height
        }
        let rect = NSRect(x: (canvas - width) / 2, y: (canvas - height) / 2, width: width, height: height)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
        // Paints over the symbol only, wherever it is opaque.
        (color.usingColorSpace(.sRGB) ?? color).set()
        NSRect(x: 0, y: 0, width: canvas, height: canvas).fill(using: .sourceAtop)
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.cgImage
    }

    // MARK: - Looking around

    /// Where the face should be, in the sprite's own coordinates, for a cursor at `cursor` (screen
    /// coordinates) and a pet whose face is at `face` (scene coordinates). Zero when the cursor is
    /// out of reach.
    static func lookOffset(cursor: CGPoint, face: CGPoint, bodySize: CGSize) -> CGPoint {
        let center = face
        let delta = CGVector(dx: cursor.x - center.x, dy: cursor.y - center.y)
        let distance = hypot(delta.dx, delta.dy)
        guard distance > 12 else { return .zero }
        // Turns further away the farther the cursor is, up to a point; past its reach it looks ahead again.
        let reach: CGFloat = 280
        let strength = min(distance / 90, 1) * (distance <= reach ? 1 : max(0, 1 - (distance - reach) / 120))
        guard strength > 0 else { return .zero }
        return CGPoint(
            x: delta.dx / distance * lookRange.x * bodySize.width * strength,
            y: delta.dy / distance * lookRange.y * bodySize.height * strength
        )
    }

    /// Moves the face a little towards where it should be looking. Called every frame.
    func look(currentTime: TimeInterval, cursor: CGPoint) {
        // The cursor comes in screen coordinates, so the face has to be expressed in those too.
        guard !details.isHidden, let window = view?.window else { return }
        let face = window.convertPoint(toScreen: CGPoint(x: size.width / 2, y: bodyBase + bodyHeight * 0.47))
        var target = CGPoint.zero
        if visualState == .idle || visualState == .happy || visualState == .talking || visualState == .confused
            || visualState == .hungry || visualState == .bored {
            target = Self.lookOffset(cursor: cursor, face: face, bodySize: sprite.size)
        }
        if target == .zero, visualState == .idle {
            // Nobody nearby: every few seconds a short glance in a direction of its own.
            if currentTime >= nextGlanceAt {
                glance = CGPoint(x: CGFloat.random(in: -1...1), y: CGFloat.random(in: -0.4...0.6))
                glanceEndsAt = currentTime + Double.random(in: 0.5...1.1)
                nextGlanceAt = glanceEndsAt + Double.random(in: 2.5...6)
            }
            if currentTime >= glanceEndsAt { glance = .zero }
            target = CGPoint(x: glance.x * Self.lookRange.x * sprite.size.width,
                             y: glance.y * Self.lookRange.y * sprite.size.height)
        }
        // Ease towards it rather than snapping, whatever the frame rate: it settles in about a quarter of a second.
        let step = lastLookUpdate.map { min(max(currentTime - $0, 0), 0.1) } ?? 1.0 / 60
        lastLookUpdate = currentTime
        let blend = CGFloat(1 - pow(0.002, step))
        details.position = CGPoint(x: details.position.x + (target.x - details.position.x) * blend,
                                   y: details.position.y + (target.y - details.position.y) * blend)
    }

    public override func update(_ currentTime: TimeInterval) {
        updateJelly(currentTime: currentTime)
        look(currentTime: currentTime, cursor: NSEvent.mouseLocation)
        guard eyeVisibleStates.contains(visualState.rawValue),
              eyeTrackingConfig != nil,
              let window = view?.window,
              currentTime - lastGazeCheck >= 1.0 / 30.0 else { return }
        lastGazeCheck = currentTime
        let cursor = NSEvent.mouseLocation
        let eyeScreenCenter = CGPoint(x: window.frame.midX, y: window.frame.minY + window.frame.height * 0.63)
        let direction = Self.gazeDirection(
            delta: CGVector(dx: cursor.x - eyeScreenCenter.x, dy: cursor.y - eyeScreenCenter.y)
        )
        guard direction != currentGaze, currentTime - lastGazeChange >= 0.09 else { return }
        currentGaze = direction
        lastGazeChange = currentTime
        applyFrameTextures()
    }

    static func pupilOffset(delta: CGVector, maxOffset: CGSize) -> CGSize {
        let distance = hypot(delta.dx, delta.dy)
        guard distance > 0.001 else { return .zero }
        let strength = min(distance / 160, 1)
        return CGSize(
            width: (delta.dx / distance) * maxOffset.width * strength,
            height: (delta.dy / distance) * maxOffset.height * strength
        )
    }

    static func walkPose(progress: CGFloat, direction: CGFloat = 1) -> PetWalkPose {
        let normalizedProgress = progress - floor(progress)
        let phase = normalizedProgress * 2 * .pi
        let stepPulse = pow(sin(phase), 2)
        return PetWalkPose(
            // Mid-step the sprite leaves the ground, so a pet drawn with a lifted frame really hops.
            verticalOffset: stepPulse * 5.0,
            rotation: sin(phase) * 0.010 * direction,
            xScale: 1 + stepPulse * 0.004,
            yScale: 1 - stepPulse * 0.003
        )
    }

    private static func gazeDirection(delta: CGVector) -> GazeDirection {
        let distance = hypot(delta.dx, delta.dy)
        guard distance >= 48 else { return .center }
        let sector = (Int(round(atan2(delta.dy, delta.dx) / (.pi / 4))) + 8) % 8
        switch sector {
        case 0: return .right
        case 1: return .upRight
        case 2: return .up
        case 3: return .upLeft
        case 4: return .left
        case 5: return .downLeft
        case 6: return .down
        default: return .downRight
        }
    }

    public func isOpaque(at scenePoint: CGPoint) -> Bool {
        guard let character, !alphaMask.isEmpty else { return false }
        let local = sprite.convert(scenePoint, from: self)
        let u = (local.x + sprite.anchorPoint.x * sprite.size.width) / sprite.size.width
        let v = (local.y + sprite.anchorPoint.y * sprite.size.height) / sprite.size.height
        guard u >= 0, u < 1, v >= 0, v < 1 else { return false }

        // Slender characters can have large visual gaps between limbs and props.
        // Their optional core area makes the body dependable for menus and dragging.
        if let area = character.manifest.hitArea,
           u >= area.x, u <= area.x + area.width,
           v >= area.y, v <= area.y + area.height {
            return true
        }

        let columns = character.manifest.grid.columns
        let cellWidth = maskCellWidth
        let cellHeight = maskCellHeight
        let hitPadding = character.manifest.effectiveHitPadding
        let radiusX = max(Int(ceil(hitPadding / sprite.size.width * CGFloat(cellWidth))), 1)
        let radiusY = max(Int(ceil(hitPadding / sprite.size.height * CGFloat(cellHeight))), 1)

        // SpriteKit advances animated textures independently. Test the union of the
        // current state's frames so the visible pose and its clickable area never drift apart.
        let frameCount = columns * character.manifest.grid.rows
        let frameIndices = Set(character.manifest.frames(for: visualState)).filter {
            $0 >= 0 && $0 < frameCount
        }
        for frameIndex in frameIndices {
            let column = frameIndex % columns
            let topRow = frameIndex / columns
            // Row 0 of the mask is the top row, while v is measured from the sprite's bottom.
            let rowOrigin = topRow * cellHeight
            let pixelX = min(column * cellWidth + Int(u * CGFloat(cellWidth)), maskWidth - 1)
            let pixelY = min(rowOrigin + Int((1 - v) * CGFloat(cellHeight)), maskHeight - 1)
            let frameMinX = column * cellWidth
            let frameMaxX = frameMinX + cellWidth - 1
            let frameMinY = rowOrigin
            let frameMaxY = frameMinY + cellHeight - 1

            for y in max(pixelY - radiusY, frameMinY)...min(pixelY + radiusY, frameMaxY) {
                for x in max(pixelX - radiusX, frameMinX)...min(pixelX + radiusX, frameMaxX) {
                    let dx = CGFloat(x - pixelX) / CGFloat(radiusX)
                    let dy = CGFloat(y - pixelY) / CGFloat(radiusY)
                    guard dx * dx + dy * dy <= 1 else { continue }
                    if alphaMask[y * maskWidth + x] > 31 {
                        return true
                    }
                }
            }
        }
        return false
    }

    /// Draws the sheet into a small bitmap once, so that hit testing reads plain bytes instead of
    /// creating an `NSColor` for every pixel it checks, and without keeping a full-size copy of the sheet.
    private func buildAlphaMask(from image: NSImage, grid: PetGrid) {
        maskCellWidth = 96
        let cellAspect = (image.size.width / CGFloat(grid.columns)) / (image.size.height / CGFloat(grid.rows))
        maskCellHeight = max(1, Int((CGFloat(maskCellWidth) / cellAspect).rounded()))
        maskWidth = grid.columns * maskCellWidth
        maskHeight = grid.rows * maskCellHeight
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: maskWidth, pixelsHigh: maskHeight, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bitmapFormat: [], bytesPerRow: 0, bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
            alphaMask = []
            return
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSColor.clear.setFill()
        NSRect(x: 0, y: 0, width: maskWidth, height: maskHeight).fill()
        image.draw(
            in: NSRect(x: 0, y: 0, width: maskWidth, height: maskHeight),
            from: .zero, operation: .copy, fraction: 1, respectFlipped: false,
            hints: [.interpolation: NSImageInterpolation.high.rawValue]
        )
        NSGraphicsContext.restoreGraphicsState()

        var mask = [UInt8](repeating: 0, count: maskWidth * maskHeight)
        if let data = bitmap.bitmapData {
            let stride = bitmap.bytesPerRow
            for y in 0..<maskHeight {
                for x in 0..<maskWidth {
                    mask[y * maskWidth + x] = data[y * stride + x * 4 + 3]
                }
            }
        }
        alphaMask = mask
    }

    private func configureEyeTracking(_ config: EyeTrackingConfig?) {
        eyeTrackingConfig = config
        eyeVisibleStates = Set(config?.visibleStates ?? [])
    }

    private func applyFrameTextures() {
        guard let character, let sheetTexture else { return }
        let frameIndices = character.manifest.frames(for: visualState)
        let usesGaze = eyeVisibleStates.contains(visualState.rawValue)
        let textures = frameIndices.compactMap { index -> SKTexture? in
            if usesGaze, let config = eyeTrackingConfig {
                return makeGazeTexture(
                    index: index,
                    direction: currentGaze,
                    config: config,
                    manifest: character.manifest
                )
            }
            return makeTexture(index: index, manifest: character.manifest, sheet: sheetTexture)
        }
        guard !textures.isEmpty else { return }
        var frameDuration = character.manifest.frameDuration
        if visualState == .walkLeft || visualState == .walkRight {
            frameDuration = character.manifest.walkFrameDuration ?? frameDuration
        }
        let timePerFrame = max(frameDuration, 0.08)

        // Body and details animate in step: same cells, same timing, started in the same turn.
        if let detailsTexture {
            let detailTextures = frameIndices.compactMap { makeTexture(index: $0, manifest: character.manifest, sheet: detailsTexture) }
            if let first = detailTextures.first {
                details.removeAction(forKey: "frames")
                details.texture = first
                if detailTextures.count > 1 {
                    details.run(.repeatForever(SKAction.animate(with: detailTextures, timePerFrame: timePerFrame, resize: false, restore: false)), withKey: "frames")
                }
            }
        }

        sprite.removeAction(forKey: "frames")
        sprite.texture = textures[0]
        if textures.count > 1 {
            let animation = SKAction.animate(with: textures, timePerFrame: timePerFrame, resize: false, restore: false)
            sprite.run(.repeatForever(animation), withKey: "frames")
        }
    }

    private func makeGazeTexture(
        index: Int,
        direction: GazeDirection,
        config: EyeTrackingConfig,
        manifest: PetManifest
    ) -> SKTexture? {
        let key = GazeTextureKey(frame: index, direction: direction)
        if let cached = gazeTextureCache[key] { return cached }
        guard let source = sheetImage else { return nil }

        let count = manifest.grid.columns * manifest.grid.rows
        guard index >= 0, index < count else { return nil }
        let cellSize = CGSize(
            width: source.size.width / CGFloat(manifest.grid.columns),
            height: source.size.height / CGFloat(manifest.grid.rows)
        )
        let column = index % manifest.grid.columns
        let topRow = index / manifest.grid.columns
        let sourceRect = CGRect(
            x: CGFloat(column) * cellSize.width,
            y: source.size.height - CGFloat(topRow + 1) * cellSize.height,
            width: cellSize.width,
            height: cellSize.height
        )

        let composed = NSImage(size: cellSize)
        composed.lockFocus()
        guard let context = NSGraphicsContext.current else {
            composed.unlockFocus()
            return nil
        }
        let pixelArt = manifest.usesPixelArtFiltering
        context.imageInterpolation = pixelArt ? .none : .high
        context.shouldAntialias = !pixelArt
        NSColor.clear.setFill()
        NSRect(origin: .zero, size: cellSize).fill()
        source.draw(
            in: NSRect(origin: .zero, size: cellSize),
            from: sourceRect,
            operation: .copy,
            fraction: 1,
            respectFlipped: false,
            hints: [.interpolation: (pixelArt ? NSImageInterpolation.none : .high).rawValue]
        )

        moveOriginalPupil(
            source: source,
            sourceFrame: sourceRect,
            in: cellSize,
            center: config.leftEye,
            direction: direction,
            config: config,
            interpolation: pixelArt ? .none : .high
        )
        moveOriginalPupil(
            source: source,
            sourceFrame: sourceRect,
            in: cellSize,
            center: config.rightEye,
            direction: direction,
            config: config,
            interpolation: pixelArt ? .none : .high
        )
        composed.unlockFocus()

        let texture = SKTexture(image: composed)
        texture.filteringMode = filteringMode(for: manifest)
        gazeTextureCache[key] = texture
        return texture
    }

    private func moveOriginalPupil(
        source: NSImage,
        sourceFrame: CGRect,
        in cellSize: CGSize,
        center: PetPoint,
        direction: GazeDirection,
        config: EyeTrackingConfig,
        interpolation: NSImageInterpolation
    ) {
        let eyeCenter = CGPoint(x: center.x * cellSize.width, y: center.y * cellSize.height)
        let clearSize = CGSize(
            width: config.maskSize.x * cellSize.width,
            height: config.maskSize.y * cellSize.height
        )
        let pupilPatchSize = CGSize(
            width: config.pupilSize.x * cellSize.width,
            height: config.pupilSize.y * cellSize.height
        )
        let offset = CGPoint(
            x: direction.vector.dx * config.maxOffset.x * cellSize.width,
            y: direction.vector.dy * config.maxOffset.y * cellSize.height
        )
        let clearRect = centeredRect(at: eyeCenter, size: clearSize).integral
        let originalPupilPatch = centeredRect(at: eyeCenter, size: pupilPatchSize).integral
        NSColor.white.setFill()
        clearRect.fill()

        let sourcePatch = originalPupilPatch.offsetBy(dx: sourceFrame.minX, dy: sourceFrame.minY)
        let movedPatch = originalPupilPatch.offsetBy(dx: round(offset.x), dy: round(offset.y))
        source.draw(
            in: movedPatch,
            from: sourcePatch,
            operation: .copy,
            fraction: 1,
            respectFlipped: false,
            hints: [.interpolation: interpolation.rawValue]
        )
    }

    private func centeredRect(at center: CGPoint, size: CGSize) -> CGRect {
        CGRect(
            x: round(center.x - size.width / 2),
            y: round(center.y - size.height / 2),
            width: round(size.width),
            height: round(size.height)
        )
    }

    private func resetSpritePose() {
        // Keep the complete texture rectangle inside the transparent window.
        // The extra padding also protects feet during walk/rotation animations.
        sprite.position = CGPoint(
            x: size.width / 2,
            y: sprite.anchorPoint.y * sprite.size.height + spriteBottomPadding + lift
        )
        sprite.zRotation = 0
        sprite.xScale = 1
        sprite.yScale = 1
    }

    private func makeTexture(index: Int, manifest: PetManifest, sheet: SKTexture) -> SKTexture? {
        let count = manifest.grid.columns * manifest.grid.rows
        guard index >= 0, index < count else { return nil }
        let column = index % manifest.grid.columns
        let topRow = index / manifest.grid.columns
        let width = 1.0 / CGFloat(manifest.grid.columns)
        let height = 1.0 / CGFloat(manifest.grid.rows)
        let rect = CGRect(
            x: CGFloat(column) * width,
            y: 1.0 - CGFloat(topRow + 1) * height,
            width: width,
            height: height
        )
        let texture = SKTexture(rect: rect, in: sheet)
        texture.filteringMode = filteringMode(for: manifest)
        return texture
    }

    private func filteringMode(for manifest: PetManifest) -> SKTextureFilteringMode {
        manifest.usesPixelArtFiltering ? .nearest : .linear
    }
}
