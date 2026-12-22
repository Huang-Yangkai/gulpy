import AppKit
import Metal
import QuartzCore

/// Glass that bends what is behind the pet's window with no picture of the screen ever reaching the
/// app, and so with no permission to record the screen.
///
/// The window server draws a backdrop layer itself: it is how the system's own frosted glass shows
/// what is behind a window. Such a layer takes filters, and one of them moves every point of what it
/// shows by a displacement map. The glass's optics (see `GlassShader`) are drawn into that map every
/// frame, in the body's present shape; the window server does the rest.
///
/// Neither the backdrop layer nor its filters are public. Where either is missing, as it may be after
/// a system update, `isSupported` is false and the glass is drawn from a picture of the screen.
///
/// What was found out about the filter, by measuring it (`.build/dev/backdrop/`):
/// - each point shows the picture from `inputAmount × (R − ox, G − oy)` points away, `inputOffset`
///   being (ox, oy): red to the right, green upwards;
/// - the map is stretched over the layer, whatever its size in pixels;
/// - its numbers are read in the display's colour space: tagged as anything else they are converted,
///   and red and green run into each other;
/// - with `inputSourceSublayerName` the map is a sublayer of the backdrop layer, which is not itself
///   drawn: so it can be one Metal draws into every frame.
enum WindowServerGlass {
    static let isSupported: Bool = {
        guard NSClassFromString("CABackdropLayer") is CALayer.Type,
              let filter = NSClassFromString("CAFilter") as? NSObject.Type,
              filter.responds(to: NSSelectorFromString("filterTypes")),
              filter.responds(to: NSSelectorFromString("filterWithType:")),
              let types = filter.perform(NSSelectorFromString("filterTypes"))?.takeUnretainedValue() as? [String] else { return false }
        return types.contains("displacementMap")
    }()

    /// The window server's displacement filter, reading its map from the sublayer named `source`.
    static func displacementFilter(field: CGFloat, source: String) -> NSObject? {
        guard let type = NSClassFromString("CAFilter") as? NSObject.Type,
              let filter = type.perform(NSSelectorFromString("filterWithType:"), with: "displacementMap")?
                .takeUnretainedValue() as? NSObject else { return nil }
        filter.setValue(field, forKey: "inputAmount")
        filter.setValue(NSValue(point: NSPoint(x: 0.5, y: 0.5)), forKey: "inputOffset")
        filter.setValue(source, forKey: "inputSourceSublayerName")
        return filter
    }
}

/// The pane under the sprite view the window server's glass is drawn on: the backdrop layer with the
/// displacement map inside it, then the glass's colour, multiplied over the bent picture, and the
/// light along its rim, added. The highlights and the face are the scene's, on top.
final class WindowServerGlassView: NSView {
    /// What is drawn for the glass, one layer each.
    enum Pass: CaseIterable {
        case displacement, tint, shine

        /// The shader's function for it (see `GlassShader`).
        var function: String {
            switch self {
            case .displacement: return "glassDisplacement"
            case .tint: return "glassTint"
            case .shine: return "glassShine"
            }
        }

        /// Outside the body: a map that moves nothing, and no colour or light.
        var clearColor: MTLClearColor {
            self == .displacement ? MTLClearColor(red: 0.5, green: 0.5, blue: 1, alpha: 1) : MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        }
    }

    /// What the layers were last drawn from.
    struct Picture {
        let pose: GlassPose
        let look: GlassRenderer.Look
        let lens: MTLTexture?

        /// Less than this, in points, nobody sees the body's edge move: it is under half a pixel.
        static let unseen: CGFloat = 0.2

