import AppKit
import SpriteKit

/// What can be seen in the pet's belly: the files it has eaten, afloat in the body and slowly
/// dissolving. They are drawn between the body and the face, follow the body's shape as it bends,
/// and slosh about when it is moved. This only draws; `Stomach` looks after the files themselves.
@MainActor
final class Belly {
    /// How the body lies this frame.
    struct Place {
        /// Scene coordinates of a point of the body: x from its middle and y from its base, both in body heights.
        let point: (CGPoint) -> CGPoint
        let bodyHeight: CGFloat
        /// How far the body is turned.
        let angle: CGFloat
        /// The window's corner on the screen: the contents feel the window move.
        let windowOrigin: CGPoint
        /// The colour things take on as they dissolve.
        let tint: NSColor
    }

    private enum Stage {
        /// On its way in: from where it was dropped, through the mouth, down to its place.
        case goingDown(from: CGPoint, since: TimeInterval?, delay: TimeInterval)
        case afloat
        /// On its way out through the mouth again.
        case comingUp(since: TimeInterval?)
        /// On its way to a folder: up and off.
        case sentOff(since: TimeInterval?)
    }

    private struct Item {
        let id: UUID
        let node: SKSpriteNode
        let slot: Int
        let eatenAt: Date
        let duration: TimeInterval
        let seed: CGFloat
        var stage: Stage
        var picture: CGImage?
        /// Out of sight, while it is being dragged about.
        var isAway = false
        var isKept: Bool { eatenAt == Belly.kept }
        /// Where it floats, away from its place, and how fast it moves there; in body heights.
        var offset = CGPoint.zero
        var velocity = CGVector.zero
        var nextBubbleAt: TimeInterval?
    }

    /// Goes into the scene, between the body (0) and the face (1).
    let root = SKNode()
    private var items: [Item] = []
    private var lastUpdate: TimeInterval?
    private var lastSpot: CGPoint?
    private var lastSpeed: CGVector?
    /// The time, for how far digestion has got. Tests set their own.
    var clock: () -> Date = { Date() }

    var isEmpty: Bool { items.isEmpty }
    var count: Int { items.count }
    /// Nothing in there, and no bubbles left of what was.
    var isQuiet: Bool { items.isEmpty && bubbles.isEmpty }

    /// Given for when it was eaten, it is only held: it does not dissolve, and can be pulled out.
    nonisolated static let kept = Date.distantFuture

    /// Whether what is in there only floats: nothing going down or coming up, and no bubbles.
    var isStill: Bool { bubbles.isEmpty && items.allSatisfy { if case .afloat = $0.stage { return $0.isKept }; return false } }

    static let mouth = CGPoint(x: 0, y: 0.30)
    /// Where things come to float, clear of the face: to either side of it, then under the mouth.
    static let slots = [CGPoint(x: 0.47, y: 0.23), CGPoint(x: -0.47, y: 0.23), CGPoint(x: 0, y: 0.13)]
    /// The size of a freshly eaten file.
    static let size: CGFloat = 0.38
    /// To the mouth, and from the mouth to the belly.
    static let intakeTime: TimeInterval = 0.34
    static let sinkTime: TimeInterval = 0.55
    static let exitTime: TimeInterval = 0.75
    static let sendTime: TimeInterval = 0.45
    /// Between two files dropped together.
    static let gap: TimeInterval = 0.4

    init() { root.zPosition = 0.5 }

    // MARK: - In and out

    /// Takes in a file dropped at `point` (scene coordinates), after `delay` seconds.
    func swallow(id: UUID, picture: CGImage?, from point: CGPoint, eatenAt: Date, duration: TimeInterval, delay: TimeInterval = 0) {
        add(id: id, picture: picture, eatenAt: eatenAt, duration: duration, stage: .goingDown(from: point, since: nil, delay: delay))
    }

    /// Has a file in there without its having been seen to go down.
    func hold(id: UUID, picture: CGImage?, eatenAt: Date, duration: TimeInterval) {
        add(id: id, picture: picture, eatenAt: eatenAt, duration: duration, stage: .afloat)
    }

