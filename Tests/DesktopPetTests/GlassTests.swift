import AppKit
import Metal
import SpriteKit
import XCTest
@testable import DesktopPet

// The pet's body drawn as real glass: where the screen behind it is captured, how the scene
// describes the body to the glass, and what the glass draws.
final class GlassTests: XCTestCase {
    private let display = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let window = CGRect(x: 600, y: 400, width: 210, height: 230)

    // MARK: The piece of screen that is captured

    func testCaptureAreaGivesTheWindowRoomOnEverySide() {
        let area = CaptureArea.around(window: window, display: display)
        // Half the window's width on every side, and so 420 by 440.
        XCTAssertEqual(area.minX, 495, accuracy: 0.001)
        XCTAssertEqual(area.minY, 295, accuracy: 0.001)
        XCTAssertEqual(area.width, 420, accuracy: 0.001)
        XCTAssertEqual(area.height, 440, accuracy: 0.001)
    }

    func testCaptureAreaSlidesAlongTheEdgesOfTheScreenInsteadOfBeingCutShort() {
        let atLeft = CaptureArea.around(window: window.offsetBy(dx: -590, dy: 0), display: display)
        XCTAssertEqual(atLeft.minX, 0, accuracy: 0.001, "kept on the screen")
        XCTAssertEqual(atLeft.width, 420, accuracy: 0.001, "as wide as anywhere else")

        let atBottom = CaptureArea.around(window: window.offsetBy(dx: 0, dy: 270), display: display)
        XCTAssertEqual(atBottom.maxY, 900, accuracy: 0.001)
        XCTAssertEqual(atBottom.height, 440, accuracy: 0.001)
    }

    func testAreaOnlyFollowsTheWindowOnceItLeavesTheMiddle() {
        var tracker = AreaTracker()
        let first = tracker.update(window: window, display: display)
        XCTAssertEqual(first, CGRect(x: 495, y: 295, width: 420, height: 440))

        // A window moving about the middle of the area is still covered by it.
        XCTAssertNil(tracker.update(window: window.offsetBy(dx: 52, dy: 52), display: display))
        XCTAssertNil(tracker.update(window: window.offsetBy(dx: -52, dy: -52), display: display))
        XCTAssertEqual(tracker.area, first)

        // Past that, the area comes along.
        let next = tracker.update(window: window.offsetBy(dx: 80, dy: 0), display: display)
        XCTAssertEqual(next, CGRect(x: 575, y: 295, width: 420, height: 440))
        XCTAssertEqual(tracker.area, next)
        XCTAssertNil(tracker.update(window: window.offsetBy(dx: 90, dy: 0), display: display), "and then stays put again")
    }

    func testAreaPinnedToAScreenEdgeIsNotMovedAgainAndAgain() {
        var tracker = AreaTracker()
        // Flush with the left edge of the screen: the window is not in the middle of the area and
        // cannot be, so the area must not be asked for afresh on every move.
        _ = tracker.update(window: window.offsetBy(dx: -600, dy: 0), display: display)
        XCTAssertNil(tracker.update(window: window.offsetBy(dx: -599.4, dy: 0), display: display))
        XCTAssertNil(tracker.update(window: window.offsetBy(dx: -598.7, dy: 0), display: display))
    }

    // MARK: What the shader is told

    @MainActor
    func testScenePointsAreLookedUpInTheRightPlaceOnThePicture() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let texture = try XCTUnwrap(GlassRenderer.texture(from: GlassTests.solidImage(), on: device))
        // Taken from (500, 200) on the screen, 400 by 440 points. The window's bottom-left corner is
        // at (600, 630) on the screen: a quarter of the way across the picture, and 430 points down it.
        let picture = BackdropPicture(texture: texture, rect: CGRect(x: 500, y: 200, width: 400, height: 440))
        let pose = GlassPose(grid: [], cell: 7, origin: .zero, xAxis: CGVector(dx: 210, dy: 0), yAxis: CGVector(dx: 0, dy: 230),
                              body: CGRect(x: 0.18, y: 0.16, width: 0.64, height: 0.52))

        let uniforms = GlassRenderer.uniforms(pose: pose, look: .init(), sceneSize: CGSize(width: 210, height: 230),
                                               window: window, backdrop: picture, grid: PetGrid(columns: 6, rows: 2))

