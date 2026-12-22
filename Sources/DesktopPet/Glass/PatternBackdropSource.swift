import AppKit
import CoreText
import Metal

/// A stand-in for the screen behind the pet: a test pattern, put on the screen and in the picture
/// alike. For looking at what the glass does without recording anyone's screen
/// (`--demo refraction`).
@MainActor
final class PatternBackdropSource: BackdropSource {
    private let device: MTLDevice
    private var tracker = AreaTracker()
    private var panel: NSPanel?
    private var displayID = CGMainDisplayID()
    private(set) var picture: BackdropPicture?
    /// The pattern as last drawn, for pictures of the pet made offscreen.
    private(set) var image: CGImage?

    var isStarted: Bool { panel != nil }

    init(device: MTLDevice) {
        self.device = device
    }

    func start() {
        guard panel == nil else { return }
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = true
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.floatingWindow)))
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.contentView = PatternView()
        panel.orderFrontRegardless()
        self.panel = panel
    }

    func stop() {
        panel?.orderOut(nil)
        panel = nil
        picture = nil
        image = nil
        tracker = AreaTracker()
    }

    func track(window: NSWindow) {
        guard let panel else { return }
        displayID = ScreenGeometry.displayID(of: window)
        guard let area = tracker.update(window: ScreenGeometry.rect(of: window), display: CGDisplayBounds(displayID)) else { return }
        panel.setFrame(
            CGRect(x: area.minX, y: ScreenGeometry.primaryHeight - area.maxY, width: area.width, height: area.height),
            display: true
        )
        let scale = window.backingScaleFactor
        guard let image = Self.pattern(area: area, scale: scale),
              let texture = GlassRenderer.texture(from: image, on: device) else { return }
        self.image = image
        picture = BackdropPicture(texture: texture, rect: area)
    }

    // MARK: - The pattern

    /// Light and dark squares, 100 points each, so that the glass is seen over both at once, as
    /// desktops come in both. On them a line every 20 points; a red line down and a blue one along
    /// the edges of the squares, where they cross a disc of pure colour and its coordinates in
    /// figures. So that bending, magnifying and the parting of red from blue all show.
    ///
    /// It is tied to the screen, not to the window, so that what the glass shows can be checked
    /// against what is around it. `area` is the part of the screen to draw, in screen coordinates.
    static func draw(_ context: CGContext, area: CGRect, scale: CGFloat) {
        context.saveGState()
        context.scaleBy(x: scale, y: scale)
        // From here on points are screen points: y downwards from the top of the screen.
        context.translateBy(x: -area.minX, y: area.maxY)
        context.scaleBy(x: 1, y: -1)

        /// The multiples of `step` from where a span of the screen starts to where it ends, in
        /// points: the one it starts in too, so that nothing at its edge is left out.
        func multiples(of step: Int, from low: CGFloat, to high: CGFloat) -> [CGFloat] {
            guard high >= 0 else { return [] }
            let first = max(Int(low / CGFloat(step)), 0), last = max(Int(high / CGFloat(step)), first)
            return (first...last).map { CGFloat($0 * step) }
        }
        let edges = multiples(of: 100, from: area.minX, to: area.maxX)
        let levels = multiples(of: 100, from: area.minY, to: area.maxY)

        /// Whether a crossing is in a dark square.
        func dark(_ x: CGFloat, _ y: CGFloat) -> Bool { (Int(x / 100) + Int(y / 100)) % 2 == 0 }

        for isDark in [true, false] {
            context.setFillColor(red: isDark ? 0.16 : 0.93, green: isDark ? 0.18 : 0.95,
                                 blue: isDark ? 0.23 : 0.97, alpha: 1)
            for level in levels {
                for edge in edges where dark(edge, level) == isDark {
                    context.fill(CGRect(x: edge, y: level, width: 100, height: 100).intersection(area))
                }
            }
        }

        context.setStrokeColor(red: 0.55, green: 0.58, blue: 0.62, alpha: 1)
        context.setLineWidth(0.5)
        for x in multiples(of: 20, from: area.minX, to: area.maxX) {
            context.move(to: CGPoint(x: x, y: area.minY))
            context.addLine(to: CGPoint(x: x, y: area.maxY))
        }
        for y in multiples(of: 20, from: area.minY, to: area.maxY) {
            context.move(to: CGPoint(x: area.minX, y: y))
            context.addLine(to: CGPoint(x: area.maxX, y: y))
        }
        context.strokePath()

        context.setLineWidth(2)
        let uprights = edges, crossbars = levels
        context.setStrokeColor(red: 0.85, green: 0.25, blue: 0.30, alpha: 1)
        for x in uprights {
            context.move(to: CGPoint(x: x, y: area.minY))
            context.addLine(to: CGPoint(x: x, y: area.maxY))
        }
        context.setStrokeColor(red: 0.15, green: 0.45, blue: 0.85, alpha: 1)
        for y in crossbars {
            context.move(to: CGPoint(x: area.minX, y: y))
            context.addLine(to: CGPoint(x: area.maxX, y: y))
        }
        context.strokePath()

        let colours: [(CGFloat, CGFloat, CGFloat)] = [(0.90, 0.17, 0.20), (0.10, 0.65, 0.30), (0.10, 0.35, 0.90), (0.95, 0.75, 0.05)]
        for y in crossbars {
            for x in uprights {
                let colour = colours[abs(Int(y) * 7 + Int(x) * 3) % colours.count]
                context.setFillColor(red: colour.0, green: colour.1, blue: colour.2, alpha: 1)
                context.fillEllipse(in: CGRect(x: x - 16, y: y - 16, width: 32, height: 32))

                // Figures are written in white where that is dark. They are drawn the right way up,
                // which in these upside-down coordinates takes a turn.
                let label = NSAttributedString(string: "\(Int(x)),\(Int(y))", attributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: 22, weight: .bold),
                    .foregroundColor: dark(x, y) ? NSColor.white : NSColor.black,
                ])
                if let line = CTLineCreateWithAttributedString(label) as CTLine? {
                    context.saveGState()
                    context.translateBy(x: x + 22, y: y + 8)
                    context.scaleBy(x: 1, y: -1)
                    context.textPosition = .zero
                    CTLineDraw(line, context)
                    context.restoreGState()
                }
            }
        }
        context.restoreGState()
    }

    /// The pattern as a picture of an area of the screen, its first row the top of the area.
    static func pattern(area: CGRect, scale: CGFloat) -> CGImage? {
        let width = Int((area.width * scale).rounded()), height = Int((area.height * scale).rounded())
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        draw(context, area: area, scale: scale)
        return context.makeImage()
    }

    private final class PatternView: NSView {
        override var isOpaque: Bool { true }

        override func draw(_ dirtyRect: NSRect) {
            guard let context = NSGraphicsContext.current?.cgContext, let window else { return }
            PatternBackdropSource.draw(context, area: ScreenGeometry.rect(of: window), scale: window.backingScaleFactor)
        }
    }
}
