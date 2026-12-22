import AppKit

/// Tells whether files are being dragged somewhere on the screen, by any app, before they reach the
/// pet's own window. A drag puts what it carries on a pasteboard of its own; that this has changed
/// since the button was last up says that a drag is on. Only the kind of thing on it is looked at.
@MainActor
final class FileDragWatcher {
    /// How often the drag pasteboard has been written to, and whether files are on it. Tests bring their own.
    var changeCount: () -> Int = { NSPasteboard(name: .drag).changeCount }
    var holdsFiles: () -> Bool = { NSPasteboard(name: .drag).types?.contains(.fileURL) ?? false }

    /// The count while the button was last up; `nil` until it has been looked at.
    private var idleCount: Int?
    private var wasDown = false
    private var dragsFiles: Bool?
    private var nextLook: TimeInterval = 0

    /// Called every frame. `ownPress` is a press on the pet itself, which drags no file.
    func isDragging(buttonDown: Bool, ownPress: Bool, at time: TimeInterval) -> Bool {
        guard buttonDown else {
            // Only when it has just come up: with nothing pressed, no drag can start.
            if wasDown || idleCount == nil { idleCount = changeCount() }
            wasDown = false
            dragsFiles = nil
            nextLook = 0
            return false
        }
        wasDown = true
        guard !ownPress, let idleCount else { return false }
        if let dragsFiles { return dragsFiles }
        // Ten times a second is soon enough, and asking is not free.
        guard time >= nextLook else { return false }
        nextLook = time + 0.1
        guard changeCount() != idleCount else { return false }
        dragsFiles = holdsFiles()
        return dragsFiles ?? false
    }
}
