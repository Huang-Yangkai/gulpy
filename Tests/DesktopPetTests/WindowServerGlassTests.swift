import AppKit
import Metal
import XCTest
@testable import DesktopPet

// The glass the window server bends the picture behind the window for (see `WindowServerGlass`):
// what is drawn for it, and that it never needs the screen to be recorded. What the window server
// then does with the map cannot be seen from a test; it was measured on the screen instead.
final class WindowServerGlassTests: XCTestCase {
    // MARK: What is drawn

    /// One frame, 384 by 317 points, as the whole scene, one pixel to a point: as in `GlassTests`.
    private let width = 384, height = 317

    @MainActor
    private func render(_ pass: WindowServerGlassView.Pass, strength: Float = 1, opacity: Float = 1,
                        tintAmount: Float = 0, wash: Float = 0, glow: Float = 0, field: CGFloat = 60) throws -> [UInt8] {
        let renderer = try XCTUnwrap(GlassRenderer(columns: 8, rows: 8), "the glass shader did not compile")
        XCTAssertTrue(renderer.canDrawForTheWindowServer, "the window server's passes did not compile")
        renderer.loadLens(from: try XCTUnwrap(CharacterStore().active), kept: 1)
        var grid: [SIMD4<Float>] = []
        for row in 0...8 {
            for column in 0...8 { grid.append(SIMD4(Float(column) / 8, Float(row) / 8, Float(column) / 8, Float(row) / 8)) }
        }
        let pose = GlassPose(grid: grid, cell: 0, origin: .zero, xAxis: CGVector(dx: width, dy: 0), yAxis: CGVector(dx: 0, dy: height),
                             body: CGRect(x: 0.183, y: 0.164, width: 0.633, height: 0.515))
        var look = GlassRenderer.Look()
        look.strength = strength
        look.opacity = opacity
        look.tintAmount = tintAmount
        look.wash = wash
        look.glow = glow
        look.tint = SIMD3(1, 0.5, 0)

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        let target = try XCTUnwrap(renderer.device.makeTexture(descriptor: descriptor))
        let passDescriptor = MTLRenderPassDescriptor()
        passDescriptor.colorAttachments[0].texture = target
        passDescriptor.colorAttachments[0].loadAction = .clear
        passDescriptor.colorAttachments[0].clearColor = pass.clearColor
        let commands = try XCTUnwrap(renderer.device.makeCommandQueue()?.makeCommandBuffer())
        renderer.draw(pass, into: commands, target: passDescriptor, size: CGSize(width: width, height: height),
                      pose: pose, look: look, field: field)
        commands.commit()
        commands.waitUntilCompleted()
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        target.getBytes(&pixels, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        return pixels
    }

    /// Red, green, blue, alpha at a point, from the top-left corner.
    private func pixel(_ pixels: [UInt8], x: Int, y: Int) -> (Int, Int, Int, Int) {
        let i = (y * width + x) * 4
        return (Int(pixels[i + 2]), Int(pixels[i + 1]), Int(pixels[i]), Int(pixels[i + 3]))
    }

    /// How far the map moves the picture at a point, in points: right, and down.
    private func shift(_ pixels: [UInt8], x: Int, y: Int, field: CGFloat = 60) -> (CGFloat, CGFloat) {
        let p = pixel(pixels, x: x, y: y)
        return ((CGFloat(p.0) / 255 - 0.5) * field, -(CGFloat(p.1) / 255 - 0.5) * field)
    }

    @MainActor
    func testTheMapMovesThePictureJustAsFarAsTheLensDoes() throws {
        let map = try render(.displacement)
        // Left of the middle, where the glass is thick: the lens over a picture shows what is 12
        // points further in (`GlassTests.testTheDesktopLooksMagnifiedThroughTheGlass`).
        XCTAssertEqual(shift(map, x: 120, y: 184).0, 12, accuracy: 1)
        XCTAssertEqual(shift(map, x: 120, y: 184).1, 0, accuracy: 1)
        // To the right, from further left; above the middle, from lower down; below it, from higher up.
        XCTAssertEqual(shift(map, x: 264, y: 184).0, -12, accuracy: 1.5)
        XCTAssertEqual(shift(map, x: 192, y: 130).1, 6 * 316 / 255, accuracy: 1.5)
        XCTAssertEqual(shift(map, x: 192, y: 240).1, -6 * 316 / 255, accuracy: 1.5)
    }

    @MainActor
    func testOutsideTheBodyAndAtItsRimNothingIsMoved() throws {
        let map = try render(.displacement)
        for (x, y) in [(10, 10), (370, 300), (192, 40), (192, 300)] {
            let p = pixel(map, x: x, y: y)
            XCTAssertEqual(p.0, 128, accuracy: 1, "red at (\(x), \(y))")
            XCTAssertEqual(p.1, 128, accuracy: 1, "green at (\(x), \(y))")
            XCTAssertEqual(p.3, 255, "the map is solid everywhere")
        }
        // Where the glass thins out to nothing, so does the bending: the edge joins what is outside.
        XCTAssertLessThan(abs(shift(map, x: 76, y: 200).0), 3)
    }

    @MainActor
    func testUnbentOrFaintGlassMovesLess() throws {
        let straight = try render(.displacement, strength: 0)
        XCTAssertEqual(shift(straight, x: 120, y: 184).0, 0, accuracy: 0.5)
        // A pet half as solid bends the light half as much, rather than showing the picture twice.
        let faint = try render(.displacement, opacity: 0.5)
        XCTAssertEqual(shift(faint, x: 120, y: 184).0, 6, accuracy: 1)
    }

    @MainActor
    func testTheColourLiesOnlyOverTheBodyAndTakesThePetsColour() throws {
        let clear = try render(.tint, tintAmount: 0)
        XCTAssertEqual(pixel(clear, x: 10, y: 10).3, 0, "nothing outside the body")
        let inside = pixel(clear, x: 192, y: 200)
        XCTAssertEqual(inside.3, 255)
        XCTAssertEqual(inside.0, 255, accuracy: 1, "with no colour the picture is multiplied by white")
        XCTAssertEqual(inside.2, 255, accuracy: 1)

        let orange = pixel(try render(.tint, tintAmount: 0.7), x: 192, y: 200)
        XCTAssertEqual(orange.0, 255, accuracy: 2, "red passes")
        XCTAssertLessThan(orange.2, 120, "blue is held back by orange glass")
    }

    @MainActor
    func testTheRimLightsUpAndTheMiddleDoesNot() throws {
        let shine = try render(.shine)
        XCTAssertEqual(pixel(shine, x: 192, y: 200).0, 0, accuracy: 3, "the middle mirrors nothing")
        XCTAssertEqual(pixel(shine, x: 10, y: 10).3, 0)
        // Somewhere along the upper rim it is bright.
        let brightest = (60...130).map { pixel(shine, x: 192, y: $0).0 }.max() ?? 0
        XCTAssertGreaterThan(brightest, 60)
    }

    /// One of several slimes is told by its colour, even with nothing but black behind it.
    @MainActor
    func testMilkyGlassHasAColourOfItsOwn() throws {
        let light = pixel(try render(.shine, wash: 0.5), x: 192, y: 200)
        XCTAssertGreaterThan(light.0, 80, "orange, over black")
        XCTAssertEqual(light.1, light.0 / 2, accuracy: 3)
        XCTAssertLessThan(light.2, 4)
        // Over white the two add up to that colour, no brighter than white itself.
        let held = pixel(try render(.tint, wash: 0.5), x: 192, y: 200)
        XCTAssertEqual(held.0 + light.0, 255, accuracy: 4)
    }

    /// Over the dark the glass glows in its colour; over white that changes nothing.
    @MainActor
    func testItGlowsOverTheDarkButLooksTheSameOverWhite() throws {
        func overWhite(_ glow: Float) throws -> [Int] {
            let held = try render(.tint, tintAmount: 0.55, wash: 0.42, glow: glow), light = try render(.shine, tintAmount: 0.55, wash: 0.42, glow: glow)
            return [(192, 200), (110, 230), (270, 180)].flatMap { x, y -> [Int] in
                let a = pixel(held, x: x, y: y), b = pixel(light, x: x, y: y)
                return [a.0 + b.0, a.1 + b.1, a.2 + b.2]
            }
        }
        for (lit, plain) in zip(try overWhite(0.42), try overWhite(0)) { XCTAssertEqual(lit, plain, accuracy: 4) }
        let lit = pixel(try render(.shine, wash: 0.42, glow: 0.42), x: 192, y: 200), plain = pixel(try render(.shine, wash: 0.42), x: 192, y: 200)
        XCTAssertGreaterThan(lit.0, plain.0 + 50)
        XCTAssertLessThan(lit.2, 6, "in its own colour, not in grey")
    }

    func testColourDepthGoesFromClearToFullAndLeavesTheMiddleAsItIs() {
        var look = GlassRenderer.Look()
        for wash in [Float(0), 0.42] {
            look.wash = wash
            XCTAssertEqual(look.withColour(0.5), look)
            let clear = look.withColour(0), full = look.withColour(1)
            XCTAssertEqual([clear.wash, clear.glow], [0, 0])
            XCTAssertGreaterThan(clear.tintAmount, 0.1, "still told by its colour over something light")
            XCTAssertGreaterThan(full.wash, look.wash)
            XCTAssertGreaterThan(full.glow, look.glow)
        }
    }

    // MARK: In the pet's window

    @MainActor
    private func makeController() throws -> PetWindowController {
        try XCTSkipUnless(WindowServerGlass.isSupported, "this system has no window server glass")
        let controller = try PetWindowController(character: try XCTUnwrap(CharacterStore().active),
                                                 preferences: PetPreferences(defaults: MemoryDefaults()))
        controller.screenCaptureAllowed = { false }
        addTeardownBlock { @MainActor in controller.hide() }
        return controller
    }

    @MainActor
    func testTheGlassAsksForNoPermissionAndReadsNothingFromTheScreen() throws {
        let controller = try makeController()
        controller.requestScreenCapture = { XCTFail("the window server's glass needs no permission") }
        controller.makeScreenSource = { device in
            XCTFail("the window server's glass reads nothing from the screen")
            return PatternBackdropSource(device: device)
        }
        XCTAssertEqual(controller.glassStyle, .windowServer, "what is used wherever there is one")
        controller.show()
        controller.preferences.refractionEnabled = true

        XCTAssertTrue(controller.isRefracting)
        XCTAssertNil(controller.backdrop)
        let host = try XCTUnwrap(controller.window.contentView)
        let pane = try XCTUnwrap(controller.serverGlassView)
        XCTAssertFalse(pane.isHidden)
        XCTAssertEqual(host.subviews.last, controller.spriteView, "the scene stays on top: that is where the mouse goes")
        XCTAssertEqual(host.subviews.first, pane)
        XCTAssertEqual(pane.frame, controller.spriteView.frame, "and the two cover the same pixels")
        XCTAssertEqual(pane.displacement.name, WindowServerGlassView.mapName)
        XCTAssertTrue(pane.displacement.superlayer === pane.backdrop, "the map is the backdrop's own sublayer")
        XCTAssertEqual(pane.backdrop.filters?.count, 1)

        controller.preferences.refractionEnabled = false
        XCTAssertTrue(pane.isHidden)
        XCTAssertFalse(controller.isRefracting)
    }

    @MainActor
    func testAskingForThePictureOfTheScreenGoesBackToTheLensAndAsksForPermission() throws {
        let controller = try makeController()
        var asked = 0
        controller.requestScreenCapture = { asked += 1 }
        controller.makeScreenSource = { PatternBackdropSource(device: $0) }
        controller.show()
        controller.preferences.refractionEnabled = true
        XCTAssertEqual(asked, 0)

        controller.preferences.glassUsesScreenCapture = true
        XCTAssertEqual(controller.glassStyle, .lens)
        XCTAssertEqual(asked, 1, "a picture of the screen takes permission")
        XCTAssertTrue(controller.serverGlassView?.isHidden ?? true)
        XCTAssertTrue(controller.window.contentView?.subviews.contains { $0 is GlassView && !$0.isHidden } ?? false)

        controller.preferences.glassUsesScreenCapture = false
        XCTAssertEqual(asked, 1)
        XCTAssertFalse(controller.serverGlassView?.isHidden ?? true)
    }

    @MainActor
    func testTheMapFieldFollowsTheSizeOfThePet() throws {
        let controller = try makeController()
        controller.show()
        controller.preferences.refractionEnabled = true
        let pane = try XCTUnwrap(controller.serverGlassView)
        let before = pane.field
        controller.setScale(controller.scale * 1.5)
        XCTAssertEqual(pane.frame.size, controller.spriteView.frame.size)
        XCTAssertEqual(pane.field, before * 1.5, accuracy: 0.5, "a bigger pet bends the picture further, and the map must reach")
        XCTAssertEqual(pane.displacement.drawableSize.width, pane.bounds.width.rounded(), accuracy: 1)
    }

    func testThePreferenceIsKept() {
        let defaults = MemoryDefaults()
        let preferences = MainActor.assumeIsolated { PetPreferences(defaults: defaults) }
        MainActor.assumeIsolated {
            XCTAssertFalse(preferences.glassUsesScreenCapture, "off: no permission unless asked for")
            preferences.glassUsesScreenCapture = true
            XCTAssertTrue(PetPreferences(defaults: defaults).glassUsesScreenCapture)
        }
    }
}
