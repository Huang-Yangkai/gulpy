import AppKit
import SpriteKit

@MainActor
public final class PetSpriteView: SKView, NSDraggingSource {
    /// Files on their way out of the pet, under the pointer.
    struct Pull {
        let id: UUID
        let files: [URL]
        let picture: CGImage?
        let size: CGSize
    }
    /// What the pet holds at a point of the window; that is pulled out when dragged, not the pet moved.
    var heldItem: ((CGPoint) -> UUID?)?
    /// It is being pulled out: the files, or `nil` if there are none any more.
    var onPullBegan: ((UUID) -> Pull?)?
    /// It was let go: whether somebody took it.
    var onPullEnded: ((UUID, Bool) -> Void)?
    /// What is being pulled out now.
    private(set) var pulled: UUID?
    private var pressedItem: UUID?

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

    // Files dragged over the pet: whether it would take them; they left again; they were let go, at a
    // point in window coordinates.
    public var onFilesOver: (([URL]) -> Bool)?
    public var onFilesLeft: (() -> Void)?
    public var onFilesDropped: (([URL], CGPoint) -> Bool)?
    /// Whether it would only copy them, which the pointer then shows.
    var copiesFiles: (() -> Bool)?
    /// The same for what is no file.
    var onScrapOver: ((Scrap) -> Bool)?
    var onScrapDropped: ((Scrap, CGPoint) -> Bool)?
    /// The one held over it now.
    private var scrap: Scrap?
    /// Whether files it would take are being held over it.
    public private(set) var hasFilesOver = false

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
        pressedItem = downLocation.flatMap { heldItem?($0) }
        if let downLocation { onPress?(downLocation) }
    }

    public override func mouseDragged(with event: NSEvent) {
        guard pulled == nil, let downPoint, let startingWindowOrigin else { return }
        let point = NSEvent.mouseLocation
        if let item = pressedItem {
            guard hypot(point.x - downPoint.x, point.y - downPoint.y) > 3 else { return }
            pressedItem = nil
            if let pull = onPullBegan?(item) { return beginPull(pull, with: event) }
            // Nothing to pull: the rest of this press does nothing.
            self.downPoint = nil
            return
        }
        if hypot(point.x - downPoint.x, point.y - downPoint.y) > 3 {
            if !dragged { onDragBegan?(downLocation ?? .zero) }
            dragged = true
            window?.setFrameOrigin(NSPoint(
                x: startingWindowOrigin.x + point.x - downPoint.x,
                y: startingWindowOrigin.y + point.y - downPoint.y
            ))
        }
    }

    // MARK: - Pulling files out

    private func beginPull(_ pull: Pull, with event: NSEvent) {
        pulled = pull.id
        pendingSingleClick?.cancel()
        let point = convert(event.locationInWindow, from: nil)
        let items = pull.files.enumerated().map { index, file in
            let item = NSDraggingItem(pasteboardWriter: file as NSURL)
            let box = NSRect(x: point.x - pull.size.width / 2, y: point.y - pull.size.height / 2, width: pull.size.width, height: pull.size.height)
            // One picture stands for all of them.
            item.setDraggingFrame(box, contents: index == 0 ? pull.picture.map { NSImage(cgImage: $0, size: pull.size) } : nil)
            return item
        }
        let session = beginDraggingSession(with: items, event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
        session.draggingFormation = .none
    }

    /// As the Finder would offer them: whoever takes them decides. Not to be deleted, though: that
    /// would be left to the pet to do.
    public func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        [.copy, .move, .link, .generic]
    }

    public func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        endPull(taken: !operation.isEmpty)
    }

    /// The button coming up again is not told in any other way.
    func endPull(taken: Bool) {
        guard let id = pulled else { return }
        pulled = nil
        downPoint = nil
        startingWindowOrigin = nil
        setPointerDown(false)
        onPullEnded?(id, taken)
    }

    public override func mouseUp(with event: NSEvent) {
        guard pulled == nil else { return }
        pressedItem = nil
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

    // MARK: - Files

    /// The files in a drag. Only real files: not links to web pages, nor promises of files to come.
    private static func files(in drag: NSDraggingInfo) -> [URL] {
        drag.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    /// Something that is no file: text or a link, to be remembered, or a picture out of another app.
    enum Scrap: Equatable {
        case text(String, title: String?)
        case picture(Data)
    }
    static let scrapTypes: [NSPasteboard.PasteboardType] = [.URL, .string, .png, .tiff]

    /// What there is in a drag that is not files: more than one if it can be taken in different ways.
    private static func scraps(in drag: NSDraggingInfo) -> [Scrap] {
        let board = drag.draggingPasteboard, types = board.types ?? []
        // Password managers mark what nobody is to keep.
        if types.contains(where: { ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"].contains($0.rawValue) }) { return [] }
        var found: [Scrap] = []
        if let picture = board.data(forType: .png) ?? board.data(forType: .tiff) { found.append(.picture(picture)) }
        if let link = NSURL(from: board), !link.isFileURL, let address = link.absoluteString {
            found.append(.text(address, title: board.string(forType: .init("public.url-name"))))
        } else if let text = board.string(forType: .string), !text.isEmpty, !types.contains(.fileURL) {
            found.append(.text(text, title: nil))
        }
        return found
    }

    /// What to answer the drag with. The files are never copied or moved by the drag itself; `generic`
    /// says just that, and the others are for sources that do not know it. If the files are to stay
    /// where they are, it is never a move: the source might then take them away itself.
    private func operation(for drag: NSDraggingInfo) -> NSDragOperation {
        let usual: [NSDragOperation] = [.generic, .move, .copy, .link], copying: [NSDragOperation] = [.copy, .generic, .link]
        for operation in copiesFiles?() == true ? copying : usual where drag.draggingSourceOperationMask.contains(operation) {
            return operation
        }
        return []
    }

    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        // Let go over the pet it came out of, it goes back in.
        if pulled != nil { return [] }
        let files = Self.files(in: sender)
        guard !files.isEmpty else {
            scrap = Self.scraps(in: sender).first { onScrapOver?($0) == true }
            hasFilesOver = scrap != nil
            return scrap == nil ? [] : Self.scrapOperation(for: sender)
        }
        scrap = nil
        guard onFilesOver?(files) == true else { return [] }
        hasFilesOver = true
        return operation(for: sender)
    }

    /// Never a move: that would have the other app delete the text.
    private static func scrapOperation(for drag: NSDraggingInfo) -> NSDragOperation {
        [NSDragOperation.copy, .link, .generic].first { drag.draggingSourceOperationMask.contains($0) } ?? []
    }

    public override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        !hasFilesOver ? [] : scrap == nil ? operation(for: sender) : Self.scrapOperation(for: sender)
    }

    public override func draggingExited(_ sender: NSDraggingInfo?) { filesLeft() }
    public override func draggingEnded(_ sender: NSDraggingInfo) { filesLeft() }

    private func filesLeft() {
        guard hasFilesOver else { return }
        hasFilesOver = false
        onFilesLeft?()
    }

    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard hasFilesOver else { return false }
        hasFilesOver = false
        if let scrap {
            self.scrap = nil
            return onScrapDropped?(scrap, sender.draggingLocation) ?? false
        }
        return onFilesDropped?(Self.files(in: sender), sender.draggingLocation) ?? false
    }

    private func protectPointerEventsForDoubleClick() {
        pointerProtectionUntil = ProcessInfo.processInfo.systemUptime
            + max(NSEvent.doubleClickInterval, 0.25)
    }
}