        // The window's bottom-left corner is at (600, 630) on the screen.
        XCTAssertEqual(uniforms.backdropOrigin.x, 0.25, accuracy: 0.0001)
        XCTAssertEqual(uniforms.backdropOrigin.y, 430.0 / 440.0, accuracy: 0.0001)
        // Going up the scene goes up the screen: towards the top of the picture.
        XCTAssertEqual(uniforms.backdropStep.x, 1.0 / 400, accuracy: 1e-6)
        XCTAssertEqual(uniforms.backdropStep.y, -1.0 / 440, accuracy: 1e-6)
        XCTAssertEqual(uniforms.spriteAxisX, SIMD2(210, 0))
        XCTAssertEqual(uniforms.halfScene, SIMD2(105, 115))
        // Cell 7 is the second of the bottom row, counted from the top of the sheet.
        XCTAssertEqual(uniforms.frameRect.x, 1.0 / 6, accuracy: 1e-6)
        XCTAssertEqual(uniforms.frameRect.y, 0.5, accuracy: 1e-6)
        XCTAssertEqual(uniforms.frameRect.z, 1.0 / 6, accuracy: 1e-6)
        XCTAssertEqual(uniforms.frameRect.w, 0.5, accuracy: 1e-6)
        XCTAssertEqual(uniforms.optics.w, 1, "there is a picture to show")
        XCTAssertEqual(uniforms.body, SIMD4(0.5, 0.42, 0.16, 0.52))

