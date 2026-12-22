import AppKit

public final class PetWindow: NSPanel {
    /// The window at normal size; every other size is a multiple of it.
    public static let contentSize = NSSize(width: 210, height: 230)
    private static let edgeInset: CGFloat = 8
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
        title = "DesktopPet"
        self.contentView = contentView
    }

    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }

    public override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        guard let visible = (screen ?? self.screen ?? NSScreen.main)?.visibleFrame else { return frameRect }
        var result = frameRect
        result.origin.x = min(max(result.origin.x, visible.minX + Self.edgeInset), visible.maxX - result.width - Self.edgeInset)
        result.origin.y = min(max(result.origin.y, visible.minY), visible.maxY - result.height)
        return result
    }

    public override func setFrameOrigin(_ point: NSPoint) {
        super.setFrameOrigin(constrainFrameRect(NSRect(origin: point, size: frame.size), to: screen).origin)
    }
}