    private func add(id: UUID, picture: CGImage?, eatenAt: Date, duration: TimeInterval, stage: Stage) {
        let taken = Set(items.map(\.slot))
        let slot = Self.slots.indices.first { !taken.contains($0) } ?? items.count % Self.slots.count
        let node = SKSpriteNode(texture: picture.map { SKTexture(cgImage: $0) })
        node.shader = Self.shader
        node.isHidden = true
        root.addChild(node)
        items.append(Item(id: id, node: node, slot: slot, eatenAt: eatenAt, duration: max(duration, 0.1),
                          seed: CGFloat.random(in: 0...50), stage: stage, picture: picture))
    }

    /// Gets the drawing ready while a file is still only being held out: the first use of the shader
    /// has to be translated for the graphics card, which would hold the pet up just as it swallows.
    func warmUp() {
        guard !isWarm else { return }
        isWarm = true
        let node = SKSpriteNode(texture: Self.bubbleTexture, size: CGSize(width: 1, height: 1))
        node.shader = Self.shader
        node.alpha = 0.01
        root.addChild(node)
        node.run(.sequence([.wait(forDuration: 0.3), .removeFromParent()]))
    }
    private var isWarm = false

    /// A better picture of a file already in there.
    func setPicture(_ picture: CGImage, for id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].node.texture = SKTexture(cgImage: picture)
        items[index].picture = picture
    }

    /// The thing held at this point of the scene, if it has come to rest.
    func heldItem(at point: CGPoint) -> UUID? {
        func distance(_ item: Item) -> CGFloat { hypot(point.x - item.node.position.x, point.y - item.node.position.y) }
        return items.filter { item in
            guard item.isKept, case .afloat = item.stage, !item.node.isHidden else { return false }
            // Small as it is on a small pet, it has to be easy to take hold of.
            return distance(item) < max(item.node.size.width * 0.5, 12)
        }.min { distance($0) < distance($1) }?.id
    }

    /// What it looks like, and how large.
    func look(of id: UUID) -> (picture: CGImage?, size: CGSize)? {
        items.first { $0.id == id }.map { ($0.picture, $0.node.size) }
    }

    /// Takes it out of sight, or shows it again.
    func setAway(_ isAway: Bool, _ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].isAway = isAway
    }

    /// Out again, the way it came.
    func spitOut(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].stage = .comingUp(since: nil)
    }

    /// Off to where it is sent.
    func sendOff(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].stage = .sentOff(since: nil)
    }

    /// Digested: nothing is left of it.
    func finish(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].node.removeFromParent()
        items.remove(at: index)
    }

    /// How far a file is digested, 0…1.
    func progress(of id: UUID) -> Double? {
        items.first { $0.id == id }.map(progress)
    }

    private func progress(_ item: Item) -> Double {
        min(max(clock().timeIntervalSince(item.eatenAt) / item.duration, 0), 1)
    }

    /// Where a file is drawn, in scene coordinates; `nil` when it is not to be seen.
    func position(of id: UUID) -> CGPoint? {
        items.first { $0.id == id && !$0.node.isHidden }?.node.position
    }

    // MARK: - Every frame

    func update(_ now: TimeInterval, place: Place) {
        let step = lastUpdate.map { min(max(now - $0, 0), 0.1) } ?? 0
        lastUpdate = now
        guard !items.isEmpty, place.bodyHeight > 0 else {
            lastSpot = nil
            lastSpeed = nil
            for bubble in bubbles { bubble.node.removeFromParent() }
            bubbles = []
            return
        }
        let jolt = self.jolt(place: place, step: step)
        let tint = Self.vector(place.tint)
        var gone: [UUID] = []
        for index in items.indices {
            slosh(&items[index], jolt: jolt, step: step)
            if !draw(&items[index], now: now, place: place, tint: tint) { gone.append(items[index].id) }
        }
        for id in gone { finish(id) }
        updateBubbles(now, place: place)
    }

    /// The change in the belly's own speed since the last frame, in body heights per second.
    private func jolt(place: Place, step: TimeInterval) -> CGVector {
        let middle = place.point(Self.slots[0])
        let spot = CGPoint(x: (middle.x + place.windowOrigin.x) / place.bodyHeight, y: (middle.y + place.windowOrigin.y) / place.bodyHeight)
        defer { lastSpot = spot }
        guard step > 0, let before = lastSpot else { return .zero }
        let speed = CGVector(dx: (spot.x - before.x) / step, dy: (spot.y - before.y) / step)
        defer { lastSpeed = speed }
        // Further than anyone throws it: it was put somewhere else, or changed its size.
        guard hypot(speed.dx, speed.dy) < 60, let last = lastSpeed else { return .zero }
        return CGVector(dx: speed.dx - last.dx, dy: speed.dy - last.dy)
    }

    /// The contents lag behind the body and swing back, as things afloat in something thick do.
    private func slosh(_ item: inout Item, jolt: CGVector, step: TimeInterval) {
        item.velocity.dx -= jolt.dx * 0.35
        item.velocity.dy -= jolt.dy * 0.2
        let steps = max(Int((step * 120).rounded(.up)), 1), h = CGFloat(step) / CGFloat(steps)
        for _ in 0..<steps {
            item.velocity.dx += (-45 * item.offset.x - 5.5 * item.velocity.dx) * h
            item.velocity.dy += (-60 * item.offset.y - 7 * item.velocity.dy) * h
            item.offset.x += item.velocity.dx * h
            item.offset.y += item.velocity.dy * h
        }
        // Never out through the skin.
        let reach = item.slot == 2 ? CGPoint(x: 0.22, y: 0.03) : CGPoint(x: 0.05, y: 0.05)
        if abs(item.offset.x) > reach.x { item.offset.x = item.offset.x < 0 ? -reach.x : reach.x; item.velocity.dx *= -0.3 }
        if abs(item.offset.y) > reach.y { item.offset.y = item.offset.y < 0 ? -reach.y : reach.y; item.velocity.dy *= -0.3 }
    }

    /// Puts the item where it is this frame. Returns false once it has left.
    private func draw(_ item: inout Item, now: TimeInterval, place: Place, tint: vector_float3) -> Bool {
        let done = CGFloat(progress(item))
        let node = item.node
        let bob = CGFloat(now) + item.seed
        // Shrinks as it dissolves.
        let full = Self.size * (item.slot == 2 ? 0.62 : 1) * (1 - 0.32 * done) * place.bodyHeight
        let slot = Self.slots[item.slot]
        let home = CGPoint(x: slot.x + item.offset.x + sin(bob * 0.6) * 0.012,
                           y: slot.y - 0.04 * done + item.offset.y + sin(bob * 0.9) * 0.014)
        let tilt = place.angle + sin(bob * 0.5) * 0.07 - item.velocity.dx * 0.12
        var size = full, dissolved = done
        node.isHidden = false
        // Each at a height of its own: at the same one they would be drawn in any order.
        node.zPosition = CGFloat(item.slot) * 0.01
        node.alpha = 1

        switch item.stage {
        case .goingDown(let from, let since, let delay):
            guard let since else {
                item.stage = .goingDown(from: from, since: now + delay, delay: delay)
                node.isHidden = delay > 0
                node.position = from
                node.size = CGSize(width: full, height: full)
                setLook(node, dissolved: 0, seed: item.seed, tint: tint, soak: 0)
                return true
            }
            let time = now - since
            if time < 0 { node.isHidden = true; return true }
            dissolved = 0
            if time < Self.intakeTime {
                // Sucked in: faster and smaller the nearer it gets.
                let t = CGFloat(time / Self.intakeTime), eased = t * t
                node.zPosition = 1.5
                node.position = Self.between(from, place.point(Self.mouth), eased)
                size = full * (1 - 0.78 * eased)
                node.zRotation = place.angle + eased * 0.5
                setLook(node, dissolved: 0, seed: item.seed, tint: tint, soak: 0)
            } else if time < Self.intakeTime + Self.sinkTime {
                // Through the mouth and down, opening out again.
                let t = CGFloat((time - Self.intakeTime) / Self.sinkTime), eased = 1 - (1 - t) * (1 - t) * (1 - t)
                node.position = place.point(Self.between(Self.mouth, home, eased))
                size = full * (0.22 + 0.78 * eased)
                node.zRotation = place.angle + (tilt - place.angle) * eased + 0.5 * (1 - eased)
                setLook(node, dissolved: 0, seed: item.seed, tint: tint, soak: eased)
            } else {
                item.stage = .afloat
                fallthrough
            }
        case .afloat:
            node.position = place.point(home)
            node.zRotation = tilt
            setLook(node, dissolved: dissolved, seed: item.seed, tint: tint, soak: 1)
            if !item.isKept { fizz(&item, now: now, place: place) }
        case .comingUp(let since):
            guard let since else { item.stage = .comingUp(since: now); return true }
            let t = CGFloat((now - since) / Self.exitTime)
            guard t < 1 else { return false }
            if t < 0.3 {
                let up = t / 0.3
                node.position = place.point(Self.between(home, Self.mouth, up * up))
                size = full * (1 - 0.7 * up)
            } else {
                // Out in a little arc over its head, fading as it goes: the real one never left.
                let out = (t - 0.3) / 0.7
                let mouth = place.point(Self.mouth)
                node.zPosition = 1.5
                node.position = CGPoint(x: mouth.x + out * 0.55 * place.bodyHeight,
                                        y: mouth.y + (2.0 * out - 1.25 * out * out) * place.bodyHeight)
                size = full * (0.3 + 0.7 * min(out * 2, 1))
                node.zRotation = -out * 1.2
                node.alpha = out < 0.6 ? 1 : (1 - out) / 0.4
            }
            setLook(node, dissolved: dissolved, seed: item.seed, tint: tint, soak: 0.4)
        case .sentOff(let since):
            guard let since else { item.stage = .sentOff(since: now); return true }
            let t = CGFloat((now - since) / Self.sendTime)
            guard t < 1 else { return false }
            node.zPosition = 1.5
            node.position = place.point(Self.between(home, CGPoint(x: home.x, y: 1.5), t * t))
            node.zRotation = tilt * (1 - t)
            size = full * (1 - 0.65 * t)
            node.alpha = min((1 - t) / 0.4, 1)
            setLook(node, dissolved: 0, seed: item.seed, tint: tint, soak: 1 - t)
        }
        node.size = CGSize(width: size, height: size)
        if item.isAway { node.isHidden = true }
        return true
    }

    private static func between(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
        CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
    }

    /// Now and then a little bubble comes off it and rises through the body.
    private func fizz(_ item: inout Item, now: TimeInterval, place: Place) {
        guard let next = item.nextBubbleAt else {
            item.nextBubbleAt = now + Double.random(in: 0.5...2)
            return
        }
        guard now >= next else { return }
        item.nextBubbleAt = now + Double.random(in: 1.2...3)
        let node = SKSpriteNode(texture: Self.bubbleTexture)
        node.zPosition = 0.1
        node.alpha = 0
        root.addChild(node)
        let slot = Self.slots[item.slot], reach = item.node.size.width / place.bodyHeight
        bubbles.append(Bubble(node: node, from: CGPoint(x: slot.x + item.offset.x + CGFloat.random(in: -0.3...0.3) * reach,
                                                        y: slot.y + CGFloat.random(in: -0.1...0.3) * reach),
                              drift: CGFloat.random(in: -0.04...0.04), size: CGFloat.random(in: 0.05...0.1), since: now))
    }

    private struct Bubble {
        let node: SKSpriteNode
        /// Where it came off, in the body's own measure, so that it stays inside however that bends.
        let from: CGPoint
        let drift: CGFloat
        let size: CGFloat
        let since: TimeInterval
    }
    private var bubbles: [Bubble] = []
    private static let bubbleTime: TimeInterval = 1.5

    private func updateBubbles(_ now: TimeInterval, place: Place) {
        bubbles.removeAll { bubble in
            let t = CGFloat((now - bubble.since) / Self.bubbleTime)
            guard t < 1 else { bubble.node.removeFromParent(); return true }
            bubble.node.position = place.point(CGPoint(x: bubble.from.x + bubble.drift * t, y: bubble.from.y + 0.26 * t * t))
            bubble.node.size = CGSize(width: bubble.size * place.bodyHeight, height: bubble.size * place.bodyHeight)
            bubble.node.alpha = 0.9 * min(t / 0.17, (1 - t) / 0.27, 1)
            return false
        }
    }

    private func setLook(_ node: SKSpriteNode, dissolved: CGFloat, seed: CGFloat, tint: vector_float3, soak: CGFloat) {
        node.setValue(SKAttributeValue(float: Float(dissolved)), forAttribute: "a_done")
        node.setValue(SKAttributeValue(float: Float(seed)), forAttribute: "a_seed")
        node.setValue(SKAttributeValue(float: Float(soak)), forAttribute: "a_soak")
        node.setValue(SKAttributeValue(vectorFloat3: tint), forAttribute: "a_tint")
    }

    // MARK: - Pictures

    /// Eats a picture away from its edges in, in ragged patches, as it goes soft and takes on the
    /// body's colour. `a_done` is how far that has got; `a_soak` how much it is under the surface.
    private static let shader: SKShader = {
        let shader = SKShader(source: """
        float belly_hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
        float belly_noise(vec2 p) {
            vec2 i = floor(p), f = fract(p);
            f = f * f * (3.0 - 2.0 * f);
            return mix(mix(belly_hash(i), belly_hash(i + vec2(1.0, 0.0)), f.x),
                       mix(belly_hash(i + vec2(0.0, 1.0)), belly_hash(i + vec2(1.0, 1.0)), f.x), f.y);
        }
        void main() {
            vec2 at = v_tex_coord;
            float soft = a_soak * (0.006 + 0.045 * a_done);
            vec2 uv = at + soft * vec2(sin(at.y * 9.0 + u_time * 1.1 + a_seed), cos(at.x * 8.0 + u_time * 0.9 + a_seed));
            uv = clamp(uv, 0.0, 1.0);
            vec4 colour = texture2D(u_texture, uv);
            float inward = 1.0 - clamp(length(at - 0.5) * 1.45, 0.0, 1.0);
            float grain = belly_noise(at * 6.0 + a_seed) * 0.65 + belly_noise(at * 14.0 + a_seed) * 0.35;
            float hold = inward * 0.62 + grain * 0.38;
            float front = a_done * 1.0 - 0.06;
            float left = a_done <= 0.0 ? 1.0 : smoothstep(front - 0.05, front + 0.05, hold);
            float rim = a_done <= 0.0 ? 0.0 : left * (1.0 - smoothstep(front + 0.03, front + 0.16, hold));
            float tinge = a_soak * (0.14 + 0.42 * a_done);
            vec3 paint = mix(colour.rgb, a_tint * colour.a, tinge);
            paint = mix(paint, mix(a_tint, vec3(1.0), 0.6) * colour.a, rim * 0.6);
            float solid = left * (1.0 - a_soak * 0.12 - a_done * 0.18);
            gl_FragColor = vec4(paint, colour.a) * solid * v_color_mix.a;
        }
        """)
        shader.attributes = [
            SKAttribute(name: "a_done", type: .float), SKAttribute(name: "a_seed", type: .float),
            SKAttribute(name: "a_soak", type: .float), SKAttribute(name: "a_tint", type: .vectorFloat3),
        ]
        return shader
    }()

    private static func vector(_ colour: NSColor) -> vector_float3 {
        let c = colour.usingColorSpace(.sRGB) ?? .white
        return vector_float3(Float(c.redComponent), Float(c.greenComponent), Float(c.blueComponent))
    }

    /// A picture fitted into a transparent square, small enough for what the largest pet can show.
    static func square(_ image: NSImage, pixels: Int = 192) -> CGImage? {
        guard image.size.width > 0, image.size.height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let side = CGFloat(pixels), scale = side / max(image.size.width, image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        context.interpolationQuality = .high
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        image.draw(in: NSRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }

    /// A picture for several files at once: with their number on it.
    static func numbered(_ picture: CGImage?, _ count: Int) -> CGImage? {
        guard count > 1, let picture else { return picture }
        let image = NSImage(size: NSSize(width: 192, height: 192), flipped: false) { box in
            NSImage(cgImage: picture, size: box.size).draw(in: box)
            let text = NSAttributedString(string: count > 99 ? "99+" : "\(count)", attributes: [
                .font: NSFont.systemFont(ofSize: 50, weight: .bold), .foregroundColor: NSColor.white,
            ])
            let size = text.size(), width = max(size.width + 30, 72)
            let badge = NSRect(x: 188 - width, y: 116, width: width, height: 72)
            NSColor(hex: "#FF5B55")!.setFill()
            NSBezierPath(roundedRect: badge, xRadius: 36, yRadius: 36).fill()
            text.draw(at: NSPoint(x: badge.midX - size.width / 2, y: badge.midY - size.height / 2))
            return true
        }
        return square(image)
    }

    /// A small clear bubble: a bright rim and a glint.
    private static let bubbleTexture: SKTexture = {
        let side = 32
        let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.22))
        context.fillEllipse(in: CGRect(x: 3, y: 3, width: 26, height: 26))
        context.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.9))
        context.setLineWidth(3)
        context.strokeEllipse(in: CGRect(x: 3, y: 3, width: 26, height: 26))
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fillEllipse(in: CGRect(x: 9, y: 17, width: 6, height: 6))
        return SKTexture(cgImage: context.makeImage()!)
    }()
}
