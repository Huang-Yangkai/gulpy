import AppKit

public final class PetWindow: NSPanel {
    /// The window at normal size; every other size is a multiple of it.
    public static let contentSize = NSSize(width: 210, height: 230)
    /// The empty room between the window's edges and the body standing in it. The window may hang
    /// over the edges of the screen by this much, so that it is the body that reaches them.
    public var bodyInsets = NSEdgeInsets()
    /// Where the pet floats while "always on top" is on: above ordinary windows and menus, but just
    /// below what is being dragged. Higher up, files dragged over it would never be offered to it,
    /// and would vanish behind it.
    public static let alwaysOnTopLevel = NSWindow.Level(Int(CGWindowLevelForKey(.draggingWindow)) - 1)

    public init(contentView: NSView, origin: CGPoint, size: NSSize = PetWindow.contentSize) {
        super.init(
            contentRect: NSRect(origin: origin, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = Self.alwaysOnTopLevel
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        sharingType = .readOnly
        title = "Gulpy"
        self.contentView = contentView
    }

    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }

    public override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        // Whichever screen the body is being put on, so that it can be carried from one to another.
        let body = CGPoint(x: frameRect.midX, y: (frameRect.minY + bodyInsets.bottom + frameRect.maxY - bodyInsets.top) / 2)
        let onto = NSScreen.screens.first { $0.frame.contains(body) }
        guard let visible = (onto ?? screen ?? self.screen ?? NSScreen.main)?.visibleFrame else { return frameRect }
        return NSRect(origin: Self.origin(nearest: frameRect.origin, size: frameRect.size, insets: bodyInsets, in: visible),
                      size: frameRect.size)
    }

    /// The place nearest to `origin` for a window of this size with its body within `visible`.
    static func origin(nearest origin: CGPoint, size: CGSize, insets: NSEdgeInsets, in visible: CGRect) -> CGPoint {
        let x = horizontalRange(size: size, insets: insets, in: visible)
        let low = visible.minY - insets.bottom
        let high = max(visible.maxY - size.height + insets.top, low)
        return CGPoint(x: min(max(origin.x, x.low), x.high), y: min(max(origin.y, low), high))
    }

    /// How far left and right the window's left edge may go with its body within `visible`.
    static func horizontalRange(size: CGSize, insets: NSEdgeInsets, in visible: CGRect) -> (low: CGFloat, high: CGFloat) {
        let low = visible.minX - insets.left
        return (low, max(visible.maxX - size.width + insets.right, low))
    }

    public override func setFrameOrigin(_ point: NSPoint) {
        super.setFrameOrigin(constrainFrameRect(NSRect(origin: point, size: frame.size), to: screen).origin)
    }
}
