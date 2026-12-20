import AppKit
import SpriteKit

@MainActor
public final class PetSpriteView: SKView {
    /// A click that turned out to be a single one. Delivered after the system's double-click
    /// interval, so that a second click can still be told apart. Give feedback in `onPress` instead.
    public var onPrimaryClick: (() -> Void)?
    /// The moment the pointer goes down on the pet, with the point in window coordinates: where
    /// click feedback belongs, so it never waits.
    public var onPress: ((CGPoint) -> Void)?
    public var onDoubleClick: (() -> Void)?
    public var menuProvider: (() -> NSMenu?)?
    /// The pointer started to move the pet; the point is where it went down on it.
    public var onDragBegan: ((CGPoint) -> Void)?
    public var onDragEnded: (() -> Void)?
    /// Asks for the pet's size to be multiplied by the given factor (pinching, or ⌥-scrolling).
    public var onScale: ((CGFloat) -> Void)?
    /// Reports that the pointer went down on the pet or came up again.
    public var onPointerDownChanged: ((Bool) -> Void)?

    private var downPoint: NSPoint?
    /// Where the pointer went down, in the window's coordinates.
    private var downLocation: CGPoint?
    private var startingWindowOrigin: NSPoint?
    private var dragged = false
    private var pendingSingleClick: DispatchWorkItem?
    private var pointerProtectionUntil: TimeInterval = 0

    public private(set) var isPointerDown = false
    public var shouldKeepReceivingMouseEvents: Bool {
        isPointerDown || ProcessInfo.processInfo.systemUptime < pointerProtectionUntil
    }

    public override var acceptsFirstResponder: Bool { true }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func setPointerDown(_ down: Bool) {
        guard down != isPointerDown else { return }
        isPointerDown = down
        onPointerDownChanged?(down)
    }

    // Pinching over the pet resizes it. Scrolling does too, but only with ⌥ held, so that
    // scrolling a page behind the pet never changes it by accident.
    public override func magnify(with event: NSEvent) {
        onScale?(1 + event.magnification)
    }

    public override func scrollWheel(with event: NSEvent) {
        guard event.modifierFlags.contains(.option), abs(event.deltaY) > 0.01 else { return }
        onScale?(1 + event.deltaY * 0.08)
    }

    public override func mouseDown(with event: NSEvent) {
        setPointerDown(true)
        protectPointerEventsForDoubleClick()
        downPoint = NSEvent.mouseLocation
        downLocation = event.locationInWindow
        startingWindowOrigin = window?.frame.origin
        dragged = false
        if let downLocation { onPress?(downLocation) }
    }

    public override func mouseDragged(with event: NSEvent) {
        guard let downPoint, let startingWindowOrigin else { return }
        let point = NSEvent.mouseLocation
        if hypot(point.x - downPoint.x, point.y - downPoint.y) > 3 {
            if !dragged { onDragBegan?(downLocation ?? .zero) }
            dragged = true
            window?.setFrameOrigin(NSPoint(
                x: startingWindowOrigin.x + point.x - downPoint.x,
                y: startingWindowOrigin.y + point.y - downPoint.y
            ))
        }
    }

    public override func mouseUp(with event: NSEvent) {
        defer {
            setPointerDown(false)
            protectPointerEventsForDoubleClick()
            downPoint = nil
            startingWindowOrigin = nil
        }
        if dragged {
            pendingSingleClick?.cancel()
            onDragEnded?()
            return
        }
        if event.clickCount >= 2 {
            pendingSingleClick?.cancel()
            pendingSingleClick = nil
            onDoubleClick?()
            return
        }

        let work = DispatchWorkItem { [weak self] in
            self?.onPrimaryClick?()
            self?.pendingSingleClick = nil
        }
        pendingSingleClick = work
        DispatchQueue.main.asyncAfter(
            deadline: .now() + NSEvent.doubleClickInterval,
            execute: work
        )
    }

    public override func rightMouseDown(with event: NSEvent) {
        protectPointerEventsForDoubleClick()
        guard let menu = menuProvider?() else { return }
        menu.popUp(positioning: nil, at: convert(event.locationInWindow, from: nil), in: self)
    }

    private func protectPointerEventsForDoubleClick() {
        pointerProtectionUntil = ProcessInfo.processInfo.systemUptime
            + max(NSEvent.doubleClickInterval, 0.25)
    }
}
