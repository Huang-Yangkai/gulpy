import AppKit

/// A window of some app, as far as sitting on it goes: where it is, and nothing of what it is or shows.
struct ScreenWindow: Equatable, Sendable {
    let id: CGWindowID
    /// In screen coordinates, y going up.
    let frame: CGRect
    /// 0 for ordinary windows.
    let layer: Int
    let alpha: CGFloat

    /// What is on the screen now, the frontmost first. Takes a few milliseconds, most of it waiting.
    static func onScreen(primaryHeight: CGFloat) -> [ScreenWindow] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []
        return list.compactMap { entry in
            guard let id = entry[kCGWindowNumber] as? CGWindowID, let layer = entry[kCGWindowLayer] as? Int,
                  let bounds = entry[kCGWindowBounds] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return ScreenWindow(id: id, frame: CGRect(x: frame.minX, y: primaryHeight - frame.maxY, width: frame.width, height: frame.height),
                                layer: layer, alpha: entry[kCGWindowAlpha] as? CGFloat ?? 1)
        }
    }
}

/// A stretch of a window's top edge that can be seen, with room above it.
struct Ledge: Equatable, Sendable {
    let window: CGWindowID
    let frame: CGRect
    let range: ClosedRange<CGFloat>
    var y: CGFloat { frame.maxY }

    /// The ledges for a body of this size, those of the frontmost windows first.
    static func all(among windows: [ScreenWindow], in visible: CGRect, for body: CGSize) -> [Ledge] {
        var ledges: [Ledge] = []
        for (index, window) in windows.enumerated() where window.layer == 0 && window.alpha > 0.5 {
            let frame = window.frame, y = frame.maxY
            // Not on little things; and it needs room for itself, and for its hat.
            guard frame.width >= body.width * 2, frame.height >= 100,
                  y + body.height * 1.4 <= visible.maxY, y >= visible.minY + body.height * 0.8 else { continue }
            // Off the rounded corners.
            var free = [(max(frame.minX + 8, visible.minX), min(frame.maxX - 8, visible.maxX))]
            for front in windows[..<index] where front.layer == 0 && front.alpha > 0.1 && front.frame.minY < y && front.frame.maxY > y {
                free = free.flatMap { low, high in [(low, min(high, front.frame.minX)), (max(low, front.frame.maxX), high)] }.filter { $0.0 < $0.1 }
            }
            ledges += free.filter { $0.1 - $0.0 >= body.width * 1.3 }.map { Ledge(window: window.id, frame: frame, range: $0.0...$0.1) }
        }
        return ledges
    }
}

/// Looks where the windows are, away from the main thread: the answer takes a while to come.
final class WindowLookout: @unchecked Sendable {
    private let queue = DispatchQueue(label: "desktoppet.windows", qos: .userInteractive)
    /// Tests bring their own windows.
    var windows: @Sendable (CGFloat) -> [ScreenWindow] = { ScreenWindow.onScreen(primaryHeight: $0) }

    @MainActor
    func look(_ seen: @escaping @MainActor ([ScreenWindow]) -> Void) {
        // The first screen is the one whose top left corner the system counts from.
        let height = NSScreen.screens.first?.frame.height ?? 0
        queue.async { [windows] in
            let found = windows(height)
            DispatchQueue.main.async { MainActor.assumeIsolated { seen(found) } }
        }
    }
}
