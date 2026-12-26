import CoreGraphics
import SpriteKit
import XCTest
@testable import DesktopPet

// Derived from OceanPet (MIT); see THIRD_PARTY_NOTICES.md.
final class PetBehaviorTests: XCTestCase {
    @MainActor
    func testPupilOffsetFollowsDirectionAndStaysInEye() {
        let right = PetScene.pupilOffset(
            delta: CGVector(dx: 800, dy: 0),
            maxOffset: CGSize(width: 5, height: 4)
        )
        XCTAssertEqual(right.width, 5, accuracy: 0.001)
        XCTAssertEqual(right.height, 0, accuracy: 0.001)

        let upperLeft = PetScene.pupilOffset(
            delta: CGVector(dx: -400, dy: 400),
            maxOffset: CGSize(width: 5, height: 4)
        )
        XCTAssertLessThan(upperLeft.width, 0)
        XCTAssertGreaterThan(upperLeft.height, 0)
        XCTAssertLessThanOrEqual(abs(upperLeft.width), 5)
        XCTAssertLessThanOrEqual(abs(upperLeft.height), 4)
    }

    @MainActor
    func testWalkPoseLoopsContinuouslyWithoutASettlePause() {
        let start = PetScene.walkPose(progress: 0)
        let end = PetScene.walkPose(progress: 1)
        XCTAssertEqual(start.verticalOffset, end.verticalOffset, accuracy: 0.0001)
        XCTAssertEqual(start.rotation, end.rotation, accuracy: 0.0001)
        XCTAssertEqual(start.xScale, end.xScale, accuracy: 0.0001)
        XCTAssertEqual(start.yScale, end.yScale, accuracy: 0.0001)

        let firstStep = PetScene.walkPose(progress: 0.25)
        let oppositeStep = PetScene.walkPose(progress: 0.75)
        XCTAssertGreaterThan(firstStep.verticalOffset, 1)
        XCTAssertEqual(firstStep.verticalOffset, oppositeStep.verticalOffset, accuracy: 0.0001)
        XCTAssertEqual(firstStep.rotation, -oppositeStep.rotation, accuracy: 0.0001)
        XCTAssertLessThan(abs(firstStep.rotation), 0.02)
    }

    @MainActor
    func testRoamingTargetStaysNearHomeAndInsideScreen() {
        let home = CGPoint(x: 500, y: 300)
        let target = PetWindowController.boundedRoamTarget(
            home: home,
            requestedOffset: CGVector(dx: 900, dy: -900),
            visibleFrame: CGRect(x: 0, y: 90, width: 1200, height: 750),
            windowSize: CGSize(width: 210, height: 230)
        )
        XCTAssertEqual(target.x, home.x + 160, accuracy: 0.001)
        XCTAssertEqual(target.y, home.y, accuracy: 0.001)

        let edgeTarget = PetWindowController.boundedRoamTarget(
            home: CGPoint(x: 1080, y: 700),
            requestedOffset: CGVector(dx: 160, dy: 45),
            visibleFrame: CGRect(x: 0, y: 90, width: 1200, height: 750),
            windowSize: CGSize(width: 210, height: 230)
        )
        XCTAssertLessThanOrEqual(edgeTarget.x + 210, 1200)
        XCTAssertLessThanOrEqual(edgeTarget.y + 230, 840)
    }

    /// It is the body, not the see-through window around it, that stops at the edges of the screen.
    @MainActor
    func testTheBodyItselfReachesEveryEdgeOfTheScreen() throws {
        let controller = try PetWindowController(character: try XCTUnwrap(CharacterStore().active))
        let window = controller.window
        let visible = try XCTUnwrap(NSScreen.main?.visibleFrame)
        func body() -> CGRect {
            let insets = window.bodyInsets, frame = window.frame
            return CGRect(x: frame.minX + insets.left, y: frame.minY + insets.bottom,
                          width: frame.width - insets.left - insets.right, height: frame.height - insets.top - insets.bottom)
        }
        XCTAssertGreaterThan(window.bodyInsets.left, 5)
        XCTAssertGreaterThan(window.bodyInsets.bottom, 5)

        window.setFrameOrigin(NSPoint(x: visible.minX - 90, y: visible.minY - 50))
        XCTAssertEqual(body().minX, visible.minX, accuracy: 1)
        XCTAssertEqual(body().minY, visible.minY, accuracy: 1)
        window.setFrameOrigin(NSPoint(x: visible.maxX - window.frame.width + 90, y: visible.maxY - window.frame.height + 20))
        XCTAssertEqual(body().maxX, visible.maxX, accuracy: 1)
        window.setFrameOrigin(NSPoint(x: visible.midX, y: visible.maxY - window.frame.height + window.bodyInsets.top))
        XCTAssertEqual(body().maxY, visible.maxY, accuracy: 1)
    }