        /// Whether drawing `other` instead would make no difference to the eye.
        func looksLike(_ other: Picture) -> Bool {
            guard lens === other.lens, look == other.look, pose.cell == other.pose.cell, pose.body == other.pose.body else { return false }
            func corners(_ pose: GlassPose) -> [CGPoint] {
                [(0, 0), (1, 0), (0, 1), (1, 1)].map { (x: CGFloat, y: CGFloat) in
                    CGPoint(x: pose.origin.x + x * pose.xAxis.dx + y * pose.yAxis.dx, y: pose.origin.y + x * pose.xAxis.dy + y * pose.yAxis.dy)
                }
            }
            return zip(corners(pose), corners(other.pose)).allSatisfy { hypot($0.x - $1.x, $0.y - $1.y) < Self.unseen }
                && pose.grid == other.pose.grid
        }
    }
    /// `nil` when they have to be drawn again whatever they show.
    var shown: Picture?

    static let mapName = "displacement"

    let backdrop: CALayer
    let displacement = CAMetalLayer()
    let tint = CAMetalLayer()
    let shine = CAMetalLayer()
    /// How many points a full step of the map moves the picture by: a third of the pane's width,
    /// far more than the glass ever moves it, so that no shift is cut short, and fine enough in 256
    /// steps (under half a point at the largest size).
    private(set) var field: CGFloat = 0

    init?(frame: CGRect, device: MTLDevice) {
        guard WindowServerGlass.isSupported, let type = NSClassFromString("CABackdropLayer") as? CALayer.Type else { return nil }
        backdrop = type.init()
        super.init(frame: frame)
        // Hosting its own layers: AppKit leaves them alone.
        layer = CALayer()
        wantsLayer = true
        layer?.isOpaque = false

        backdrop.setValue(true, forKey: "windowServerAware")
        for metal in [displacement, tint, shine] {
            metal.device = device
            metal.pixelFormat = .bgra8Unorm
            metal.framebufferOnly = true
            metal.isOpaque = false
            metal.contentsGravity = .resize
        }
        displacement.name = Self.mapName
        displacement.isOpaque = true
        // The map is smooth: one pixel to a point is plenty.
        displacement.contentsScale = 1
        backdrop.addSublayer(displacement)
        tint.compositingFilter = "multiplyBlendMode"
        shine.compositingFilter = "plusL"
        layer?.addSublayer(backdrop)
        layer?.addSublayer(tint)
        layer?.addSublayer(shine)
        layOut()
    }

    required init?(coder: NSCoder) {
        fatalError("WindowServerGlassView is made in code, not in a nib")
    }

    override var isOpaque: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func layer(for pass: Pass) -> CAMetalLayer {
        switch pass {
        case .displacement: return displacement
        case .tint: return tint
        case .shine: return shine
        }
    }

    override func layout() {
        super.layout()
        layOut()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layOut()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeScreenNotification, object: nil)
        if let window {
            NotificationCenter.default.addObserver(self, selector: #selector(screenChanged), name: NSWindow.didChangeScreenNotification, object: window)
        }
        matchTheDisplay()
    }

    @objc private func screenChanged() { matchTheDisplay() }

    /// The map's numbers have to reach the filter as they are written, so the map is in the colour
    /// space of the display the window is on; and the colour and the light are as sharp as it is.
    private func matchTheDisplay() {
        displacement.colorspace = window?.screen?.colorSpace?.cgColorSpace
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        tint.contentsScale = scale
        shine.contentsScale = scale
        layOut()
    }

    private func layOut() {
        shown = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let bounds = self.bounds
        for layer in [backdrop, displacement, tint, shine] { layer.frame = bounds }
        displacement.drawableSize = CGSize(width: max(bounds.width.rounded(), 1), height: max(bounds.height.rounded(), 1))
        for metal in [tint, shine] {
            metal.drawableSize = CGSize(width: max((bounds.width * metal.contentsScale).rounded(), 1),
                                        height: max((bounds.height * metal.contentsScale).rounded(), 1))
        }
        let wanted = max(bounds.width / 3, 1)
        if wanted != field || backdrop.filters == nil {
            field = wanted
            backdrop.filters = WindowServerGlass.displacementFilter(field: field, source: Self.mapName).map { [$0] }
        }
        CATransaction.commit()
    }
}
