import AppKit
import SwiftUI

/// A message from the pet, in a speech bubble just over its head.
///
/// The bubble is the system's own popover. On macOS 26 and later a popover is Liquid Glass: it takes
/// in what is behind it, bends it along its rim and lights up at the edge, and the system draws all
/// of that itself, so it needs no permission. On earlier systems it is the ordinary popover.
@MainActor
final class MessageBubble: NSObject, NSPopoverDelegate {
    /// Whether a bubble is up, or on its way out. It is so from being put up until it is closed.
    private(set) var isActive = false
    /// The message that is up, or the last one that was.
    private(set) var text: String?
    /// Whether the message in the bubble is one that had to be wrapped.
    var isWrapping: Bool { hosting.rootView.wrapWidth != nil }

    private let popover = NSPopover()
    private let content = NSViewController()
    private let hosting = NSHostingView(rootView: MessageText(message: ""))
    /// The question that is up, if it is one.
    private var questionView: NSView?
    private var dismissal: DispatchWorkItem?
    private var presentation: DispatchWorkItem?

    override init() {
        super.init()
        popover.contentViewController = content
        // Nothing closes the bubble but the pet: it stays exactly as long as a message should, even
        // if the user clicks elsewhere in the meantime.
        popover.behavior = .applicationDefined
        popover.delegate = self
    }

    deinit {
        dismissal?.cancel()
        presentation?.cancel()
    }

    /// How wide a bubble may be: past this a message is wrapped.
    static let widest: CGFloat = 250

    /// How much room a message takes up inside its bubble, before the system adds its padding and
    /// its tail: as wide as the text is on one line, or wrapped to `widest` if it would be wider.
    static func contentSize(for message: String) -> CGSize {
        laidOut(message).size
    }

    /// The message as it is shown, and how much room it takes up: on one line if that is not
    /// wider than `widest`, and wrapped to `widest` otherwise. The bubble is sized before it is put
    /// up, and what is put up has to be the very thing that was measured.
    static func laidOut(_ message: String) -> (view: MessageText, size: CGSize) {
        let onOneLine = MessageText(message: message)
        let size = NSHostingView(rootView: onOneLine).fittingSize
        if size.width <= widest { return (onOneLine, size) }
        let wrapped = MessageText(message: message, wrapWidth: widest)
        return (wrapped, NSHostingView(rootView: wrapped).fittingSize)
    }

    /// How long a message stays up: long enough to read it, and never longer than anyone wants to wait.
    static func duration(for message: String) -> TimeInterval {
        min(max(2.5, 1.4 + 0.22 * Double(message.count)), 9)
    }

    /// Puts the message up, its tail pointing at `anchor` in `view`. `windowLevel` is the level of
    /// the window the bubble belongs to: the bubble floats at least as high, so that nothing comes
    /// between it and what it is talking about. A message that is up already gives way to this one.
    func show(_ message: String, above anchor: CGRect, in view: NSView, windowLevel: NSWindow.Level,
              for duration: TimeInterval? = nil) {
        dismissal?.cancel()
        presentation?.cancel()
        text = message
        // A bubble that is up, or still on its way out, comes down at once.
        if popover.isShown { close(animated: false) }
        // The new one is put up on the next turn of the run loop rather than this one: a popover
        // shown again in the very moment it is closed takes a while to come out.
        let wait: TimeInterval = 0.05
        let work = DispatchWorkItem { [weak self] in
            self?.present(message, above: anchor, in: view, windowLevel: windowLevel,
                          for: duration ?? Self.duration(for: message))
        }
        presentation = work
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
    }

    /// Puts a question up, with buttons for the answers. It stays until it is closed.
    func ask(_ question: QuestionView, above anchor: CGRect, in view: NSView, windowLevel: NSWindow.Level) {
        dismissal?.cancel()
        presentation?.cancel()
        text = question.title
        if popover.isShown { close(animated: false) }
        let work = DispatchWorkItem { [weak self] in
            let hosting = ReadyHostingView(rootView: question)
            self?.questionView = hosting
            self?.putUp(hosting, size: hosting.fittingSize, above: anchor, in: view, windowLevel: windowLevel)
        }
        presentation = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: work)
    }

    private func present(_ message: String, above anchor: CGRect, in view: NSView,
                         windowLevel: NSWindow.Level, for duration: TimeInterval) {
        // The bubble is sized before it is put up. Shown around a view that does not have its size
        // yet, it does not come out where it should, or does not come out at all. A short message
        // gets a bubble that fits it on one line; a long one is wrapped, and never wider than `widest`.
        let laidOut = Self.laidOut(message)
        hosting.rootView = laidOut.view
        guard putUp(hosting, size: laidOut.size, above: anchor, in: view, windowLevel: windowLevel) else { return }
        let work = DispatchWorkItem { [weak self] in self?.close() }
        dismissal = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    @discardableResult
    private func putUp(_ hosted: NSView, size: CGSize, above anchor: CGRect, in view: NSView, windowLevel: NSWindow.Level) -> Bool {
        // Only over a window that is on screen can a bubble be put up. (Not `popover.isShown`: it
        // stays on for a good half second after the bubble has gone down, while the popover can be
        // shown again meanwhile.)
        guard let owner = view.window, owner.isVisible else { return false }
        hosted.frame = CGRect(origin: .zero, size: size)
        content.view = hosted
        popover.show(relativeTo: anchor, of: view, preferredEdge: .maxY)
        isActive = true
        if let window = content.view.window {
            window.level = max(window.level, windowLevel)
            // The pet is on whatever space the user is on, and so is what it says.
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        }
        return true
    }

    /// Takes the bubble down, with the system's own animation unless `animated` is false.
    func close(animated: Bool = true) {
        dismissal?.cancel()
        dismissal = nil
        presentation?.cancel()
        presentation = nil
        isActive = false
        guard popover.isShown else { return }
        if animated { popover.performClose(nil) } else { popover.close() }
    }

    func popoverDidClose(_ notification: Notification) {
        // This comes half a second or so after the bubble went down, by which time the next one may
        // be up already; then it is not news.
        guard !popover.isShown else { return }
        dismissal?.cancel()
        dismissal = nil
        isActive = false
    }
}

/// The message itself. The bubble's shape, material and the padding around it are the system's.
struct MessageText: View {
    let message: String
    /// For a message too long for one line: the width it is wrapped to, padding included.
    var wrapWidth: CGFloat?

    private var padded: some View {
        Text(message)
            .font(.system(size: 13, weight: .medium))
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
    }

    var body: some View {
        if let wrapWidth {
            // Exactly as wide as allowed, and exactly as tall as the wrapped text needs.
            padded.frame(width: wrapWidth, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        } else {
            // Just as wide as the text is on one line.
            padded.fixedSize()
        }
    }
}

/// Its buttons work at the first click, whatever app is in front.
final class ReadyHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// A question from the pet about something it is holding, with a button for each answer.
struct QuestionView: View {
    let title: String
    let detail: String
    let answers: [Answer]

    struct Answer: Identifiable {
        let title: String
        var isDestructive = false
        let act: @MainActor () -> Void
        var id: String { title }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            HStack(spacing: 6) {
                ForEach(answers) { answer in
                    Button(role: answer.isDestructive ? .destructive : nil, action: answer.act) {
                        Text(answer.title).frame(maxWidth: .infinity)
                    }
                    .controlSize(.regular)
                }
            }
        }
        .frame(width: 216)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}
