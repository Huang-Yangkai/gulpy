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
    /// A body sheet as loaded from disk. The image is only kept while a custom colour is in use, to
    /// recolour quickly. There are two: the whole body, and the one with only what is mirrored on
    /// its surface, for when the body is drawn as glass (see "Glass" below).
    private struct BodySheet {
        let url: URL
        var image: CGImage?
        var texture: SKTexture?
    }
    private var bodySheet: BodySheet?
    private var glassSheet: BodySheet?
    private var detailsTexture: SKTexture?

    /// How much of the sheets' resolution is kept. They are drawn for the largest pet on a Retina
    /// screen, several times over what a small pet can show; the rest would sit in graphics memory
    /// for nothing.
    struct SheetDetail: Equatable {
        /// The share of the pixels that is kept, each way.
        let kept: CGFloat
        static let full = SheetDetail(kept: 1)

        /// The steps the sheets are kept at, as a share of their pixels each way. Each leaves a frame
        /// of the bundled sheets a whole number of pixels wide.
        static let steps: [CGFloat] = [0.25, 0.3125, 0.375, 0.5, 0.625, 0.75, 0.875]

        /// The least detail whose frames are still big enough for a frame `framePixels` device
        /// pixels wide, `fullFramePixels` being a frame of the sheet as stored. Up to 8 % short
        /// passes as big enough: the artwork is smooth, and measured against the best possible
        /// scaling, a frame 7 % short is under one level of 255 from it on average.
        static func fitting(framePixels: CGFloat, fullFramePixels: CGFloat) -> SheetDetail {
            for kept in steps where fullFramePixels * kept >= framePixels * 0.92 {
                return SheetDetail(kept: kept)
            }
            return .full
        }
    }
    /// The detail the sheets are loaded at: as much as the pet's present size can show.
    var detail = SheetDetail.full
    /// A frame of the stored sheets, in pixels.
    private var fullFramePixels: CGFloat = 0
    /// The sheet the body is drawn from just now.
    private var sheet: BodySheet? { isRefracting && glassSheet != nil ? glassSheet : bodySheet }
    /// Tells the window controller that something quick is about to move, so that it can raise the frame rate.
    public var onQuickMotion: ((TimeInterval) -> Void)?
    // Looking around: the face layer slides a little, towards the cursor when it is near, otherwise
    // in a glance of its own every few seconds.
    /// How far the face may slide, as a fraction of the body's width and height.
    static let lookRange = CGPoint(x: 0.035, y: 0.022)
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
    /// The empty room around the body standing at rest, on each side of the scene.
    var bodyInsets: NSEdgeInsets {
        guard sprite.size.height > 0 else { return NSEdgeInsets() }
        let left = size.width / 2 + sprite.size.width * (CGFloat(bodyRect.x) - sprite.anchorPoint.x)
        return NSEdgeInsets(top: max(size.height - bodyBase - bodyHeight, 0), left: max(left, 0),
                            bottom: max(bodyBase, 0), right: max(size.width - left - bodyWidth, 0))
    }
    /// One point of movement at the normal size, at the present size: hops, sways and the like are
    /// given in it, so that a pet twice the size hops twice as high and looks the same doing it.
    private var motionUnit: CGFloat { size.height / PetWindow.contentSize.height }

    public override init(size: CGSize) {
        usesSlime = Self.defaultUsesSlime
        super.init(size: size)
        if usesSlime {
            jelly = SlimeBody()
            addChild(poseProxy)
        }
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
        // Over the body, always: the view ignores sibling order, and at the same height the two
        // would be drawn in whatever order it pleased, now and then the body over the face.
        details.zPosition = 1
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
        let filtering = filteringMode(for: character.manifest)
        fullFramePixels = image.size.width / CGFloat(character.manifest.grid.columns)
        detail = SheetDetail.fitting(framePixels: fittedFrameSize.width * pixelsPerPoint, fullFramePixels: fullFramePixels)
        detailsTexture = character.detailsSheetURL.flatMap { Self.sheetTexture(from: $0, detail: detail, grid: character.manifest.grid) }
        detailsTexture?.filteringMode = filtering
        details.isHidden = detailsTexture == nil
        jelly.calmDown()
        lastJellyWindowOrigin = nil
        var whole = BodySheet(url: character.spriteSheetURL, image: nil, texture: nil)
        whole.texture = Self.bodyTexture(from: whole.url, tintedTo: bodyColor, baseHex: character.manifest.tintBaseColor,
                                        filtering: filtering, detail: detail, grid: character.manifest.grid, source: &whole.image)
        bodySheet = whole
        glassSheet = character.glassSheetURL.map { BodySheet(url: $0, image: nil, texture: nil) }
        // A pet that was glass stays glass if its artwork allows, and is drawn plain if it does not.
        let wasRefracting = isRefracting
        isRefracting = false
        // Eye tracking redraws parts of the sheet, so only packs that use it keep the full-size image.
        sheetImage = character.manifest.eyeTracking == nil ? nil : image
        gazeTextureCache.removeAll()
        currentGaze = .center
        buildAlphaMask(from: image, grid: character.manifest.grid)
        bodyOutlines = BodyOutlines(drawing: image, grid: character.manifest.grid)
        cellAspect = (image.size.width / CGFloat(character.manifest.grid.columns)) /
            (image.size.height / CGFloat(character.manifest.grid.rows))
        configureEyeTracking(character.manifest.eyeTracking)
        visualState = .idle
        setRefracting(wasRefracting)
        relayout()
    }

    /// How large a frame is drawn, in points. Room under the feet for the shadow, and the same
    /// amount of air above the head. A frame with margins around the body is drawn larger, so that
    /// the body itself keeps its size.
    private var fittedFrameSize: CGSize {
        let targetHeight = (size.height - spriteBottomPadding * 2) * frameScale
        return CGSize(width: targetHeight * cellAspect * (isStuffed ? 1.17 : 1), height: targetHeight * (isStuffed ? 1.06 : 1))
    }

    /// Whether it is round and full: drawn wider, whatever it does.
    private(set) var isStuffed = false
    func setStuffed(_ stuffed: Bool) {
        guard stuffed != isStuffed else { return }
        isStuffed = stuffed
        relayout()
        playWobble(intensity: 1)
    }

    /// Device pixels to a point where the pet is shown: 2 on a Retina screen.
    private var pixelsPerPoint: CGFloat {
        let scale = view?.window?.backingScaleFactor ?? 0
        return scale > 0 ? scale : (NSScreen.main?.backingScaleFactor ?? 2)
    }

    /// Fits the character to the scene's current size. Also called after the window is resized.
    public func relayout() {
        guard character != nil, sheet?.texture != nil else { return }
        sprite.size = fittedFrameSize
        details.size = sprite.size
        withSlime { $0.configure(body: CGRect(x: bodyRect.x, y: bodyRect.y, width: bodyRect.width, height: bodyRect.height),
                                 frame: sprite.size) }
        fitFace()
        fitDetail()
        layoutShadow()
        setState(visualState)
    }

    /// How much larger than drawn the face is shown. A small pet's eyes would be a few pixels across,
    /// too small to tell one look from another: below the normal size the face grows a little
    /// against the body, up to a fifth larger at half the size.
    static func faceScale(forSize relative: CGFloat) -> CGFloat {
        min(max(1 + (1 - relative) * 0.4, 1), 1.2)
    }

    private(set) var faceScale: CGFloat = 1
    /// Where the face is put so that it grows around its own middle rather than the feet.
    private var faceOffset = CGPoint.zero

    private func fitFace() {
        faceScale = Self.faceScale(forSize: motionUnit)
        details.setScale(faceScale)
        let anchor = sprite.anchorPoint
        let middle = CGPoint(x: (CGFloat(bodyRect.x + bodyRect.width / 2) - anchor.x) * sprite.size.width,
                             y: (CGFloat(bodyRect.y + bodyRect.height * 0.47) - anchor.y) * sprite.size.height)
        faceOffset = CGPoint(x: (1 - faceScale) * middle.x, y: (1 - faceScale) * middle.y)
        details.position = faceOffset
    }

    /// Loads the sheets again at the detail the present size calls for, if that has changed.
    private func fitDetail() {
        guard let character else { return }
        let wanted = SheetDetail.fitting(framePixels: sprite.size.width * pixelsPerPoint, fullFramePixels: fullFramePixels)
        guard wanted != detail else { return }
        detail = wanted
        // What is loaded is of the old detail.
        bodySheet?.image = nil
        glassSheet?.image = nil
        detailsTexture = character.detailsSheetURL.flatMap { Self.sheetTexture(from: $0, detail: detail, grid: character.manifest.grid) }
        detailsTexture?.filteringMode = filteringMode(for: character.manifest)
        reloadSheet()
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
        let work = DispatchWorkItem { [weak self] in self?.reloadSheet() }
        tintWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
    }

    /// How solid the pet is: 1 is fully opaque, lower values let the desktop show through.
    public func setOpacity(_ opacity: Double) {
        shadowOpacity = CGFloat(min(max(opacity, 0), 1))
        sprite.alpha = shadowOpacity
        shadowAnchor.alpha = shadowOpacity
    }

    /// Draws the sheet in use again, recoloured if a colour is set.
    private func reloadSheet() {
        guard let character, var sheet else { return }
        lastTintAt = CFAbsoluteTimeGetCurrent()
        sheet.texture = Self.bodyTexture(from: sheet.url, tintedTo: bodyColor, baseHex: character.manifest.tintBaseColor,
                                         filtering: filteringMode(for: character.manifest), detail: detail,
                                         grid: character.manifest.grid, source: &sheet.image)
        if isRefracting, glassSheet != nil {
            glassSheet = sheet
        } else {
            bodySheet = sheet
        }
        applyFrameTextures()
    }

    /// A sheet as loaded from disk, at `detail`, as a texture.
    private static func sheetTexture(from url: URL, detail: SheetDetail, grid: PetGrid) -> SKTexture? {
        CGImageSourceCreateWithURL(url as CFURL, nil)
            .flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
            .map { reduced($0, to: detail, grid: grid) }
            .map { SKTexture(cgImage: $0) }
    }

    /// A body sheet as a texture, recoloured when the pack allows it and a colour is set.
    /// `source` caches the sheet as loaded from disk, so that repeated recolouring skips the decoding.
    private static func bodyTexture(from url: URL, tintedTo color: NSColor?, baseHex: String?,
                                    filtering: SKTextureFilteringMode, detail: SheetDetail, grid: PetGrid,
                                    source: inout CGImage?) -> SKTexture? {
        if source == nil {
            source = CGImageSourceCreateWithURL(url as CFURL, nil)
                .flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
                .map { reduced($0, to: detail, grid: grid) }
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

    /// The image with only the share of its pixels that `detail` keeps. The frames of a sheet stay
    /// whole pixels wide and high, so that no frame shows an edge of its neighbour's.
    static func reduced(_ image: CGImage, to detail: SheetDetail, grid: PetGrid) -> CGImage {
        guard detail.kept < 1 else { return image }
        let columns = max(grid.columns, 1), rows = max(grid.rows, 1)
        let frame = CGSize(width: (CGFloat(image.width) * detail.kept / CGFloat(columns)).rounded(),
                           height: (CGFloat(image.height) * detail.kept / CGFloat(rows)).rounded())
        let width = Int(max(frame.width, 1)) * columns, height = Int(max(frame.height, 1)) * rows
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              var context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage() ?? image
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
        guard character != nil, sheet?.texture != nil else { return }
        visualState = state
        sprite.removeAllActions()
        poseProxy.removeAllActions()
        resetSpritePose()
        // Whatever the last look had going on its face ends with it.
        shownCell = nil
        eyesShutUntil = nil
        scriptedGlance = nil
        // The shadow follows along: faint and small while carried, otherwise on the ground.
        shadowSprite.removeAction(forKey: "shadow")
        if usesSlime {
            // The shadow follows the body's own height off the ground (`updateSlimeShadow`).
        } else if isCarried {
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
            // On the drawing itself even for the slime: too slight to bend the body visibly, and
            // the body can come to rest (and stop being worked out) while it breathes.
            sprite.run(.repeatForever(.sequence([inhale, exhale])), withKey: "breathing")
        case .walkLeft where usesSlime, .walkRight where usesSlime:
            // It gets about by hopping (`hop(by:)`): the body does the moving itself.
            break
        case .happy where usesSlime:
            // Bounces for joy: little hops on the spot.
            actor.run(.repeatForever(.sequence([
                .run { [weak self] in self?.withSlime { $0.startHop(dx: 0, height: 0.11) } },
                .wait(forDuration: 0.42),
            ])), withKey: "motion")
        case .walkLeft, .walkRight:
            let cycleDuration: TimeInterval = 0.60
            let direction: CGFloat = state == .walkLeft ? -1 : 1
            let restingPosition = sprite.position
            let hop = 5 * motionUnit
            let walkCycle = SKAction.customAction(withDuration: cycleDuration) { node, elapsedTime in
                let pose = Self.walkPose(
                    progress: elapsedTime / CGFloat(cycleDuration),
                    direction: direction,
                    hop: hop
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
            let up = SKAction.moveBy(x: 0, y: 9 * motionUnit, duration: 0.14)
            up.timingMode = .easeOut
            let down = SKAction.moveBy(x: 0, y: -9 * motionUnit, duration: 0.14)
            down.timingMode = .easeIn
            actor.run(.repeatForever(.sequence([up, down])), withKey: "motion")
        // The moods that go on and on move the drawing as a whole, even for the slime: bending
        // the body into them would keep it (and the glass's shape) being worked out every frame
        // for as long as the mood lasts.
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
            let reach = 3 * motionUnit
            let paw = SKAction.sequence([
                .moveBy(x: reach, y: 0, duration: 0.12),
                .moveBy(x: -reach, y: 0, duration: 0.12),
                .moveBy(x: reach, y: 0, duration: 0.12),
                .moveBy(x: -reach, y: 0, duration: 0.12),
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
        case .dizzy:
            // Reels from side to side, slower and further than when it is puzzled.
            let left = SKAction.rotate(toAngle: 0.07, duration: 0.42)
            let right = SKAction.rotate(toAngle: -0.07, duration: 0.42)
            for action in [left, right] { action.timingMode = .easeInEaseOut }
            sprite.run(.repeatForever(.sequence([left, right])), withKey: "motion")
        case .petted:
            // Leans into the hand: a slow, contented squish.
            let press = SKAction.scaleX(to: 1.035, y: 0.965, duration: 0.45)
            let rise = SKAction.scaleX(to: 1, y: 1, duration: 0.45)
            for action in [press, rise] { action.timingMode = .easeInEaseOut }
            sprite.run(.repeatForever(.sequence([press, rise])), withKey: "motion")
        case .annoyed:
            // A huffy little shake, then it sits there puffed up.
            let shake = SKAction.sequence([
                .rotate(toAngle: 0.05, duration: 0.05), .rotate(toAngle: -0.05, duration: 0.1),
                .rotate(toAngle: 0.04, duration: 0.09), .rotate(toAngle: -0.03, duration: 0.08),
                .rotate(toAngle: 0, duration: 0.06),
            ])
            actor.run(shake, withKey: "motion")
        case .yawning:
            // Stretches up with the yawn, and sinks back once it is out.
            let up = SKAction.scaleX(to: 0.97, y: 1.05, duration: 0.6)
            up.timingMode = .easeOut
            let down = SKAction.scaleX(to: 1, y: 1, duration: 0.45)
            down.timingMode = .easeInEaseOut
            actor.run(.sequence([up, .wait(forDuration: 0.5), down]), withKey: "motion")
        default:
            break
        }
        onVisualStateChange?(state)
    }

    /// The body sprite: for tests and for whoever needs to look at it.
    var body: SKSpriteNode { sprite }

    /// The body sheet as it is loaded just now, for tests: the same object for as long as it is not
    /// loaded again.
    var sheetTexture: SKTexture? { sheet?.texture }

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
    var jelly: any SoftBody = JellyField()
    /// Whether new scenes get the slime body (`SlimeBody`) instead of the jelly: set once, at launch.
    public static var defaultUsesSlime = false
    /// Whether this pet is a lump of slime (`SlimeBody`): it then gets about by hopping, is carried
    /// and thrown by its own physics, and its moods move it through its muscles instead of turning
    /// and scaling the drawing.
    public let usesSlime: Bool
    /// What the moods' movements are played on. For the jelly that is the drawing itself. For the
    /// slime it is this node, which is never drawn: each frame its scale and turning are handed to
    /// the body as muscles (`slimeMuscle`), so that the body bends into them rather than being
    /// turned and scaled as a stiff picture.
    private let poseProxy = SKNode()
    private var actor: SKNode { usesSlime ? poseProxy : sprite }
    /// Called when the slime has moved itself along the ground by this many points; returns how
    /// far the window could follow (less at the edge of the screen).
    public var onDrift: ((CGFloat) -> CGFloat)?
    private var landedAfterCarry: (() -> Void)?

    /// Does something to the slime body; nothing for the jelly.
    /// In place: taking it out of `jelly` and putting it back would copy all its particles.
    private func withSlime(_ change: (inout SlimeBody) -> Void) {
        _ = jelly.withSlime(change)
    }
    private var slime: SlimeBody? { jelly as? SlimeBody }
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
        shake = ShakeCounter()
        handVelocity = .zero
        jelly.hold(at: unitPoint(forWindow: windowPoint) ?? CGPoint(x: 0.5, y: 0.6))
        sprite.removeAction(forKey: "breathing")
        if visualState == .sleepy { sprite.removeAction(forKey: "motion") }
        landedAfterCarry = nil
        if usesSlime {
            // Lifted, it hangs from the hand by itself.
            onQuickMotion?(0.5)
            return
        }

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

    /// Whether it was shaken hard while it was held, the last time it was picked up: back and forth
    /// quickly, several times running.
    public var wasShakenHard: Bool { shake.mostTurns >= Self.dizzyingTurns }
    /// Turns in a row, each quick on the last, that leave the pet dizzy.
    static let dizzyingTurns = 4
    private var shake = ShakeCounter()
    /// How fast the hand holding the pet is moving, in points per second, smoothed over the last
    /// few frames: how hard it is thrown when let go.
    public private(set) var handVelocity = CGVector.zero

    /// Let go: it falls back onto the ground, which it lands on with a jolt. `landed` is called once
    /// it is down, unless it was picked up again before that.
    /// Without `throwing` it does not carry on with the hand's movement by itself.
    public func endCarry(throwing: Bool = true, landed: (() -> Void)? = nil) {
        guard isCarried else { return }
        isCarried = false
        if usesSlime {
            // It falls by itself, and carries on with the hand's movement: thrown, it flies and
            // slides along. A hand moving up only tosses it a little: the window does not follow.
            let height = max(bodyHeight, 1)
            let thrown = SIMD2(min(max(Double(handVelocity.dx / height) * Self.throwShare, -10), 10),
                               min(max(Double(handVelocity.dy / height) * Self.throwShare, -4), 2))
            let friction = glideFriction
            withSlime {
                $0.glideFriction = friction
                $0.release(velocity: throwing ? thrown : .zero)
            }
            landedAfterCarry = landed
            onQuickMotion?(2.5)
            return
        }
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
            landed?()
        }
        onQuickMotion?(fallTime + 1.4)
    }

    /// How much of the hand's speed a thrown slime keeps: a hand flicks faster than it means to throw.
    static let throwShare: Double = 0.55

    /// Hops `points` along the ground (0 on the spot), `height` body heights high. Returns whether
    /// it could: not while held, in the air, or just landed.
    @discardableResult
    public func hop(by points: CGFloat, height: Double = 0.14) -> Bool {
        guard let slime, slime.canHop, bodyHeight > 0 else { return false }
        withSlime { $0.startHop(dx: Double(points / bodyHeight), height: height) }
        onQuickMotion?(1.2)
        return true
    }

    /// Another one shoves it, to the right if `side` is above 0: it gives, from the side it is pushed on.
    public func push(towards side: CGFloat) {
        let unit = CGPoint(x: bodyRect.x + bodyRect.width * (side > 0 ? 0.12 : 0.88), y: bodyRect.y + bodyRect.height * 0.5)
        jelly.poke(at: unit, strength: 0.7)
        onQuickMotion?(0.8)
    }

    /// Knocked along the ground at this many body heights per second, to the right if above 0.
    func knock(by speed: Double, up: Double? = nil) {
        let friction = glideFriction
        withSlime {
            $0.glideFriction = friction
            $0.knock(by: SIMD2(speed, up ?? min(abs(speed) * 0.35, 2)))
        }
        onQuickMotion?(2)
    }

    /// How quickly the ground stops it when it has been thrown.
    var glideFriction: Double = 24

    /// How fast the slime is going along the ground, in body heights per second.
    var speedAlong: Double { slime?.speedAlong ?? 0 }
    /// How far its lowest point is off the ground, in points.
    var heightOffGround: CGFloat { CGFloat(slime?.heightOffGround ?? 0) * bodyHeight }

    /// Whether the slime is moving itself along: in the air, or sliding after a hop or a throw.
    public var isMovingByItself: Bool { slime.map { !$0.canHop || $0.isAirborne } ?? false }

    /// Looks the way it is going while it hops along; `nil` looks ahead again.
    public func look(towards side: CGFloat?) {
        scriptedGlance = side.map { CGPoint(x: $0, y: 0.05) }
    }

    /// The moods' movements, as muscles of the slime body: scaled is stretched or squashed, turned
    /// is leaning (with the base left where it is, the top goes further than a turn would take it).
    private func slimeMuscle() -> SlimeBody.Muscle {
        let height = max(bodyHeight, 1)
        return SlimeBody.Muscle(widen: Double(poseProxy.xScale), stretch: Double(poseProxy.yScale),
                                lean: Double(-poseProxy.zRotation * 1.8 + poseProxy.position.x / height))
    }

    /// The shadow under the slime: smaller and fainter the higher it is, wider when it is squashed.
    private func updateSlimeShadow(_ slime: SlimeBody) {
        let up = CGFloat(slime.heightOffGround)
        shadowSprite.xScale = CGFloat(slime.baseSpread) * max(1 - up * 0.9, 0.6)
        shadowSprite.yScale = max(1 - up * 0.9, 0.6)
        shadowSprite.alpha = max(1 - up * 1.6, 0.4)
    }

    /// Moves the window along by however far the slime has moved itself, and notices it landing.
    private func followSlime() {
        let height = bodyHeight
        guard let (drift, landedNow) = jelly.withSlime({ ($0.takeDrift(), $0.takeLanding()) }) else { return }
        let points = CGFloat(drift) * height
        if abs(points) > 0.001 {
            let moved = onDrift?(points) ?? 0
            // Stopped by the edge of the screen: it bounces off it.
            if abs(points - moved) > 0.5 { withSlime { $0.hitWall() } }
        }
        if let slime { updateSlimeShadow(slime) }
        if landedNow, !isCarried {
            onQuickMotion?(1.2)
            if let landed = landedAfterCarry {
                landedAfterCarry = nil
                landed()
            }
        }
    }

    // MARK: - Standing still

    /// It only breathes: how it stood, and when that has gone far enough to be seen.
    private struct Rest {
        let state: PetVisualState
        let children: Int
        let glance: CGPoint
        /// By `clock`.
        let until: TimeInterval
    }
    private var rest: Rest?
    /// Tests set their own.
    var clock: () -> TimeInterval = { CACurrentMediaTime() }
    /// Where the corners of the drawing and the face were at the last frame.
    private var lastPlaces: (at: TimeInterval, points: [CGPoint])?
    /// Whether every frame has to be drawn whatever it does itself, as when the glass shows a film
    /// of the screen.
    var drawsEveryFrame = false
    /// Between two frames nothing moves further than this, in points, while it stands still: a
    /// quarter of a pixel. Waiting that long for the next frame cannot be told from drawing more.
    static let unseenStep: CGFloat = 0.125
    static let longestWait: TimeInterval = 0.1

    /// Whether the next frame can wait: most of what a frame costs is not drawing it but handing it
    /// to the system, thirty times a second for every pet. Anything that happens ends it at once.
    func canWait() -> Bool {
        guard let rest, clock() < rest.until, rest.state == visualState, rest.children == children.count,
              !isCarried, !jelly.isActive, !watchesPointer, scriptedGlance == nil, eyesShutRequest == nil else { return false }
        // The breath alone moves the face a hair, and with it which way the pointer is.
        let glance = lookOffset(at: NSEvent.mouseLocation)
        return hypot(glance.x - rest.glance.x, glance.y - rest.glance.y) < Self.unseenStep
    }

    /// Works out, at the end of a frame, how long the next one can wait.
    private func seeHowStill(_ time: TimeInterval) {
        let box = CGRect(x: -sprite.anchorPoint.x * sprite.size.width, y: -sprite.anchorPoint.y * sprite.size.height,
                         width: sprite.size.width, height: sprite.size.height)
        let points = [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY), CGPoint(x: box.minX, y: box.maxY),
                      CGPoint(x: box.maxX, y: box.maxY), details.position].map { sprite.convert($0, to: self) }
        defer { lastPlaces = (time, points) }
        rest = nil
        guard !drawsEveryFrame, visualState == .idle, frameCells.count == 1, eyeTrackingConfig == nil, eyesShutUntil == nil,
              !isCarried, !jelly.isActive, belly.isStill, !sweats, let last = lastPlaces, time > last.at, time - last.at < 0.2 else { return }
        let moved = zip(points, last.points).map { hypot($0.x - $1.x, $0.y - $1.y) }
        // The face only ever goes one ordinary frame's way at a time (`step`), however long that was.
        var speed = max(moved.dropLast().max()! / CGFloat(time - last.at), moved.last! / CGFloat(min(time - last.at, 1.0 / 30)))
        // What is afloat in there bobs a little by itself.
        if !belly.isEmpty { speed += bodyHeight * 0.02 }
        let wait = min(Double(Self.unseenStep / max(speed, 0.001)), Self.longestWait)
        let glance = lookOffset(at: NSEvent.mouseLocation)
        // With no pointer to look at it glances about by itself: not later than it means to.
        let turns = glance == .zero ? (glanceEndsAt > time ? glanceEndsAt : max(nextGlanceAt, time)) : .infinity
        let soonest = min(time + wait, turns, nextBlinkAt ?? .infinity)
        rest = Rest(state: visualState, children: children.count, glance: glance, until: clock() + soonest - time)
    }

    private func lookOffset(at cursor: CGPoint) -> CGPoint {
        guard !details.isHidden, let window = view?.window else { return .zero }
        let face = window.convertPoint(toScreen: CGPoint(x: size.width / 2, y: bodyBase + bodyHeight * 0.47))
        return Self.lookOffset(cursor: cursor, face: face, bodySize: sprite.size)
    }

    /// The time since the last frame, for what goes by it. After a wait it is one frame's: whatever
    /// began meanwhile begins now, rather than being well on its way.
    private func step(since last: TimeInterval?, at time: TimeInterval) -> TimeInterval {
        last.map { min(max(time - $0, 0), rest == nil ? 0.1 : 1.0 / 30) } ?? 1.0 / 60
    }

    /// Runs the soft body for this frame: tells it how the window moved, lets it swing, and draws
    /// the shape it is in now.
    private func updateJelly(currentTime: TimeInterval) {
        guard let window = view?.window else { return }
        let step = step(since: lastJellyUpdate, at: currentTime)
        lastJellyUpdate = currentTime
        let origin = CGPoint(x: window.frame.minX, y: window.frame.minY)
        var speed: CGVector?
        if let previous = lastJellyWindowOrigin {
            // Points per second: the body feels changes in this, not the movement itself.
            speed = CGVector(dx: (origin.x - previous.x) / CGFloat(step), dy: (origin.y - previous.y) / CGFloat(step))
        }
        lastJellyWindowOrigin = origin
        if isCarried, let speed {
            shake.add(speed, at: currentTime)
            handVelocity = CGVector(dx: handVelocity.dx * 0.35 + speed.dx * 0.65, dy: handVelocity.dy * 0.35 + speed.dy * 0.65)
        }
        if usesSlime {
            // The muscles are set before the step, so that the step bends the body into them.
            withSlime { $0.muscle = slimeMuscle() }
        }
        jelly.advance(by: step, windowVelocity: speed, bodySize: sprite.size)
        if usesSlime { followSlime() }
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

    // MARK: - Speech

    /// Where a speech bubble points: a little patch just above the top of the body's head, in scene
    /// coordinates. The bubble's tail ends at the top edge of it, a little above the head, so that
    /// the bubble does not lie on the head's shoulders.
    public var speechAnchor: CGRect {
        let anchor = sprite.anchorPoint, width = sprite.size.width, height = sprite.size.height
        let head = CGPoint(x: (bodyRect.x + bodyRect.width / 2 - anchor.x) * width,
                            y: (bodyRect.y + bodyRect.height - anchor.y) * height)
        let top = sprite.convert(head, to: self)
        // Over the hat too, if it wears one.
        let hatHeight = hat == nil ? 0 : bodyHeight * SantaHat.height
        return CGRect(x: top.x - 15, y: top.y + hatHeight, width: 30, height: 6)
    }

    // MARK: - Glass

    /// Whether the body is drawn as real glass that refracts the desktop behind it. The glass
    /// itself is not drawn here but by `GlassRenderer`, in a view under this one; the scene then
    /// draws only what is mirrored on its surface, and the face.
    public private(set) var isRefracting = false
    /// Called at the end of every frame, with the body in the shape it is about to be drawn in.
    public var onFrame: (() -> Void)?
    /// The cells of the body's present cycle, and the face's to match.
    private var frameCells: [Int] = []
    private var faceFrames: [SKTexture] = []
    private var frameStartedAt: TimeInterval?
    private var secondsPerFrame: TimeInterval = 0.24
    /// Which frame of the cycle is on the body.
    public private(set) var frameIndex = 0
    /// The line round the body in each frame of the sheet, for when the system itself draws the glass.
    private var bodyOutlines: BodyOutlines?

    /// Whether the pet on screen can be drawn as glass at all: its artwork has to say how it bends light.
    public var canRefract: Bool { character?.canRefract ?? false }

    /// The pet on screen, for `GlassRenderer`, which needs the sheet that says how it bends light.
    public var currentCharacter: PetCharacter? { character }

    /// Draws the body as glass from now on, or as it is drawn in its sheet. Nothing happens for a
    /// pet whose artwork does not allow it.
    public func setRefracting(_ wanted: Bool) {
        guard wanted != isRefracting, !wanted || glassSheet != nil else { return }
        isRefracting = wanted
        // Only the sheet in use is kept: the other is loaded afresh when it is wanted.
        if wanted {
            bodySheet?.texture = nil
            bodySheet?.image = nil
        } else {
            glassSheet?.texture = nil
            glassSheet?.image = nil
        }
        reloadSheet()
    }

    /// Puts the body back into its resting shape at once.
    public func settleBody() {
        jelly.calmDown()
        applyWarp()
    }

    /// The colour of the glass: the one chosen, or the artwork's own.
    public var glassTint: NSColor? {
        bodyColor ?? character?.manifest.tintBaseColor.flatMap(NSColor.init(hex:))
    }

    /// What the glass needs to know to draw the body as it is now.
    public func glassPose() -> GlassPose? {
        guard isRefracting, let character, !frameCells.isEmpty else { return nil }
        // The frame's bottom-left corner in the scene, and what a frame's width and height come to
        // from there: the body may be breathing, turning or stretched at the time.
        let anchor = sprite.anchorPoint, width = sprite.size.width, height = sprite.size.height
        let corner = CGPoint(x: -anchor.x * width, y: -anchor.y * height)
        let origin = sprite.convert(corner, to: self)
        let right = sprite.convert(CGPoint(x: corner.x + width, y: corner.y), to: self)
        let top = sprite.convert(CGPoint(x: corner.x, y: corner.y + height), to: self)
        // The shape is read back from the sprite rather than from the soft body, so that the glass
        // is always in the very shape the body is drawn in: at rest that is the artwork's own.
        let grid = drawnGrid()
        return GlassPose(
            grid: grid,
            cell: currentCell,
            origin: origin,
            xAxis: CGVector(dx: right.x - origin.x, dy: right.y - origin.y),
            yAxis: CGVector(dx: top.x - origin.x, dy: top.y - origin.y),
            body: CGRect(x: bodyRect.x, y: bodyRect.y, width: bodyRect.width, height: bodyRect.height)
        )
    }

    /// The shape the body is drawn in: for each point of the grid, where it is and where it rests.
    private func drawnGrid() -> [SIMD4<Float>] {
        let warp = sprite.warpGeometry
        if let gridNow, gridNow.warp === warp { return gridNow.grid }
        let grid = readGrid()
        gridNow = (warp, grid)
        return grid
    }
    /// The same until the sprite is given another shape: the glass, the hat and the belly all ask for
    /// it, every frame.
    private var gridNow: (warp: SKWarpGeometry?, grid: [SIMD4<Float>])?

    private func readGrid() -> [SIMD4<Float>] {
        var grid: [SIMD4<Float>] = []
        if let warp = sprite.warpGeometry as? SKWarpGeometryGrid {
            for index in 0..<warp.vertexCount {
                let drawn = warp.destPosition(at: index), resting = warp.sourcePosition(at: index)
                grid.append(SIMD4(drawn.x, drawn.y, resting.x, resting.y))
            }
        } else {
            for row in 0...jelly.rows {
                for column in 0...jelly.columns {
                    let x = Float(column) / Float(jelly.columns), y = Float(row) / Float(jelly.rows)
                    grid.append(SIMD4(x, y, x, y))
                }
            }
        }
        return grid
    }

    // MARK: - Belly

    /// The files it has eaten, to be seen through the body.
    let belly = Belly()

    /// Gets ready to be fed. A pet that never eats has no belly in its scene at all.
    func openBelly() {
        if belly.root.parent == nil { addChild(belly.root) }
        belly.warmUp()
    }

    /// Takes in a file dropped at a point of the window. See `Belly`.
    func swallow(id: UUID, picture: CGImage?, atWindow point: CGPoint, eatenAt: Date, duration: TimeInterval, delay: TimeInterval = 0) {
        openBelly()
        belly.swallow(id: id, picture: picture, from: convertPoint(fromView: point), eatenAt: eatenAt, duration: duration, delay: delay)
    }

    /// Has a file in the belly that has been there for a while already.
    func hold(id: UUID, picture: CGImage?, eatenAt: Date, duration: TimeInterval) {
        openBelly()
        belly.hold(id: id, picture: picture, eatenAt: eatenAt, duration: duration)
    }

    // MARK: - Sweat

    private var nextDropAt: TimeInterval?
    /// Whether it is hot from hard work: now and then a drop runs down its forehead.
    var sweats = false { didSet { if !sweats { nextDropAt = nil } } }
    private static let dropTexture: SKTexture? = symbolImage("drop.fill", color: NSColor(hex: "#8FD6FF")!).map { SKTexture(cgImage: $0) }

    private func updateSweat(_ time: TimeInterval) {
        guard sweats, sprite.size.width > 0 else { return }
        guard let next = nextDropAt else { return nextDropAt = time + 0.6 }
        guard time >= next else { return }
        nextDropAt = time + .random(in: 3.5...7)
        let drop = SKSpriteNode(texture: Self.dropTexture)
        let side: CGFloat = Bool.random() ? 1 : -1, size = bodyHeight * 0.17
        drop.size = CGSize(width: size, height: size)
        drop.zPosition = 1.4
        drop.alpha = 0
        addChild(drop)
        let time = 1.7
        drop.run(.sequence([.group([
            .customAction(withDuration: time) { [weak self] node, elapsed in
                guard let self else { return }
                // Down over the brow, slow at first, along with the body.
                let t = elapsed / CGFloat(time)
                node.position = self.bodyPoints()(CGPoint(x: side * (0.36 + 0.10 * t), y: 0.72 - 0.34 * t * t))
            },
            .sequence([.fadeAlpha(to: 0.95, duration: 0.25), .wait(forDuration: time - 0.6), .fadeOut(withDuration: 0.35)]),
        ]), .removeFromParent()]))
    }

    // MARK: - In its mouth

    private var held: SKSpriteNode?
    private static let mouth = CGPoint(x: 0.02, y: 0.20)

    /// Has something in its mouth, to be seen; `nil` for nothing any more.
    func holdInMouth(_ picture: CGImage?) {
        held?.run(.sequence([.group([.fadeOut(withDuration: 0.18), .scale(by: 0.7, duration: 0.18)]), .removeFromParent()]))
        held = nil
        guard let picture else { return }
        let node = SKSpriteNode(texture: SKTexture(cgImage: picture))
        // In front of the face, under the hat.
        node.zPosition = 1.5
        node.alpha = 0
        node.run(.fadeIn(withDuration: 0.2))
        addChild(node)
        held = node
        updateHeld()
    }

    private func updateHeld() {
        guard let held, sprite.size.width > 0, sprite.size.height > 0 else { return }
        held.position = bodyPoints()(Self.mouth)
        held.zRotation = sprite.zRotation - 0.14
        let side = bodyHeight * 0.44
        held.size = CGSize(width: side, height: side)
    }

    /// Where its mouth is, in its window.
    var mouthInWindow: CGPoint { convertPoint(toView: bodyPoints()(Self.mouth)) }

    // MARK: - Hat

    private var hat: SKSpriteNode?

    /// Puts a Santa hat on it, or takes it off.
    func setWearsHat(_ wears: Bool) {
        guard wears != (hat != nil) else { return }
        hat?.removeFromParent()
        hat = nil
        guard wears else { return }
        let node = SKSpriteNode(texture: SantaHat.texture)
        node.anchorPoint = SantaHat.anchor
        // Over the face, under the hearts that rise.
        node.zPosition = 2
        addChild(node)
        hat = node
    }

    /// Keeps it on the head, however the body bends.
    private func updateHat() {
        guard let hat, sprite.size.width > 0, sprite.size.height > 0 else { return }
        let point = bodyPoints(), head = headShare
        let top = point(CGPoint(x: 0.10, y: 0.955 * head)), below = point(CGPoint(x: 0.08, y: 0.70 * head))
        hat.position = top
        hat.zRotation = atan2(top.y - below.y, top.x - below.x) - .pi / 2 - 0.10
        let side = SantaHat.width * bodyHeight
        hat.size = CGSize(width: side, height: side)
        hat.alpha = 0.45 + 0.55 * shadowOpacity
    }

    /// How high the head is in the picture shown now, as a share of the body's usual height: some
    /// looks are drawn lower, such as asleep.
    var headShare: CGFloat {
        let cell = currentCell
        guard bodyRect.height > 0, let frames = bodyOutlines?.frames, frames.indices.contains(cell),
              let top = frames[cell].map(\.y).max() else { return 1 }
        return (top - CGFloat(bodyRect.y)) / CGFloat(bodyRect.height)
    }

    /// Scene coordinates of points of the body as it is bent this frame: x from its middle and y from
    /// its base, both in body heights.
    private func bodyPoints() -> (CGPoint) -> CGPoint {
        let grid = drawnGrid(), anchor = sprite.anchorPoint, frame = sprite.size
        let middle = CGFloat(bodyRect.x + bodyRect.width / 2), base = CGFloat(bodyRect.y)
        return { [self] point in
            let unit = CGPoint(x: middle + point.x * bodyHeight / frame.width, y: base + point.y * bodyHeight / frame.height)
            let drawn = BodyOutlines.moved(unit, through: grid, columns: jelly.columns, rows: jelly.rows)
            return sprite.convert(CGPoint(x: (drawn.x - anchor.x) * frame.width, y: (drawn.y - anchor.y) * frame.height), to: self)
        }
    }

    private func updateBelly(_ currentTime: TimeInterval) {
        guard !belly.isQuiet, sprite.size.width > 0, sprite.size.height > 0 else { return }
        // Solid enough to be made out even in a pet that is nearly clear.
        belly.root.alpha = 0.45 + 0.55 * shadowOpacity
        belly.update(currentTime, place: Belly.Place(
            point: bodyPoints(),
            bodyHeight: bodyHeight,
            angle: sprite.zRotation,
            windowOrigin: view?.window?.frame.origin ?? .zero,
            tint: glassTint ?? .white
        ))
    }

    /// Frame points to scene points: a straight-on change of place, size and turning.
    public struct OutlinePlacement: Equatable {
        public let origin: CGPoint
        public let xAxis: CGPoint
        public let yAxis: CGPoint

        public init(origin: CGPoint, xAxis: CGPoint, yAxis: CGPoint) {
            self.origin = origin
            self.xAxis = xAxis
            self.yAxis = yAxis
        }

        /// Where a point of the frame is drawn.
        public func scenePoint(_ point: CGPoint) -> CGPoint {
            CGPoint(x: origin.x + point.x * xAxis.x + point.y * yAxis.x,
                    y: origin.y + point.x * xAxis.y + point.y * yAxis.y)
        }
    }

    /// The body's outline this frame, for the system's own glass (`SystemGlassBody`) to be cut to.
    public struct BodyOutline {
        /// Points round the body in its present frame, as many every frame and each answering to the
        /// one in the same place on another frame, in frame units: 0…1 from the frame's bottom-left
        /// corner, y up. The soft body's shape is in them; the sprite's own place, turning and scale
        /// are not, so that they only change when the frame does or the body is soft.
        public let points: [CGPoint]
        /// The same line drawn in from the rim by `rim`, as far as it goes, and bent by the soft body
        /// along with `points`. Empty when no rim was asked for.
        public let inner: [CGPoint]
        /// Frame units to scene points, for the sprite as it is placed this very frame.
        public let now: OutlinePlacement
        /// The same for the sprite at rest, where `relayout` puts it: the glass's shape is laid out
        /// by this one, and only carried along by how the two differ.
        public let rest: OutlinePlacement
    }

    /// `rim`, in frame units of height, has the outline drawn in from the edge by that much as well.
    public func bodyOutline(rim: CGFloat? = nil) -> BodyOutline? {
        guard let pose = glassPose(), let outlines = bodyOutlines else { return nil }
        let cell = currentCell
        guard cell >= 0, cell < outlines.frames.count else { return nil }
        let frame = fittedFrameSize
        func carried(_ point: CGPoint) -> CGPoint {
            BodyOutlines.moved(point, through: pose.grid, columns: jelly.columns, rows: jelly.rows)
        }
        let points = outlines.frames[cell].map(carried)
        let inner = rim.map { BodyOutlines.inside(outlines.frames[cell], by: $0 * frame.height / frame.width).map(carried) } ?? []
        // What a frame comes to at rest is taken from the window's size, not from the sprite: the
        // sprite's own size is not still while it breathes, and the shape has to be. At rest the
        // frame's bottom edge lies where the pet stands (`resetSpritePose`).
        let anchor = sprite.anchorPoint
        return BodyOutline(
            points: points,
            inner: inner,
            now: OutlinePlacement(origin: pose.origin, xAxis: CGPoint(x: pose.xAxis.dx, y: pose.xAxis.dy),
                                  yAxis: CGPoint(x: pose.yAxis.dx, y: pose.yAxis.dy)),
            rest: OutlinePlacement(origin: CGPoint(x: size.width / 2 - anchor.x * frame.width, y: spriteBottomPadding),
                                   xAxis: CGPoint(x: frame.width, y: 0), yAxis: CGPoint(x: 0, y: frame.height))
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
    static func lookOffset(cursor: CGPoint, face: CGPoint, bodySize: CGSize, reach: CGFloat = 280) -> CGPoint {
        let center = face
        let delta = CGVector(dx: cursor.x - center.x, dy: cursor.y - center.y)
        let distance = hypot(delta.dx, delta.dy)
        guard distance > 12 else { return .zero }
        // Turns further away the farther the cursor is, up to a point; past its reach it looks ahead again.
        let strength = min(distance / 90, 1) * (distance <= reach ? 1 : max(0, 1 - (distance - reach) / 120))
        guard strength > 0 else { return .zero }
        return CGPoint(
            x: delta.dx / distance * lookRange.x * bodySize.width * strength,
            y: delta.dy / distance * lookRange.y * bodySize.height * strength
        )
    }

    /// Whether it keeps its eyes on the pointer, however far off: there is a file on it.
    var watchesPointer = false

    /// Moves the face a little towards where it should be looking. Called every frame.
    func look(currentTime: TimeInterval, cursor: CGPoint) {
        // The cursor comes in screen coordinates, so the face has to be expressed in those too.
        guard !details.isHidden, let window = view?.window else { return }
        let face = window.convertPoint(toScreen: CGPoint(x: size.width / 2, y: bodyBase + bodyHeight * 0.47))
        var target = CGPoint.zero
        if let scriptedGlance {
            target = CGPoint(x: scriptedGlance.x * Self.lookRange.x * 1.2 * sprite.size.width,
                             y: scriptedGlance.y * Self.lookRange.y * sprite.size.height)
        } else if watchesPointer {
            // It has eyes for nothing else, and follows it as far as it can turn.
            target = Self.lookOffset(cursor: cursor, face: face, bodySize: sprite.size, reach: .infinity)
            target = CGPoint(x: target.x * 1.3, y: target.y * 1.3)
        } else if visualState == .idle || visualState == .happy || visualState == .talking || visualState == .confused
            || visualState == .hungry || visualState == .bored || visualState == .carried || visualState == .annoyed {
            target = Self.lookOffset(cursor: cursor, face: face, bodySize: sprite.size)
        }
        if target == .zero, scriptedGlance == nil, visualState == .idle {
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
        let step = step(since: lastLookUpdate, at: currentTime)
        lastLookUpdate = currentTime
        let blend = CGFloat(1 - pow(0.002, step))
        target = CGPoint(x: target.x + faceOffset.x, y: target.y + faceOffset.y)
        details.position = CGPoint(x: details.position.x + (target.x - details.position.x) * blend,
                                   y: details.position.y + (target.y - details.position.y) * blend)
    }

    public override func update(_ currentTime: TimeInterval) {
        stepFrames(currentTime)
        updateBlink(currentTime)
        updateJelly(currentTime: currentTime)
        look(currentTime: currentTime, cursor: NSEvent.mouseLocation)
        updateBelly(currentTime)
        updateHat()
        updateHeld()
        updateSweat(currentTime)
        onFrame?()
        seeHowStill(currentTime)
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

    /// `hop` is how high it leaves the ground mid-step, in points.
    static func walkPose(progress: CGFloat, direction: CGFloat = 1, hop: CGFloat = 5) -> PetWalkPose {
        let normalizedProgress = progress - floor(progress)
        let phase = normalizedProgress * 2 * .pi
        let stepPulse = pow(sin(phase), 2)
        return PetWalkPose(
            // Mid-step the sprite leaves the ground, so a pet drawn with a lifted frame really hops.
            verticalOffset: stepPulse * hop,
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
        guard let character, let sheetTexture = sheet?.texture else { return }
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
        var faceTextures: [SKTexture] = []
        if let detailsTexture {
            faceTextures = frameIndices.compactMap { makeTexture(index: $0, manifest: character.manifest, sheet: detailsTexture) }
        }
        sprite.removeAction(forKey: "frames")
        details.removeAction(forKey: "frames")
        frameCells = frameIndices
        faceFrames = faceTextures
        secondsPerFrame = timePerFrame
        frameStartedAt = nil
        showFrame(0)

        // Drawn as it is, SpriteKit is left to change the frames in its own time. As glass, they
        // are changed by hand (`stepFrames`), so that the glass under the body is always of the
        // same frame as the body.
        guard !isRefracting else { return }
        if faceFrames.count > 1 {
            details.run(.repeatForever(SKAction.animate(with: faceFrames, timePerFrame: timePerFrame, resize: false, restore: false)), withKey: "frames")
        }
        if textures.count > 1 {
            let animation = SKAction.animate(with: textures, timePerFrame: timePerFrame, resize: false, restore: false)
            sprite.run(.repeatForever(animation), withKey: "frames")
        }
    }

    /// Puts frame number `index` of the present cycle on the body and on the face.
    private func showFrame(_ index: Int) {
        guard let character, let texture = sheet?.texture, !frameCells.isEmpty else { return }
        frameIndex = ((index % frameCells.count) + frameCells.count) % frameCells.count
        sprite.texture = makeTexture(index: currentCell, manifest: character.manifest, sheet: texture)
        if let shownCell, let detailsTexture {
            details.texture = makeTexture(index: shownCell, manifest: character.manifest, sheet: detailsTexture)
        } else if !faceFrames.isEmpty {
            details.texture = faceFrames[frameIndex % faceFrames.count]
        }
    }

    /// The cell on the body just now: the cycle's, unless the eyes are shut for a moment.
    private var currentCell: Int { shownCell ?? frameCells[frameIndex] }

    // MARK: - Blinking

    /// A cell shown in place of the cycle's: the one with the eyes shut, while they are.
    private var shownCell: Int?
    /// When the eyes open again, while they are shut.
    private var eyesShutUntil: TimeInterval?
    private var nextBlinkAt: TimeInterval?
    /// Eyes to be shut for this long from the next frame on, asked for between frames.
    private var eyesShutRequest: TimeInterval?
    /// Whether the eyes are shut just now, in a blink or otherwise.
    public var eyesAreShut: Bool { shownCell != nil }

    /// Shuts the eyes for a while, as while stretching. Only a pet whose artwork has a blink can,
    /// and only while it is idle.
    public func shutEyes(for duration: TimeInterval) {
        eyesShutRequest = duration
    }

    /// Opens and shuts the eyes now and then, at moments of its own rather than on a beat: every
    /// two to six seconds, a quick blink, now and then two in a row.
    private func updateBlink(_ now: TimeInterval) {
        guard let blink = character?.manifest.blinkFrame, visualState == .idle, frameCells.count == 1 else {
            eyesShutRequest = nil
            return
        }
        if let request = eyesShutRequest {
            eyesShutRequest = nil
            shut(blink, until: now + request)
            return
        }
        if let until = eyesShutUntil {
            guard now >= until else { return }
            eyesShutUntil = nil
            shownCell = nil
            showFrame(frameIndex)
            nextBlinkAt = now + (Double.random(in: 0..<1) < 0.18 ? Double.random(in: 0.14...0.22) : Double.random(in: 2...6))
            return
        }
        guard let next = nextBlinkAt else {
            nextBlinkAt = now + Double.random(in: 1.5...4)
            return
        }
        if now >= next { shut(blink, until: now + Self.blinkTime) }
    }

    /// How long the eyes stay shut in a blink.
    static let blinkTime: TimeInterval = 0.11

    private func shut(_ cell: Int, until time: TimeInterval) {
        shownCell = cell
        eyesShutUntil = time
        showFrame(frameIndex)
    }

    // MARK: - Small things it does

    /// The face's glance while it looks around (`lookAround`), in units of its reach; `nil` otherwise.
    private var scriptedGlance: CGPoint?

    /// Looks to one side, then the other, leaning a little each way, and back ahead.
    public func lookAround(duration: TimeInterval = 2.4) {
        let side: CGFloat = Bool.random() ? 1 : -1
        let lean: CGFloat = 0.035
        func glance(_ x: CGFloat?) -> SKAction {
            .run { [weak self] in self?.scriptedGlance = x.map { CGPoint(x: $0, y: 0.15) } }
        }
        func turn(to angle: CGFloat, _ time: TimeInterval) -> SKAction {
            let action = SKAction.rotate(toAngle: angle, duration: time)
            action.timingMode = .easeInEaseOut
            return action
        }
        let leg = max(duration - 1.05, 0.4) / 2
        // A sway or a fidget of the present look would fight the leaning.
        sprite.removeAction(forKey: "motion")
        actor.removeAction(forKey: "motion")
        if usesSlime {
            // The mood's sway leaves off where it was; the slime leans by bending instead.
            let upright = SKAction.group([.rotate(toAngle: 0, duration: 0.3), .scale(to: 1, duration: 0.3), .moveTo(x: size.width / 2, duration: 0.3)])
            upright.timingMode = .easeInEaseOut
            sprite.run(upright, withKey: "motion")
        }
        actor.run(.sequence([
            glance(side), turn(to: -side * lean, 0.3), .wait(forDuration: leg),
            glance(-side), turn(to: side * lean, 0.45), .wait(forDuration: leg),
            glance(nil), turn(to: 0, 0.3),
        ]), withKey: "lookAround")
    }

    /// Stretches up tall with the eyes shut, holds it, and lets go with a wobble. Returns how long
    /// it takes.
    @discardableResult
    public func stretch() -> TimeInterval {
        sprite.removeAction(forKey: "breathing")
        let up = SKAction.scaleX(to: 0.9, y: 1.13, duration: 0.55)
        up.timingMode = .easeOut
        let down = SKAction.scaleX(to: 1, y: 1, duration: 0.12)
        down.timingMode = .easeIn
        let wobble = SKAction.run { [weak self] in self?.playWobble(intensity: 0.75) }
        actor.run(.sequence([up, .wait(forDuration: 0.45), down, wobble]), withKey: "stretch")
        shutEyes(for: 1.0)
        onQuickMotion?(1.2)
        return 2.0
    }

    /// Sinks down with a sigh and slowly rises again, for a pet that is not doing so well. Returns
    /// how long it takes.
    @discardableResult
    public func sigh() -> TimeInterval {
        sprite.removeAction(forKey: "breathing")
        let sink = SKAction.scaleX(to: 1.06, y: 0.92, duration: 0.7)
        let rise = SKAction.scaleX(to: 1, y: 1, duration: 0.9)
        for action in [sink, rise] { action.timingMode = .easeInEaseOut }
        actor.run(.sequence([sink, .wait(forDuration: 0.3), rise]), withKey: "sigh")
        return 1.9
    }

    /// A hand stroking over the body at `windowPoint`: it gives a little under it.
    public func stroke(at windowPoint: CGPoint) {
        guard let unit = unitPoint(forWindow: windowPoint) else { return }
        jelly.poke(at: unit, strength: 1.1)
        onQuickMotion?(1.0)
    }

    /// Moves the body and the face on to the frame their cycle has reached, if it is a new one.
    private func stepFrames(_ currentTime: TimeInterval) {
        guard isRefracting, frameCells.count > 1 else { return }
        if let started = frameStartedAt {
            showFrame(Int((currentTime - started) / secondsPerFrame))
        } else {
            frameStartedAt = currentTime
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
        poseProxy.position = .zero
        poseProxy.zRotation = 0
        poseProxy.setScale(1)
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