    @MainActor
    func testRoamingAcceleratesAndStopsWithoutOvershooting() {
        var origin = CGPoint(x: 100, y: 100)
        var velocity = CGVector.zero
        let target = CGPoint(x: 220, y: 120)
        var speeds: [CGFloat] = []
        var reachedTarget = false

        for _ in 0..<600 {
            let step = PetWindowController.nextRoamStep(
                origin: origin,
                velocity: velocity,
                target: target,
                deltaTime: 1.0 / 60.0
            )
            origin = step.origin
            velocity = step.velocity
            speeds.append(hypot(velocity.dx, velocity.dy))
            if step.reachedTarget {
                reachedTarget = true
                break
            }
        }

        XCTAssertTrue(reachedTarget)
        XCTAssertEqual(origin.x, target.x, accuracy: 0.001)
        XCTAssertEqual(origin.y, target.y, accuracy: 0.001)
        XCTAssertEqual(velocity.dx, 0, accuracy: 0.001)
        XCTAssertEqual(velocity.dy, 0, accuracy: 0.001)
        XCTAssertGreaterThan(speeds[4], speeds[0])
    }

    @MainActor
    func testPixelHitTestingDistinguishesBodyFromTransparentArea() throws {
        let store = CharacterStore()
        let character = try XCTUnwrap(store.active)
        let scene = PetScene(size: PetWindow.contentSize)
        try scene.apply(character: character)

        // Two things stand in the scene: the ground shadow and the body sprite, which in turn
        // carries one child, the details layer (face, blush, highlights).
        XCTAssertEqual(scene.children.count, 2)
        XCTAssertEqual(scene.body.children.count, 1)

        // The jelly stands in the lower half of its cell.
        XCTAssertTrue(scene.isOpaque(at: CGPoint(x: 105, y: 85)), "middle of the body")
        XCTAssertTrue(scene.isOpaque(at: CGPoint(x: 105, y: 42)), "near its base")
        XCTAssertFalse(scene.isOpaque(at: CGPoint(x: 105, y: 150)), "clear air above it")
        XCTAssertFalse(scene.isOpaque(at: CGPoint(x: 30, y: 85)), "beside it, at body height")
        XCTAssertFalse(scene.isOpaque(at: CGPoint(x: 34, y: 185)), "top-left corner")
        XCTAssertFalse(scene.isOpaque(at: CGPoint(x: 5, y: 225)), "outside the sprite")
    }

    @MainActor
    func testHitTestingFollowsTheFramesOfTheCurrentState() throws {
        let store = CharacterStore()
        let character = try XCTUnwrap(store.active)
        let scene = PetScene(size: PetWindow.contentSize)
        try scene.apply(character: character)

        // Sleepy and confused are drawn in the bottom row of the sheet, hungry and bored too.
        // If the sheet were sampled from the wrong row, these states would stop being clickable.
        for state in [PetVisualState.walkLeft, .walkRight, .confused, .sleepy, .hungry, .bored] {
            scene.setState(state)
            XCTAssertTrue(scene.isOpaque(at: CGPoint(x: 105, y: 85)), "\(state): middle of the body")
            // High enough to stay clear of the lifted frame of a hop.
            XCTAssertFalse(scene.isOpaque(at: CGPoint(x: 105, y: 175)), "\(state): clear air above it")
        }
    }

    @MainActor
    func testResizingScalesThePetAroundItsFeet() throws {
        let store = CharacterStore()
        let controller = try PetWindowController(
            character: try XCTUnwrap(store.active),
            preferences: PetPreferences(defaults: MemoryDefaults())
        )
        controller.setScale(1)
        // From a spot with room on both sides. Where the pet starts is left over from other tests,
        // and at the edge of the screen a window cannot grow around its middle.
        controller.moveHome(to: CGPoint(x: 300, y: 300))
        let before = controller.window.frame
        let feet = before.minY + controller.window.bodyInsets.bottom
        let sprite = controller.scene.body

        controller.setScale(1.5)

        XCTAssertEqual(controller.scale, 1.5)
        XCTAssertEqual(controller.window.frame.size, NSSize(width: 315, height: 345))
        // The frame has margins around the body, so it is the body that must scale exactly 1.5x.
        let bodyShare = try XCTUnwrap(CharacterStore().active?.manifest.body?.height)
        XCTAssertEqual(sprite.frame.height * CGFloat(bodyShare), 315 * 0.44, accuracy: 0.001, "the body scales up exactly 1.5x")
        // AppKit may nudge a window by up to a point to line it up with screen pixels.
        XCTAssertEqual(controller.window.frame.minY + controller.window.bodyInsets.bottom, feet, accuracy: 1, "feet stay on the same spot")
        XCTAssertEqual(controller.window.frame.midX, before.midX, accuracy: 1, "still centred on that spot")
        // The clickable body follows along.
        XCTAssertTrue(controller.scene.isOpaque(at: CGPoint(x: 157.5, y: 120)))

        controller.setScale(1)
        XCTAssertEqual(controller.scale, 1)
    }