        // Without a picture the mapping is harmless and the shader is told there is none.
        let bare = GlassRenderer.uniforms(pose: pose, look: .init(), sceneSize: CGSize(width: 210, height: 230),
                                          window: window, backdrop: nil, grid: PetGrid(columns: 6, rows: 2))
        XCTAssertEqual(bare.optics.w, 0)
        XCTAssertFalse(bare.backdropOrigin.x.isInfinite)
    }

    @MainActor
    func testTheLookIsPassedOn() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let picture = BackdropPicture(texture: try XCTUnwrap(GlassRenderer.texture(from: GlassTests.solidImage(), on: device)), rect: window)
        var look = GlassRenderer.Look()
        look.strength = 0.25
        look.tintAmount = 0.7
        look.opacity = 0.6
        look.tint = SIMD3(1, 0.5, 0)
        let pose = GlassPose(grid: [], cell: 0, origin: .zero, xAxis: .zero, yAxis: .zero, body: .zero)

        let uniforms = GlassRenderer.uniforms(pose: pose, look: look, sceneSize: CGSize(width: 210, height: 230),
                                              window: window, backdrop: picture, grid: PetGrid(columns: 6, rows: 2))

        XCTAssertEqual(uniforms.optics.x, 0.25)
        XCTAssertEqual(uniforms.optics.y, 0.6)
        XCTAssertEqual(uniforms.tint, SIMD4(1, 0.5, 0, 0.7))
    }

    // MARK: What is drawn

    /// Draws the glass offscreen, one pixel to a point, over a picture whose colour says where on
    /// the screen it is: red grows to the right, green downwards.
    @MainActor
    private func draw(strength: Float, move: CGVector = .zero) throws -> (glass: [UInt8], behind: [UInt8], width: Int, height: Int) {
        let renderer = try XCTUnwrap(GlassRenderer(columns: 8, rows: 8), "the glass shader did not compile")
        let character = try XCTUnwrap(CharacterStore().active)
        renderer.loadLens(from: character, kept: 1)
        XCTAssertTrue(renderer.hasLens, "the lens sheet did not load")

        // One frame, 384 by 317 points, as the whole scene; on the screen somewhere in the middle.
        let width = 384, height = 317
        let frame = CGRect(x: 300, y: 300, width: width, height: height)
        var behind = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                behind[i] = UInt8(x * 255 / (width - 1))
                behind[i + 1] = UInt8(y * 255 / (height - 1))
                behind[i + 2] = 128
            }
        }
        let behindImage = try XCTUnwrap(image(from: behind, width: width, height: height))
        let picture = BackdropPicture(texture: try XCTUnwrap(GlassRenderer.texture(from: behindImage, on: renderer.device)), rect: frame)

        var grid: [SIMD4<Float>] = []
        for row in 0...8 {
            for column in 0...8 {
                grid.append(SIMD4(Float(column) / 8 + Float(move.dx / 384), Float(row) / 8 + Float(move.dy / 317), Float(column) / 8, Float(row) / 8))
            }
        }
        let pose = GlassPose(grid: grid, cell: 0, origin: .zero, xAxis: CGVector(dx: width, dy: 0), yAxis: CGVector(dx: 0, dy: height),
                              body: CGRect(x: 0.183, y: 0.164, width: 0.633, height: 0.515))
        var look = GlassRenderer.Look()
        look.strength = strength
        look.tintAmount = 0
        look.glow = 0

        let target = try XCTUnwrap(renderer.device.makeTexture(descriptor: Self.drawable(width: width, height: height)))
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        let commands = try XCTUnwrap(renderer.device.makeCommandQueue()?.makeCommandBuffer())
        renderer.draw(into: commands, target: pass, size: CGSize(width: width, height: height), pose: pose, look: look,
                      backdrop: picture, window: frame)
        commands.commit()
        commands.waitUntilCompleted()

        var glass = [UInt8](repeating: 0, count: width * height * 4)
        target.getBytes(&glass, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        return (glass, behind, width, height)
    }

    /// The colour the glass shows at a point, in red, green, blue order. Points are pixels of the
    /// frame, from its top-left corner.
    private func colour(_ image: [UInt8], width: Int, x: Int, y: Int, blueFirst: Bool) -> (Int, Int, Int, Int) {
        let i = (y * width + x) * 4
        return blueFirst ? (Int(image[i + 2]), Int(image[i + 1]), Int(image[i]), Int(image[i + 3]))
                         : (Int(image[i]), Int(image[i + 1]), Int(image[i + 2]), Int(image[i + 3]))
    }

    @MainActor
    func testGlassShowsWhatIsBehindItInTheSamePlace() throws {
        let drawn = try draw(strength: 0)
        // Well inside the body, clear of its rounded rim: the desktop shows through unchanged.
        for (x, y) in [(192, 184), (192, 230), (150, 200), (240, 170), (120, 200), (260, 210)] {
            let shown = colour(drawn.glass, width: drawn.width, x: x, y: y, blueFirst: true)
            let behind = colour(drawn.behind, width: drawn.width, x: x, y: y, blueFirst: false)
            XCTAssertEqual(shown.0, behind.0, accuracy: 2, "red at (\(x), \(y))")
            XCTAssertEqual(shown.1, behind.1, accuracy: 2, "green at (\(x), \(y))")
            XCTAssertEqual(shown.2, behind.2, accuracy: 2, "blue at (\(x), \(y))")
            XCTAssertEqual(shown.3, 255, "opaque, as glass showing a picture of the screen is")
        }
        // Outside the body nothing is drawn: the window stays transparent there.
        for (x, y) in [(10, 10), (370, 300), (192, 40), (192, 290)] {
            XCTAssertEqual(colour(drawn.glass, width: drawn.width, x: x, y: y, blueFirst: true).3, 0, "transparent at (\(x), \(y))")
        }
    }

    @MainActor
    func testABodyMovedByTheSoftBodyShowsWhatIsNowBehindIt() throws {
        // The whole body thrown 30 points to the right and 20 down: a point it now covers must show
        // what is behind that point, not what was behind it where it rests.
        let moved = try draw(strength: 0, move: CGVector(dx: 30, dy: -20))
        for (x, y) in [(222, 204), (180, 220), (270, 190)] {
            let shown = colour(moved.glass, width: moved.width, x: x, y: y, blueFirst: true)
            let behind = colour(moved.behind, width: moved.width, x: x, y: y, blueFirst: false)
            XCTAssertEqual(shown.0, behind.0, accuracy: 2, "red at (\(x), \(y))")
            XCTAssertEqual(shown.1, behind.1, accuracy: 2, "green at (\(x), \(y))")
        }
    }

    @MainActor
    func testTheDesktopLooksMagnifiedThroughTheGlass() throws {
        let straight = try draw(strength: 0)
        let bent = try draw(strength: 1)

        // Left of the middle, where the glass has its full thickness: what is seen comes from a
        // little further towards the middle, so its red, which grows to the right, is higher than
        // that of the desktop at the same place. 120 is 50 points in from the rim, clear of it.
        let straightLeft = colour(straight.glass, width: straight.width, x: 120, y: 184, blueFirst: true)
        let bentLeft = colour(bent.glass, width: bent.width, x: 120, y: 184, blueFirst: true)
        XCTAssertEqual(straightLeft.0, 80, accuracy: 2, "unbent, the desktop shows as it is")
        XCTAssertEqual(bentLeft.0, 88, accuracy: 2, "seen from 12 points further in")

        // The further from the middle, the further in it is seen from: that is what magnifies.
        // Nearer the rim the glass thins out, and so bends less: at 100, seen from only 12 points further in.
        let bentNearRim = colour(bent.glass, width: bent.width, x: 100, y: 184, blueFirst: true)
        XCTAssertEqual(bentNearRim.0, 76, accuracy: 2)

        // Above the middle, what is seen comes from lower down: its green, which grows downwards, is higher.
        let straightAbove = colour(straight.glass, width: straight.width, x: 192, y: 130, blueFirst: true)
        let bentAbove = colour(bent.glass, width: bent.width, x: 192, y: 130, blueFirst: true)
        XCTAssertEqual(bentAbove.1, straightAbove.1 + 6, accuracy: 2)
        // And below it, from higher up.
        let straightBelow = colour(straight.glass, width: straight.width, x: 192, y: 240, blueFirst: true)
        let bentBelow = colour(bent.glass, width: bent.width, x: 192, y: 240, blueFirst: true)
        XCTAssertEqual(bentBelow.1, straightBelow.1 - 6, accuracy: 2)
    }

    @MainActor
    func testWithoutAPictureTheGlassIsStillASeenBody() throws {
        let renderer = try XCTUnwrap(GlassRenderer(columns: 8, rows: 8))
        renderer.loadLens(from: try XCTUnwrap(CharacterStore().active), kept: 1)
        let size = CGSize(width: 384, height: 317)
        var grid: [SIMD4<Float>] = []
        for row in 0...8 { for column in 0...8 { grid.append(SIMD4(Float(column) / 8, Float(row) / 8, Float(column) / 8, Float(row) / 8)) } }
        let pose = GlassPose(grid: grid, cell: 0, origin: .zero, xAxis: CGVector(dx: size.width, dy: 0), yAxis: CGVector(dx: 0, dy: size.height),
                              body: CGRect(x: 0.183, y: 0.164, width: 0.633, height: 0.515))
        let target = try XCTUnwrap(renderer.device.makeTexture(descriptor: Self.drawable(width: 384, height: 317)))
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        let commands = try XCTUnwrap(renderer.device.makeCommandQueue()?.makeCommandBuffer())
        var look = GlassRenderer.Look()
        look.opacity = 0.5
        renderer.draw(into: commands, target: pass, size: size, pose: pose, look: look, backdrop: nil, window: .zero)
        commands.commit()
        commands.waitUntilCompleted()
        var pixels = [UInt8](repeating: 0, count: 384 * 317 * 4)
        target.getBytes(&pixels, bytesPerRow: 384 * 4, from: MTLRegionMake2D(0, 0, 384, 317), mipmapLevel: 0)
        // The body is there, at the opacity asked for, and nothing is outside it.
        XCTAssertEqual(colour(pixels, width: 384, x: 192, y: 184, blueFirst: true).3, 128, accuracy: 1)
        XCTAssertEqual(colour(pixels, width: 384, x: 10, y: 10, blueFirst: true).3, 0)
    }

    // MARK: The sheets

    @MainActor
    func testTheBundledPetHasSheetsForGlassAndOthersNeedNot() throws {
        let store = CharacterStore()
        let jelly = try XCTUnwrap(store.characters.first { $0.id == "jelly" })
        XCTAssertTrue(jelly.canRefract)
        let sheet = try pixels(of: try XCTUnwrap(jelly.spriteSheetURL))
        let lens = try pixels(of: try XCTUnwrap(jelly.lensSheetURL))
        let highlights = try pixels(of: try XCTUnwrap(jelly.glassSheetURL))
        XCTAssertEqual(lens.width * 2, sheet.width, "the lens sheet is at half the sprite sheet's size")
        // Each row of the lens sheet is rounded to whole pixels on its own.
        XCTAssertEqual(lens.height * 2, sheet.height, accuracy: jelly.manifest.grid.rows)
        XCTAssertEqual(highlights.width, sheet.width)
        XCTAssertEqual(highlights.height, sheet.height)

        // The sheet of highlights lets the glass through: over most of the body it is see-through.
        // The lower half of the body in the first cell, well clear of the outline.
        var clear = 0
        var total = 0
        for y in 300..<440 {
            for x in 190..<480 {
                total += 1
                if highlights.pixels[(y * sheet.width + x) * 4 + 3] < 48 { clear += 1 }
            }
        }
        XCTAssertGreaterThan(Double(clear) / Double(total), 0.85, "mostly clear")

        let plain = try CharacterStore.loadCharacter(at: try plainPack(), bundled: false)
        XCTAssertFalse(plain.canRefract)
        XCTAssertNil(plain.glassSheetURL)
        XCTAssertNil(plain.lensSheetURL)
    }

    @MainActor
    func testTheSheetOfGlassHasNoFaceInIt() throws {
        let jelly = try XCTUnwrap(CharacterStore().characters.first { $0.id == "jelly" })
        let glass = try pixels(of: try XCTUnwrap(jelly.glassSheetURL))
        let details = try pixels(of: try XCTUnwrap(jelly.detailsSheetURL))

        // The face is drawn by the details alone, which follow the cursor. The sheet of glass lies
        // under them, and a face drawn into it too stays put: the pet then has two faces as soon as
        // it looks anywhere. (The eyes and the mouth are opaque dark green ink.)
        func ink(_ image: Pixels) -> [Bool] {
            (0..<(image.width * image.height)).map { i in
                let p = i * 4
                return image.pixels[p + 3] > 200 && image.pixels[p] < 70 && image.pixels[p + 1] < 120 && image.pixels[p + 2] < 110
            }
        }
        var glassInk = 0, faceInk = 0
        for (isGlass, isFace) in zip(ink(glass), ink(details)) {
            XCTAssertFalse(isGlass, "a face is drawn into the sheet of glass")
            if isFace { faceInk += 1 }
            if isGlass { glassInk += 1 }
        }
        XCTAssertGreaterThan(faceInk, 2000, "the details do have the face")
        XCTAssertEqual(glassInk, 0)
    }

    @MainActor
    func testLensSheetCoversTheSameSilhouetteAsTheArtwork() throws {
        let jelly = try XCTUnwrap(CharacterStore().characters.first { $0.id == "jelly" })
        let lens = try pixels(of: try XCTUnwrap(jelly.lensSheetURL))
        let sheet = try pixels(of: try XCTUnwrap(jelly.spriteSheetURL), width: lens.width, height: lens.height)

        // Wherever the artwork has body, the lens sheet has body, and nowhere else. The body of the
        // artwork is see-through glass itself, but nowhere fainter than 60 %.
        var mismatched = 0
        var covered = 0
        for i in 0..<(lens.width * lens.height) {
            let isBody = lens.pixels[i * 4 + 3] >= 128
            if isBody { covered += 1 }
            if isBody != (sheet.pixels[i * 4 + 3] >= 64) { mismatched += 1 }
        }
        XCTAssertGreaterThan(covered, lens.width * lens.height / 10, "a decent share of every cell is body")
        XCTAssertLessThan(Double(mismatched), Double(lens.width * lens.height) * 0.004, "only the anti-aliased edge can differ")
    }

    @MainActor
    func testLensSheetBendsLightOnlyNearTheRimAndNeverAtIt() throws {
        let jelly = try XCTUnwrap(CharacterStore().characters.first { $0.id == "jelly" })
        let lens = try pixels(of: try XCTUnwrap(jelly.lensSheetURL))
        let cellWidth = lens.width / 6, cellHeight = lens.height / 2

        /// The body's outline in the first cell, as a set of rows, from the pixels that are fully covered.
        func fullyCovered(_ y: Int) -> [Int] {
            (0..<cellWidth).filter { lens.pixels[(y * lens.width + $0) * 4 + 3] == 255 }
        }
        let middle = fullyCovered(180)
        let left = middle.first!, right = middle.last!
        // At the very rim almost nothing is bent, so that the picture joins up with the desktop
        // outside, and the rim is where the edge is.
        for x in [left, left + 1, right - 1, right] {
            let pixel = (lens.width * 180 + x) * 4
            XCTAssertEqual(Int(lens.pixels[pixel]), 128, accuracy: 12)
            XCTAssertGreaterThanOrEqual(lens.pixels[pixel + 2], 240)
        }
        // 18 points in: the glass is half thick and bends light towards the middle.
        let inward = (lens.width * 180 + (left + 18)) * 4
        XCTAssertGreaterThan(Int(lens.pixels[inward]), 128 + 24, "on the left, that is to the right")
        XCTAssertEqual(Int(lens.pixels[inward + 2]), 128, accuracy: 12)
        // 50 points in: full thickness, so flat again.
        let thick = (lens.width * 180 + (left + 50)) * 4
        XCTAssertEqual(lens.pixels[thick + 2], 0)
        XCTAssertEqual(Int(lens.pixels[thick]), 128, accuracy: 2)
        let centre = (lens.width * 180 + (left + right) / 2) * 4
        XCTAssertEqual(Int(lens.pixels[centre]), 128, accuracy: 1, "flat in the middle")
    }

    // MARK: The scene

    @MainActor
    func testTheSceneTellsTheGlassWhereTheBodyIsOnlyWhileItIsGlass() throws {
        let scene = PetScene(size: PetWindow.contentSize)
        try scene.apply(character: try XCTUnwrap(CharacterStore().active))

        XCTAssertTrue(scene.canRefract)
        XCTAssertFalse(scene.isRefracting, "glass is off until it is asked for: it takes permission to record the screen")
        XCTAssertNil(scene.glassPose())

        scene.setRefracting(true)
        XCTAssertTrue(scene.isRefracting)
        let pose = try XCTUnwrap(scene.glassPose())
        XCTAssertEqual(pose.grid.count, 81, "the soft body's grid, 8 by 8 cells")
        XCTAssertEqual(pose.cell, 0)
        // At rest, every node is where it rests.
        XCTAssertTrue(pose.grid.allSatisfy { $0.x == $0.z && $0.y == $0.w })
        let body = try XCTUnwrap(scene.currentCharacter?.manifest.body)
        XCTAssertEqual(pose.body.minX, body.x, accuracy: 0.0001)
        XCTAssertEqual(pose.body.height, body.height, accuracy: 0.0001)
        // The frame's bottom-left corner and size, in the scene.
        let sprite = scene.body
        XCTAssertEqual(pose.origin.x, scene.size.width / 2 - sprite.anchorPoint.x * sprite.size.width, accuracy: 0.001)
        XCTAssertEqual(pose.origin.y, scene.size.height / 23, accuracy: 0.001, "the space under the feet")
        XCTAssertEqual(pose.xAxis.dx, sprite.size.width, accuracy: 0.001)
        XCTAssertEqual(pose.yAxis.dy, sprite.size.height, accuracy: 0.001)

        // Poked, the body is drawn out of shape, and the glass is told so: it follows the shape the
        // sprite itself is drawn in, so that the two can never disagree.
        XCTAssertNil(sprite.warpGeometry)
        scene.playClickReaction(at: nil)
        scene.jelly.advance(by: 0.1, windowVelocity: nil, bodySize: sprite.size)
        // What the scene does on every frame it is drawn: the soft body's shape goes on the sprite.
        sprite.warpGeometry = scene.jelly.warpGeometry()
        XCTAssertNotNil(sprite.warpGeometry)
        let poked = try XCTUnwrap(scene.glassPose())
        XCTAssertFalse(poked.grid.allSatisfy { $0.x == $0.z && $0.y == $0.w })
        if let warp = sprite.warpGeometry as? SKWarpGeometryGrid {
            for (index, node) in poked.grid.enumerated() {
                let drawn = warp.destPosition(at: index), resting = warp.sourcePosition(at: index)
                XCTAssertEqual(node.x, drawn.x); XCTAssertEqual(node.y, drawn.y)
                XCTAssertEqual(node.z, resting.x); XCTAssertEqual(node.w, resting.y)
            }
        }

        scene.setRefracting(false)
        XCTAssertFalse(scene.isRefracting)
        XCTAssertNil(scene.glassPose())
    }

    @MainActor
    func testAsGlassTheSceneChangesFramesItselfSoTheGlassKeepsStep() throws {
        let scene = PetScene(size: PetWindow.contentSize)
        try scene.apply(character: try XCTUnwrap(CharacterStore().active))
        scene.setRefracting(true)
        // Talking: cells 2 and 0 take turns, 0.24 s each.
        scene.setState(.talking)
        XCTAssertEqual(scene.frameIndex, 0)
        let open = scene.body.texture
        XCTAssertNil(scene.body.action(forKey: "frames"), "as glass, the frames are changed by hand")
        XCTAssertNil(scene.body.children.first?.action(forKey: "frames"))

        scene.update(100)
        XCTAssertEqual(scene.frameIndex, 0, "the cycle starts with the first frame")
        scene.update(100.2)
        XCTAssertEqual(scene.frameIndex, 0)
        XCTAssertEqual(scene.glassPose()?.cell, 2, "the body starts on the first cell of the cycle, and so does the glass")
        scene.update(100.25)
        XCTAssertEqual(scene.frameIndex, 1)
        XCTAssertFalse(scene.body.texture === open, "the body is on the next cell")
        XCTAssertEqual(scene.glassPose()?.cell, 0, "and so is the glass")
        scene.update(100.75)
        XCTAssertEqual(scene.frameIndex, 3)
        scene.update(101.0)
        XCTAssertEqual(scene.frameIndex, 0, "and round again")

        // Drawn as it is in its sheet, SpriteKit animates the frames.
        scene.setRefracting(false)
        XCTAssertNotNil(scene.body.action(forKey: "frames"))
    }

    @MainActor
    func testGlassTakesThePetsColourChosenOrOwn() throws {
        let scene = PetScene(size: PetWindow.contentSize)
        try scene.apply(character: try XCTUnwrap(CharacterStore().active))
        XCTAssertEqual(scene.glassTint?.hexString, "#7CE6BB", "the artwork's own colour")

        scene.setBodyColor(NSColor(hex: "#FF8A00"))
        XCTAssertEqual(scene.glassTint?.hexString, "#FF8A00")
    }

    // MARK: The window

    /// Stands in for the capture of the screen, so that no test ever records anything.
    @MainActor
    private final class ScreenStandIn: BackdropSource {
        var picture: BackdropPicture?
        private(set) var isStarted = false
        var starts = 0
        func start() { guard !isStarted else { return }; isStarted = true; starts += 1 }
        func stop() { isStarted = false; picture = nil }
        func track(window: NSWindow) {
            guard isStarted, picture == nil else { return }
            // Some picture or other, once the window is known: where it was taken does not matter here.
            let device = try! XCTUnwrap(MTLCreateSystemDefaultDevice())
            picture = BackdropPicture(texture: GlassRenderer.texture(from: GlassTests.solidImage(), on: device)!, rect: ScreenGeometry.rect(of: window))
        }
    }

    @MainActor
    private func makeController() throws -> (PetWindowController, ScreenStandIn) {
        let controller = try PetWindowController(character: try XCTUnwrap(CharacterStore().active),
                                                 preferences: PetPreferences(defaults: MemoryDefaults()))
        // These are about the glass drawn from a picture of the screen; the window server's glass,
        // which needs none, has tests of its own (`WindowServerGlassTests`).
        controller.preferences.glassUsesScreenCapture = true
        // The system is never asked anything by a test, nor is the screen captured.
        let screen = ScreenStandIn()
        controller.makeScreenSource = { _ in screen }
        controller.screenCaptureAllowed = { true }
        controller.requestScreenCapture = { XCTFail("a test must not put up the system's prompt") }
        addTeardownBlock { @MainActor in controller.hide() }
        return (controller, screen)
    }

    @MainActor
    func testTheGlassIsDrawnOnAPaneUnderTheSceneOnlyWhileThePetIsGlass() throws {
        let (controller, screen) = try makeController()
        let host = try XCTUnwrap(controller.window.contentView)
        XCTAssertEqual(host.subviews, [controller.spriteView], "no pane while the pet is drawn as it is")
        XCTAssertNil(controller.backdrop, "and so nothing is captured")
        controller.hide()   // nothing is captured while the pet is not shown, either

        controller.show()
        controller.setRefraction(true)
        XCTAssertTrue(controller.isRefracting)
        XCTAssertTrue(controller.preferences.refractionEnabled, "the setting is kept")
        XCTAssertEqual(host.subviews.count, 2)
        let pane = try XCTUnwrap(host.subviews.first as? GlassView)
        XCTAssertFalse(pane.isHidden)
        XCTAssertFalse(pane.isOpaque, "the desktop must show through the pet's window")
        XCTAssertEqual(host.subviews.last, controller.spriteView, "the scene stays on top: that is where the mouse goes")
        XCTAssertEqual(pane.frame, controller.spriteView.frame, "and the two cover the same pixels")
        XCTAssertTrue(screen.isStarted)
        XCTAssertEqual(screen.starts, 1)

        controller.setRefraction(false)
        XCTAssertFalse(controller.isRefracting)
        XCTAssertFalse(controller.preferences.refractionEnabled)
        XCTAssertTrue(pane.isHidden, "a pane goes on showing the last picture drawn on it: so it is put out of sight")
        XCTAssertFalse(screen.isStarted, "and the screen is no longer captured")

        controller.show()
        controller.setRefraction(true)
        XCTAssertFalse(pane.isHidden)
    }

    @MainActor
    func testSwitchingTheGlassOnAsksForPermissionAndWaitsForIt() throws {
        let (controller, screen) = try makeController()
        controller.screenCaptureAllowed = { false }
        var asked = 0
        controller.requestScreenCapture = { asked += 1 }
        controller.show()

        // Switched on in the settings: the system is asked once, right then.
        controller.preferences.refractionEnabled = true
        XCTAssertEqual(asked, 1)
        XCTAssertTrue(controller.isRefracting, "the pet is glass from that moment")
        XCTAssertFalse(controller.hasBackdrop, "with no desktop behind it yet")
        XCTAssertFalse(screen.isStarted, "and nothing is captured until the user allows it")
        XCTAssertEqual(screen.starts, 0)

        // The user allows it while the pet is running.
        controller.screenCaptureAllowed = { true }
        let aMoment = expectation(description: "looked again")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { aMoment.fulfill() }
        wait(for: [aMoment], timeout: 4)
        XCTAssertTrue(screen.isStarted, "the capture starts without the app having to be started again")
        XCTAssertEqual(screen.starts, 1)
        XCTAssertEqual(asked, 1, "but the user is not asked a second time")
    }

    @MainActor
    func testHidingThePetStopsTheCaptureAndShowingItStartsItAgain() throws {
        let (controller, screen) = try makeController()
        controller.show()
        controller.setRefraction(true)
        controller.hide()
        XCTAssertFalse(screen.isStarted, "nothing is on screen: there is nothing to show the desktop through")
        controller.show()
        XCTAssertTrue(screen.isStarted)
    }

    @MainActor
    func testTheTestPatternStandsInForTheScreenWithoutAskingForIt() throws {
        let (controller, _) = try makeController()
        controller.screenCaptureAllowed = { false }
        controller.requestScreenCapture = { XCTFail("the test pattern takes no permission") }
        controller.show()
        controller.showPatternThroughGlass()

        XCTAssertTrue(controller.isRefracting)
        XCTAssertTrue(controller.backdrop is PatternBackdropSource)
        controller.backdrop?.track(window: controller.window)
        XCTAssertTrue(controller.hasBackdrop, "the pattern is there at once")
        XCTAssertFalse(controller.preferences.refractionEnabled, "and nothing is kept of it")
    }

    // MARK: How much of the sheets is kept

    @MainActor
    func testASmallPetKeepsOnlyTheSheetDetailItCanShow() {
        // The bundled sheets have frames 672 pixels wide: what the largest pet needs on a Retina screen.
        let full: CGFloat = 672

        // The sizes the menu offers, on a Retina screen, with the frames they show in pixels.
        // Half size: 218 pixels, met by frames of 210.
        XCTAssertEqual(PetScene.SheetDetail.fitting(framePixels: 218, fullFramePixels: full).kept, 0.3125)
        XCTAssertEqual(PetScene.SheetDetail.fitting(framePixels: 326, fullFramePixels: full).kept, 0.5, "small")
        // Normal size: 435 pixels, met by frames of 420.
        XCTAssertEqual(PetScene.SheetDetail.fitting(framePixels: 435, fullFramePixels: full).kept, 0.625)
        // Large: 544 pixels, which frames of 504 still pass for: 7 % short.
        XCTAssertEqual(PetScene.SheetDetail.fitting(framePixels: 544, fullFramePixels: full).kept, 0.75)
        // Extra large, 653 pixels, is past what frames of 588 can pass for.
        XCTAssertEqual(PetScene.SheetDetail.fitting(framePixels: 653, fullFramePixels: full).kept, 1)
        // Past that the whole resolution is needed too: twice the size.
        XCTAssertEqual(PetScene.SheetDetail.fitting(framePixels: 870, fullFramePixels: full).kept, 1)
        // Art that is smaller than its frames to begin with is never cut down.
        XCTAssertEqual(PetScene.SheetDetail.fitting(framePixels: 300, fullFramePixels: 100).kept, 1)
    }

    @MainActor
    func testTheSheetsAreLoadedAtTheDetailOfThePetsSizeAndFollowItWhenItChanges() throws {
        let scene = PetScene(size: PetWindow.contentSize)
        try scene.apply(character: try XCTUnwrap(CharacterStore().active))

        // Normal size, on a Retina screen: five eighths of the resolution, so frames of 420 pixels.
        XCTAssertEqual(scene.detail.kept, 0.625)
        XCTAssertEqual(try XCTUnwrap(scene.body.texture).size().width, 420, accuracy: 0.01)
        let details = try XCTUnwrap(scene.body.children.first as? SKSpriteNode)
        XCTAssertEqual(try XCTUnwrap(details.texture).size().width, 420, accuracy: 0.01)

        // Twice the size needs everything; half the size less than a tenth of the pixels.
        scene.size = CGSize(width: 420, height: 460)
        scene.relayout()
        XCTAssertEqual(scene.detail.kept, 1)
        XCTAssertEqual(try XCTUnwrap(scene.body.texture).size().width, 672, accuracy: 0.01)

        scene.size = CGSize(width: 105, height: 115)
        scene.relayout()
        XCTAssertEqual(scene.detail.kept, 0.3125)
        XCTAssertEqual(try XCTUnwrap(scene.body.texture).size().width, 210, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(details.texture).size().width, 210, accuracy: 0.01, "the face follows")

        // A size within the same detail does not load everything again.
        let sheet = scene.sheetTexture
        scene.size = CGSize(width: 110, height: 120)
        scene.relayout()
        XCTAssertTrue(scene.sheetTexture === sheet)
    }

    @MainActor
    func testReducingASheetKeepsWholeFramesAndTheirColours() throws {
        // A sheet of two frames: red and blue.
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = try XCTUnwrap(CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 800,
                                              space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
        context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        context.fill(CGRect(x: 100, y: 0, width: 100, height: 100))
        let sheet = try XCTUnwrap(context.makeImage())

        let reduced = PetScene.reduced(sheet, to: PetScene.SheetDetail(kept: 0.375), grid: PetGrid(columns: 2, rows: 1))
        XCTAssertEqual(reduced.width, 76, "a frame stays 38 whole pixels wide")
        XCTAssertEqual(reduced.height, 38)
        let pixels = try XCTUnwrap(CGContext(data: nil, width: 76, height: 38, bitsPerComponent: 8, bytesPerRow: 304,
                                            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        pixels.draw(reduced, in: CGRect(x: 0, y: 0, width: 76, height: 38))
        let data = try XCTUnwrap(pixels.data).assumingMemoryBound(to: UInt8.self)
        let left = data[(19 * 76 + 19) * 4], right = data[(19 * 76 + 57) * 4 + 2]
        XCTAssertGreaterThan(left, 240)
        XCTAssertLessThan(data[(19 * 76 + 19) * 4 + 2], 15)
        XCTAssertGreaterThan(right, 240)

        // Full detail is the sheet itself.
        XCTAssertTrue(PetScene.reduced(sheet, to: .full, grid: PetGrid(columns: 2, rows: 1)) === sheet)
    }

    // MARK: Help

    /// A texture the glass can be drawn into and read back from.
    private static func drawable(width: Int, height: Int) -> MTLTextureDescriptor {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        return descriptor
    }

    /// An opaque grey image, for textures whose contents do not matter.
    private static func solidImage() -> CGImage {
        let context = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        return context.makeImage()!
    }

    /// An image out of red, green, blue and alpha bytes, a row at a time from the top.
    private func image(from pixels: [UInt8], width: Int, height: Int) -> CGImage? {
        let data = Data(pixels) as CFData
        guard let provider = CGDataProvider(data: data) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    private func plainPack() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("DesktopPetGlass-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let sheet = try TestImageFactory.makePNG(filename: "sheet.png")
        try FileManager.default.moveItem(at: sheet, to: directory.appendingPathComponent("spritesheet.png"))
        let manifest: [String: Any] = [
            "id": "pack-plain", "displayName": "普通", "spriteSheet": "spritesheet.png",
            "grid": ["columns": 1, "rows": 1], "stateFrames": ["idle": [0]], "frameDuration": 0.24,
        ]
        try JSONSerialization.data(withJSONObject: manifest).write(to: directory.appendingPathComponent("pet.json"))
        return directory
    }

    private struct Pixels {
        let pixels: [UInt8]
        let width: Int
        let height: Int
    }

    /// The red, green, blue and alpha of an image, a row at a time from the top.
    private func pixels(of url: URL, width: Int? = nil, height: Int? = nil) throws -> Pixels {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let width = width ?? image.width, height = height ?? image.height
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                               space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var data = [UInt8](repeating: 0, count: width * height * 4)
        try XCTUnwrap(context.data).withMemoryRebound(to: UInt8.self, capacity: data.count) { data = Array(UnsafeBufferPointer(start: $0, count: data.count)) }
        return Pixels(pixels: data, width: width, height: height)
    }
}
