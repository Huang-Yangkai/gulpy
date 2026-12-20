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
        XCTAssertLessThanOrEqual(edgeTarget.x + 210, 1192)
        XCTAssertLessThanOrEqual(edgeTarget.y + 230, 840)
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

        XCTAssertEqual(scene.children.count, 1)
        // The body sprite carries one child: the details layer (face, blush, highlights).
        XCTAssertEqual(scene.children[0].children.count, 1)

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
        let before = controller.window.frame
        let sprite = try XCTUnwrap(controller.scene.children.first)

        controller.setScale(1.5)

        XCTAssertEqual(controller.scale, 1.5)
        XCTAssertEqual(controller.window.frame.size, NSSize(width: 315, height: 345))
        XCTAssertEqual(sprite.frame.height, 315, accuracy: 0.001, "the character scales up exactly 1.5x")
        // AppKit may nudge a window by up to a point to line it up with screen pixels.
        XCTAssertEqual(controller.window.frame.minY, before.minY, accuracy: 1, "feet stay on the same spot")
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

    /// RGBA values of an image, one array per pixel.
    private static func pixels(of image: CGImage) -> [[Int]] {
        let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let data = context.data!.assumingMemoryBound(to: UInt8.self)
        return (0..<image.width).map { x in (0..<4).map { Int(data[x * 4 + $0]) } }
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
        XCTAssertEqual(try XCTUnwrap(controller.scene.children.first as? SKSpriteNode).alpha, 0.6, accuracy: 0.001)
    }

    @MainActor
    func testBodyColorAndOpacityFollowThePreferencesWhileRunning() throws {
        let preferences = PetPreferences(defaults: MemoryDefaults())
        let controller = try PetWindowController(
            character: try XCTUnwrap(CharacterStore().active),
            preferences: preferences
        )
        let sprite = try XCTUnwrap(controller.scene.children.first as? SKSpriteNode)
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
        let view = try XCTUnwrap(controller.window.contentView as? PetSpriteView)
        let sprite = try XCTUnwrap(controller.scene.children.first as? SKSpriteNode)
        func event(_ type: NSEvent.EventType, clicks: Int) -> NSEvent {
            NSEvent.mouseEvent(
                with: type, location: CGPoint(x: 100, y: 60), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: controller.window.windowNumber,
                context: nil, eventNumber: 1, clickCount: clicks, pressure: 1
            )!
        }
        XCTAssertNil(sprite.action(forKey: "click"))

        view.mouseDown(with: event(.leftMouseDown, clicks: 1))

        // Not after mouse-up plus the double-click interval: the bounce starts on the press itself.
        XCTAssertNotNil(sprite.action(forKey: "click"))

        view.mouseUp(with: event(.leftMouseUp, clicks: 1))
        XCTAssertFalse(view.isPointerDown)
    }

    @MainActor
    func testHidingStopsDrawingAndShowingResumes() throws {
        let controller = try PetWindowController(
            character: try XCTUnwrap(CharacterStore().active),
            preferences: PetPreferences(defaults: MemoryDefaults())
        )
        let view = try XCTUnwrap(controller.window.contentView as? SKView)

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