    @MainActor
    func testFrameRateDropsWhileThePetIsOnlyBreathing() throws {
        let controller = try PetWindowController(
            character: try XCTUnwrap(CharacterStore().active),
            preferences: PetPreferences(defaults: MemoryDefaults())
        )

        XCTAssertEqual(controller.framesPerSecond, PetWindowController.restingFrameRate)

        controller.scene.setState(.walkLeft)
        XCTAssertEqual(controller.framesPerSecond, PetWindowController.activeFrameRate)

        controller.scene.setState(.idle)
        XCTAssertEqual(controller.framesPerSecond, PetWindowController.restingFrameRate)
    }

    @MainActor
    func testRecolorKeepsShadingAndTransparency() throws {
        func makeImage() -> CGImage {
            let context = CGContext(data: nil, width: 3, height: 1, bitsPerComponent: 8, bytesPerRow: 12,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.setFillColor(NSColor(hex: "#7AE0BA")!.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
            context.setFillColor(NSColor(hex: "#3ECB98")!.cgColor)
            context.fill(CGRect(x: 1, y: 0, width: 1, height: 1))
            return context.makeImage()!
        }
        let base = "#7AE0BA"
        let original = Self.pixels(of: makeImage())
        XCTAssertEqual(original[0], [122, 224, 186, 255])

        let orange = try XCTUnwrap(PetScene.recolor(makeImage(), baseHex: base, to: NSColor(hex: "#FF8A00")!))
        let warm = Self.pixels(of: orange)
        XCTAssertGreaterThan(warm[0][0], 200, "takes the chosen hue")
        XCTAssertLessThan(warm[0][2], 100)
        XCTAssertLessThan(warm[1].prefix(3).reduce(0, +), warm[0].prefix(3).reduce(0, +), "darker areas stay darker")
        XCTAssertEqual(warm[2][3], 0, "transparent areas stay transparent")

        // Asking for the base colour itself has to leave the artwork as it is.
        let same = try XCTUnwrap(PetScene.recolor(makeImage(), baseHex: base, to: NSColor(hex: base)!))
        XCTAssertEqual(Self.pixels(of: same)[0], original[0])
    }

    /// RGBA values of an image, one array per pixel, row by row from the bottom row up.
    private static func pixels(of image: CGImage) -> [[Int]] {
        let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let data = context.data!.assumingMemoryBound(to: UInt8.self)
        return (0..<(image.width * image.height)).map { pixel in (0..<4).map { Int(data[pixel * 4 + $0]) } }
    }

    @MainActor
    func testSavedColourAndOpacityAreThereFromLaunch() throws {
        let preferences = PetPreferences(defaults: MemoryDefaults())
        preferences.bodyColorHex = "#FF8A00"
        preferences.setOpacity(0.6)

        let controller = try PetWindowController(
            character: try XCTUnwrap(CharacterStore().active),
            preferences: preferences
        )

        XCTAssertEqual(controller.scene.bodyColor?.hexString, "#FF8A00")
        XCTAssertEqual(try XCTUnwrap(controller.scene.body).alpha, 0.6, accuracy: 0.001)
    }

    @MainActor
    func testBodyColorAndOpacityFollowThePreferencesWhileRunning() throws {
        let preferences = PetPreferences(defaults: MemoryDefaults())
        let controller = try PetWindowController(
            character: try XCTUnwrap(CharacterStore().active),
            preferences: preferences
        )
        let sprite = try XCTUnwrap(controller.scene.body)
        let details = try XCTUnwrap(sprite.children.first as? SKSpriteNode)
        XCTAssertFalse(details.isHidden, "the bundled pet has a details layer")
        XCTAssertNotNil(details.texture)

        preferences.opacity = 0.5
        XCTAssertEqual(sprite.alpha, 0.5, accuracy: 0.001)

        let untinted = sprite.texture
        preferences.bodyColorHex = "#FF8A00"
        XCTAssertEqual(controller.scene.bodyColor?.hexString, "#FF8A00")
        let applied = expectation(description: "recoloured sheet in use")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { applied.fulfill() }
        wait(for: [applied], timeout: 2)
        XCTAssertFalse(sprite.texture === untinted, "the body sheet should have been swapped for the recoloured one")
        XCTAssertNotNil(details.texture, "the details layer keeps its own, untinted cells")

        preferences.bodyColorHex = nil
        let restored = expectation(description: "original sheet back in use")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { restored.fulfill() }
        wait(for: [restored], timeout: 2)
        XCTAssertNil(controller.scene.bodyColor)
        XCTAssertEqual(sprite.alpha, 0.5, accuracy: 0.001, "changing the colour does not touch the opacity")
    }

    @MainActor
    func testPressingThePetReactsAtOnce() throws {
        let controller = try PetWindowController(
            character: try XCTUnwrap(CharacterStore().active),
            preferences: PetPreferences(defaults: MemoryDefaults())
        )
        let view = controller.spriteView
        let sprite = try XCTUnwrap(controller.scene.body)
        var sounds: [PetSound] = []
        controller.onSound = { sounds.append($0) }
        func event(_ type: NSEvent.EventType, clicks: Int) -> NSEvent {
            NSEvent.mouseEvent(
                with: type, location: CGPoint(x: 100, y: 60), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: controller.window.windowNumber,
                context: nil, eventNumber: 1, clickCount: clicks, pressure: 1
            )!
        }
        XCTAssertFalse(controller.scene.isJiggling, "at rest before the press")

        view.mouseDown(with: event(.leftMouseDown, clicks: 1))

        // Not after mouse-up plus the double-click interval: the body reacts on the press itself.
        XCTAssertTrue(controller.scene.isJiggling)
        XCTAssertEqual(sounds, [.squish], "and asks for its sound at the same moment")

        view.mouseUp(with: event(.leftMouseUp, clicks: 1))
        XCTAssertFalse(view.isPointerDown)
    }

    @MainActor
    func testAJoltReachesTheSoftBodyAndAsksForFullFrameRate() throws {
        let store = CharacterStore()
        let scene = PetScene(size: PetWindow.contentSize)
        try scene.apply(character: try XCTUnwrap(store.active))
        XCTAssertFalse(scene.isJiggling)
        XCTAssertEqual(scene.deformation, 0)
        var requested: [TimeInterval] = []
        scene.onQuickMotion = { requested.append($0) }

        scene.playWobble()

        XCTAssertTrue(scene.isJiggling, "the jolt set the body moving")
        XCTAssertEqual(requested.count, 1)
        XCTAssertNotNil(scene.body.action(forKey: "breathing"), "the soft body moves on its own; breathing goes on")
    }

    @MainActor
    func testFaceTurnsTowardsANearbyCursorAndStraightensWhenItIsFar() {
        // Where the face is, as `PetScene.lookOffset` is told: in scene coordinates.
        let face = CGPoint(x: 205, y: 180.5)
        let body = CGSize(width: 157.5, height: 210)

        let right = PetScene.lookOffset(cursor: CGPoint(x: 330, y: 180), face: face, bodySize: body)
        XCTAssertGreaterThan(right.x, 2)
        XCTAssertLessThan(abs(right.y), 1)
        let left = PetScene.lookOffset(cursor: CGPoint(x: 20, y: 180), face: face, bodySize: body)
        XCTAssertLessThan(left.x, -2)
        let above = PetScene.lookOffset(cursor: CGPoint(x: 205, y: 330), face: face, bodySize: body)
        XCTAssertGreaterThan(above.y, 1)
        XCTAssertLessThan(abs(above.x), 0.5)

        // Never further than the face can slide, and straight ahead once the cursor is out of reach
        // or right on top of the pet.
        let limit = 0.035 * body.width + 0.001
        for x in stride(from: -2000.0, through: 2000.0, by: 250) {
            let offset = PetScene.lookOffset(cursor: CGPoint(x: x, y: 180), face: face, bodySize: body)
            XCTAssertLessThanOrEqual(abs(offset.x), limit)
        }
        XCTAssertEqual(PetScene.lookOffset(cursor: CGPoint(x: 3000, y: 180), face: face, bodySize: body), .zero)
        XCTAssertEqual(PetScene.lookOffset(cursor: CGPoint(x: 205, y: 181), face: face, bodySize: body), .zero)
    }

    @MainActor
    func testFaceEasesTowardsWhereItLooks() throws {
        let controller = try PetWindowController(
            character: try XCTUnwrap(CharacterStore().active),
            preferences: PetPreferences(defaults: MemoryDefaults())
        )
        let scene = controller.scene
        let sprite = try XCTUnwrap(scene.body)
        let details = try XCTUnwrap(sprite.children.first as? SKSpriteNode)
        let frame = controller.window.frame
        // The face, in screen coordinates, where the cursor is brought.
        let padding = controller.window.frame.height / 23
        let face = CGPoint(x: frame.midX, y: frame.minY + padding + (frame.height - 2 * padding) * 0.14)
        var time: TimeInterval = 0

        // The cursor comes to rest to the right of the pet.
        for _ in 0..<40 {
            time += 1.0 / 60
            scene.look(currentTime: time, cursor: CGPoint(x: face.x + 150, y: face.y))
        }
        XCTAssertGreaterThan(details.position.x, 1, "the face slides towards the cursor")
        XCTAssertGreaterThan(details.position.x, 2.5, "and gets most of the way there")

        // Out of reach again: straight ahead. (Checked while the pet is not idling, because an idle
        // pet is allowed to glance wherever it likes.)
        scene.setState(.happy)
        for _ in 0..<60 {
            time += 1.0 / 60
            scene.look(currentTime: time, cursor: CGPoint(x: face.x + 3000, y: face.y))
        }
        XCTAssertEqual(details.position.x, 0, accuracy: 0.15)
        XCTAssertEqual(details.position.y, 0, accuracy: 0.15)

        // While it sleeps, the cursor gets no attention at all.
        scene.setState(.sleepy)
        for _ in 0..<60 {
            time += 1.0 / 60
            scene.look(currentTime: time, cursor: CGPoint(x: face.x + 150, y: face.y))
        }
        XCTAssertEqual(details.position.x, 0, accuracy: 0.15)
    }

    @MainActor
    func testCareActionsRiseAsValidSymbols() throws {
        let store = CharacterStore()
        let scene = PetScene(size: PetWindow.contentSize)
        try scene.apply(character: try XCTUnwrap(store.active))
        XCTAssertEqual(scene.children.count, 2, "the ground shadow and the body")

        for action in CareAction.allCases {
            let image = try XCTUnwrap(
                PetScene.symbolImage(action.effect.symbol, color: action.effect.color),
                "\(action.effect.symbol) is not an SF Symbol on this system"
            )
            // Whatever the shape (a crescent's middle is empty), every solid pixel carries the colour.
            let solid = Self.pixels(of: image).filter { $0[3] == 255 }
            let wanted = action.effect.color.usingColorSpace(.sRGB)!
            XCTAssertFalse(solid.isEmpty, "\(action.effect.symbol): nothing was drawn")
            for pixel in solid {
                XCTAssertEqual(Double(pixel[0]), wanted.redComponent * 255, accuracy: 3, "\(action.effect.symbol) is drawn in its own colour")
                XCTAssertEqual(Double(pixel[1]), wanted.greenComponent * 255, accuracy: 3)
                XCTAssertEqual(Double(pixel[2]), wanted.blueComponent * 255, accuracy: 3)
            }
        }

        scene.emit(CareAction.feed.effect.symbol, color: CareAction.feed.effect.color, count: 5)

        XCTAssertEqual(scene.children.count, 7, "five symbols joined the shadow and the body")
        for particle in scene.children.dropFirst(2) {
            XCTAssertTrue(particle.hasActions(), "each one moves, fades and removes itself")
        }
    }

    @MainActor
    func testCarryingLiftsThePetOffItsShadowAndDroppingPutsItBack() throws {
        let controller = try PetWindowController(
            character: try XCTUnwrap(CharacterStore().active),
            preferences: PetPreferences(defaults: MemoryDefaults())
        )
        let scene = controller.scene
        let body = scene.body
        let ground = body.position.y
        XCTAssertFalse(scene.isCarried)
        XCTAssertEqual(scene.shadowSprite.xScale, 1, accuracy: 0.001)

        scene.startCarry(at: .zero)

        XCTAssertTrue(scene.isCarried)
        XCTAssertNotNil(body.action(forKey: "carry"), "it rises and stretches")
        XCTAssertNotNil(scene.shadowSprite.action(forKey: "shadow"), "while the shadow shrinks and fades")
        // While it is held, its standing height is the lifted one.
        scene.setState(.idle)
        XCTAssertGreaterThan(body.position.y, ground + 3)

        scene.endCarry()

        XCTAssertFalse(scene.isCarried)
        scene.setState(.idle)
        XCTAssertEqual(body.position.y, ground, accuracy: 0.001, "back on the ground")

        // The landing jolt reaches the soft body once the short fall is over.
        scene.jelly.calmDown()
        let landed = expectation(description: "landing jolt")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { landed.fulfill() }
        wait(for: [landed], timeout: 2)
        XCTAssertTrue(scene.isJiggling)
    }

    @MainActor
    func testShakingTheMouseDeformsTheCarriedBodyAndTheDeformationIsDrawn() throws {
        let controller = try PetWindowController(
            character: try XCTUnwrap(CharacterStore().active),
            preferences: PetPreferences(defaults: MemoryDefaults())
        )
        let scene = controller.scene
        let details = try XCTUnwrap(scene.body.children.first as? SKSpriteNode)
        let startY = controller.window.frame.minY
        var time: TimeInterval = 0
        XCTAssertNil(scene.body.warpGeometry, "at rest the body is drawn plainly")

        let grab = CGPoint(x: controller.window.frame.width / 2, y: controller.window.frame.height * 0.6)
        scene.startCarry(at: grab)

        // A slow, steady drag from rest barely touches it: once the hand is up to speed, a body
        // only deforms when the hand speeds up, slows down or turns. (To the left: the window
        // starts near the right edge of the screen, and running into that would be a stop.)
        var steady: CGFloat = 0
        for frame in 0..<120 {
            controller.window.setFrameOrigin(NSPoint(x: controller.window.frame.minX - 1.5, y: startY))
            time += 1.0 / 60
            scene.update(time)
            if frame > 60 { steady = max(steady, scene.deformation) }
        }
        XCTAssertLessThan(steady, 0.01)

        // So shake it: six points a frame, left for eight frames, then right, and so on.
        var worst: CGFloat = 0
        for frame in 0..<48 {
            let direction: CGFloat = frame % 16 < 8 ? -1 : 1
            controller.window.setFrameOrigin(NSPoint(x: controller.window.frame.minX + direction * 6, y: startY))
            time += 1.0 / 60
            scene.update(time)
            worst = max(worst, scene.deformation)
        }

        XCTAssertTrue(scene.isJiggling)
        XCTAssertGreaterThan(worst, 0.06, "shaking clearly throws the body out of shape")
        XCTAssertNotNil(scene.body.warpGeometry, "and it is drawn as such")
        XCTAssertTrue(scene.body.warpGeometry === details.warpGeometry, "the face wears the very same shape")

        // Held still, it swings back and comes to rest.
        for _ in 0..<(6 * 60) {
            time += 1.0 / 60
            scene.update(time)
        }
        XCTAssertFalse(scene.isJiggling)
        XCTAssertNil(scene.body.warpGeometry, "plain drawing again")
        scene.endCarry()
    }

    @MainActor
    func testGroundShadowIsDrawnByTheAppNotBakedIntoTheArt() throws {
        let store = CharacterStore()
        let jelly = try XCTUnwrap(store.characters.first { $0.id == "jelly" })

        // Where the artwork used to have its shadow: just under the body, in the first cell.
        let sheet = try XCTUnwrap(CGImageSourceCreateWithURL(jelly.spriteSheetURL as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        let baseFromTheTop = CGFloat(1 - (jelly.manifest.body?.y ?? 0.14))
        let under = try XCTUnwrap(sheet.cropping(to: CGRect(x: CGFloat(sheet.width) / 12, y: CGFloat(sheet.height) * (baseFromTheTop + 0.035) / CGFloat(jelly.manifest.grid.rows), width: 1, height: 1)))
        XCTAssertEqual(Self.pixels(of: under)[0][3], 0, "nothing painted there any more")

        let scene = PetScene(size: PetWindow.contentSize)
        try scene.apply(character: jelly)
        XCTAssertNotNil(scene.shadowSprite.texture)
        // The body is smaller than its frame (the frame leaves room around it), so everything is
        // measured against the body, which the manifest describes.
        let bodyBox = try XCTUnwrap(jelly.manifest.body)
        let bodyWidth = scene.body.size.width * CGFloat(bodyBox.width)
        let bodyBase = scene.body.frame.minY + scene.body.size.height * CGFloat(bodyBox.y)
        XCTAssertEqual(scene.shadowSprite.size.width, bodyWidth * 0.9, accuracy: 0.001, "nearly as wide as the body")
        let padding = PetWindow.contentSize.height / 23
        XCTAssertEqual(bodyBase, padding + (PetWindow.contentSize.height - 2 * padding) * 0.14, accuracy: 0.5,
                       "the body keeps the place it had before the frame gained margins")
        XCTAssertEqual(bodyWidth, 137.5, accuracy: 1.5, "and its size")
        // Which is the point of the margins: a soft body needs room on every side to be thrown into.
        let sideMargin = scene.body.size.width * CGFloat(bodyBox.x)
        XCTAssertGreaterThan(sideMargin, 25, "room to the left and right of the body")
        let shadowMiddle = scene.shadowMiddleY
        XCTAssertLessThan(shadowMiddle, bodyBase, "it sits under the body's base")
        XCTAssertGreaterThan(shadowMiddle, scene.body.frame.minY, "and stays inside the window")
    }

    @MainActor
    func testBeingCarriedAsksForALiftAndThenALandingSound() throws {
        let controller = try PetWindowController(
            character: try XCTUnwrap(CharacterStore().active),
            preferences: PetPreferences(defaults: MemoryDefaults())
        )
        var sounds: [PetSound] = []
        let landed = expectation(description: "let go of")
        controller.onSound = {
            sounds.append($0)
            // Once: a second landing while the test is being packed up would be an over-fulfilment.
            if $0 == .land, sounds.count == 2 { landed.fulfill() }
        }

        controller.demoCarry()

        XCTAssertEqual(sounds, [.lift], "the moment it is picked up")
        // Letting go is timed on the main thread, which runs late on a busy Mac: wait for the sound itself.
        wait(for: [landed], timeout: 15)
        XCTAssertEqual(sounds, [.lift, .land], "and when it has been set down")
    }

    @MainActor
    func testSettingItDownGentlyBarelyDisturbsIt() throws {
        let controller = try PetWindowController(
            character: try XCTUnwrap(CharacterStore().active),
            preferences: PetPreferences(defaults: MemoryDefaults())
        )
        let scene = controller.scene
        // Only the frames below count. Left running, the view gets through the start of the landing
        // by itself, more or less of it each time, and what is measured is only the rest.
        controller.spriteView.isPaused = true
        var time: TimeInterval = 0
        func tick(_ frames: Int, _ body: (Int) -> Void = { _ in }) {
            for frame in 0..<frames { body(frame); time += 1.0 / 60; scene.update(time) }
        }

        // Picked up, held still until everything has calmed down, and then set down.
        scene.startCarry(at: CGPoint(x: controller.window.frame.width / 2, y: controller.window.frame.height * 0.6))
        tick(150)
        XCTAssertLessThan(scene.deformation, 0.002, "hanging still before it is let go")
        scene.endCarry()
        // The landing itself happens a moment after the fall, on the main queue.
        let landed = expectation(description: "landed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { landed.fulfill() }
        wait(for: [landed], timeout: 3)
        // What the landing does to a body that was doing nothing at all.
        var worstAfterLanding: CGFloat = 0
        tick(150) { _ in worstAfterLanding = max(worstAfterLanding, scene.deformation) }
        XCTAssertLessThan(worstAfterLanding, 0.025, "put down gently: it settles, it does not bounce (was \(worstAfterLanding))")
    }

    @MainActor
    func testLettingGoMidSwingOnlyCarriesOnWhatWasAlreadyHappening() throws {
        let controller = try PetWindowController(
            character: try XCTUnwrap(CharacterStore().active),
            preferences: PetPreferences(defaults: MemoryDefaults())
        )
        let scene = controller.scene
        let startY = controller.window.frame.minY
        var time: TimeInterval = 0
        func tick(_ frames: Int, _ body: (Int) -> Void = { _ in }) {
            for frame in 0..<frames { body(frame); time += 1.0 / 60; scene.update(time) }
        }

        scene.startCarry(at: CGPoint(x: controller.window.frame.width / 2, y: controller.window.frame.height * 0.6))
        tick(10)
        // Shaken hard, and let go while it is still swinging ...
        tick(30) { frame in
            controller.window.setFrameOrigin(NSPoint(x: controller.window.frame.minX + (frame % 8 < 4 ? -8 : 8), y: startY))
        }
        let justBefore = scene.deformation
        XCTAssertGreaterThan(justBefore, 0.03, "it is swinging when let go")
        scene.endCarry()
        let landed = expectation(description: "landed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { landed.fulfill() }
        wait(for: [landed], timeout: 3)
        // ... after which nothing new happens: it only calms down from here.
        var after: CGFloat = 0
        tick(240) { _ in after = max(after, scene.deformation) }
        XCTAssertLessThanOrEqual(after, justBefore * 1.6 + 0.01, "letting go is not a jolt in itself (was \(justBefore) before, \(after) after)")
    }

    @MainActor
    func testAPokeIsADimpleNotABounce() throws {
        let store = CharacterStore()
        let scene = PetScene(size: PetWindow.contentSize)
        try scene.apply(character: try XCTUnwrap(store.active))
        var time: TimeInterval = 0
        func tick(_ frames: Int, _ body: (Int) -> Void = { _ in }) {
            for frame in 0..<frames { body(frame); time += 1.0 / 60; scene.update(time) }
        }

        scene.playClickReaction(at: CGPoint(x: 105, y: 75))
        var worst: CGFloat = 0
        tick(60) { _ in worst = max(worst, scene.deformation) }
        XCTAssertLessThan(worst, 0.035, "a finger leaves a dimple, it does not set the whole body off")
    }

    @MainActor
    func testEverySoundIsThereAndShort() {
        for sound in PetSound.allCases {
            let duration = PetSoundPlayer.duration(of: sound)
            XCTAssertNotNil(duration, "\(sound).wav is missing from the app's resources")
            XCTAssertGreaterThan(duration ?? 0, 0.05, "\(sound)")
            XCTAssertLessThan(duration ?? 10, 1.0, "\(sound): a sound effect, not a tune")
        }
    }

    @MainActor
    func testLetGoItStillRunsAtFullFrameRateWhileItComesDown() throws {
        let before = PetScene.defaultUsesSlime
        PetScene.defaultUsesSlime = true
        defer { PetScene.defaultUsesSlime = before }
        let preferences = PetPreferences(defaults: MemoryDefaults())
        preferences.roamingEnabled = false
        let pet = try PetWindowController(character: try XCTUnwrap(CharacterStore().active), preferences: preferences)
        addTeardownBlock { @MainActor in pet.dismiss() }
        pet.show()
        pet.spriteView.onDragBegan?(CGPoint(x: 100, y: 60))
        RunLoop.main.run(until: Date().addingTimeInterval(1.2))
        XCTAssertEqual(pet.framesPerSecond, PetWindowController.activeFrameRate, "for as long as it is held")
        pet.spriteView.onDragEnded?()
        // The button comes up right after, as in `mouseUp`.
        pet.spriteView.onPointerDownChanged?(false)
        XCTAssertEqual(pet.framesPerSecond, PetWindowController.activeFrameRate)
        RunLoop.main.run(until: Date().addingTimeInterval(4))
        XCTAssertEqual(pet.framesPerSecond, PetWindowController.restingFrameRate, "and then it rests again")
    }

    @MainActor
    func testHidingStopsDrawingAndShowingResumes() throws {
        let controller = try PetWindowController(
            character: try XCTUnwrap(CharacterStore().active),
            preferences: PetPreferences(defaults: MemoryDefaults())
        )
        let view = try XCTUnwrap(controller.spriteView as? SKView)

        controller.hide()
        XCTAssertTrue(view.isPaused, "nothing is on screen, so nothing should be drawn")

        controller.show()
        XCTAssertFalse(view.isPaused)
        controller.hide()   // leave nothing visible after the test
    }

    @MainActor
    func testRoamTargetHonoursTheConfiguredRange() {
        let visible = CGRect(x: 0, y: 90, width: 1200, height: 750)
        let window = CGSize(width: 210, height: 230)
        let far = PetWindowController.boundedRoamTarget(
            home: CGPoint(x: 500, y: 300), requestedOffset: CGVector(dx: 900, dy: 0),
            visibleFrame: visible, windowSize: window, radius: 300
        )
        let near = PetWindowController.boundedRoamTarget(
            home: CGPoint(x: 500, y: 300), requestedOffset: CGVector(dx: 900, dy: 0),
            visibleFrame: visible, windowSize: window, radius: 40
        )
        XCTAssertEqual(far.x, 800, accuracy: 0.001)
        XCTAssertEqual(near.x, 540, accuracy: 0.001)
    }

    @MainActor
    func testRestingStateShowsInTheScene() throws {
        let store = CharacterStore()
        let controller = try PetWindowController(character: try XCTUnwrap(store.active))

        XCTAssertEqual(controller.scene.visualState, .idle)

        controller.setRestingState(.hungry)
        XCTAssertEqual(controller.restingState, .hungry)
        XCTAssertEqual(controller.scene.visualState, .hungry)

        controller.setRestingState(.sleepy)
        XCTAssertEqual(controller.scene.visualState, .sleepy)

        controller.setRestingState(.idle)
        XCTAssertEqual(controller.scene.visualState, .idle)

        // Leave the pet dozing so no stroll gets scheduled while the rest of the suite runs.
        controller.setRestingState(.sleepy)
    }
}
