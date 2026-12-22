import AppKit
import CoreVideo
import Metal
import OSLog
import ScreenCaptureKit

private let backdropLog = Logger(subsystem: "dev.desktoppet.app", category: "backdrop")

/// Whether this app may record the screen, which showing the desktop through the glass takes.
enum ScreenCaptureAccess {
    static var isAllowed: Bool { CGPreflightScreenCaptureAccess() }

    /// Asks the user. The answer arrives later, through `isAllowed`.
    static func request() {
        CGRequestScreenCaptureAccess()
    }

    /// Where the user can change their mind.
    static func openSystemSettings() {
        guard let address = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") else { return }
        NSWorkspace.shared.open(address)
    }
}

/// A picture of the screen behind the pet, kept up to date.
@MainActor
protocol BackdropSource: AnyObject {
    /// The newest picture, if one has arrived.
    var picture: BackdropPicture? { get }
    /// Whether pictures are wanted right now.
    var isStarted: Bool { get }
    func start()
    func stop()
    /// Call it every frame: the picture follows the window.
    func track(window: NSWindow)
    /// How often a new picture is wanted, for sources that have a say in it.
    func setFrameRate(_ framesPerSecond: Int)
}

extension BackdropSource {
    func setFrameRate(_ framesPerSecond: Int) {}
}

enum ScreenGeometry {
    /// AppKit measures y upwards from here; the screen's own coordinates run downwards from it.
    static var primaryHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    /// A window's place on the screen, in global coordinates (points, y down).
    static func rect(of window: NSWindow) -> CGRect {
        let frame = window.frame
        return CGRect(x: frame.minX, y: primaryHeight - frame.maxY, width: frame.width, height: frame.height)
    }

    /// The display a window is on, as the screen's own coordinates know it.
    static func displayID(of window: NSWindow) -> CGDirectDisplayID {
        (window.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) ?? CGMainDisplayID()
    }
}

/// The piece of screen whose picture is kept. It is larger than the window, so that it still shows
/// what is behind the pet during the short time a picture takes to follow a moved window.
enum CaptureArea {
    /// Room on every side of the window, as a share of its width.
    static let margin: CGFloat = 0.5

    /// The window plus that room. Kept on the display by sliding rather than by cutting short, so
    /// that the picture keeps its size, and its shape, near an edge of the screen.
    static func around(window: CGRect, display: CGRect) -> CGRect {
        let room = window.width * margin
        var area = window.insetBy(dx: -room, dy: -room)
        if area.minX < display.minX { area.origin.x = display.minX }
        if area.maxX > display.maxX { area.origin.x = display.maxX - area.width }
        if area.minY < display.minY { area.origin.y = display.minY }
        if area.maxY > display.maxY { area.origin.y = display.maxY - area.height }
        return area.intersection(display)
    }

    static func same(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 0.5 && abs(a.minY - b.minY) < 0.5 && abs(a.width - b.width) < 0.5 && abs(a.height - b.height) < 0.5
    }
}

/// Which piece of screen is being shown, and when it should move.
struct AreaTracker {
    /// In global screen coordinates (points, y down).
    private(set) var area: CGRect?

    /// The area to show now, or `nil` when the present one still serves.
    mutating func update(window: CGRect, display: CGRect) -> CGRect? {
        if let area {
            // The window is left to move about the middle of the area before the area follows it.
            let room = window.width * CaptureArea.margin / 2
            if area.insetBy(dx: room, dy: room).contains(window) { return nil }
            let wanted = CaptureArea.around(window: window, display: display)
            if CaptureArea.same(wanted, area) { return nil }
        }
        let wanted = CaptureArea.around(window: window, display: display)
        area = wanted
        return wanted
    }
}

/// Pictures of the screen behind the window, from Screen Capture Kit.
///
/// The window's own contents are left out of them, or the pet would see itself. Only frames of an
/// area that was asked for are ever shown: the capture hands over other things at times, such as
/// what it had before it was set up.
@MainActor
final class ScreenBackdropSource: BackdropSource {
    private let listener: StreamListener
    private var stream: SCStream?
    private var tracker = AreaTracker()
    private weak var window: NSWindow?
    private var displayID = CGMainDisplayID()
    /// Started, and not stopped since.
    private var wanted = false
    /// The screen is locked or asleep: nothing to show, and nothing to spend on it.
    private var paused = false
    /// Tells a start that has been given up, because the source was stopped or started again meanwhile.
    private var attempt = 0
    private var starting = false
    private var retries = 0
    private var retry: DispatchWorkItem?
    private var framesPerSecond = PetWindowController.restingFrameRate
    /// Whether the screen may be recorded.
    var isAllowed = { ScreenCaptureAccess.isAllowed }
    private var observers: [(center: NotificationCenter, token: NSObjectProtocol)] = []

    init(device: MTLDevice) {
        listener = StreamListener(device: device)
        listener.onStopped = { [weak self] error in Task { @MainActor in self?.stopped(error) } }
        // While the screen is locked or asleep the capture goes on handing over the same old picture.
        // That is wasted work, so it is put off until the user is back. The two names of the lock
        // are not in any header, but have been posted by the system for many years.
        func watch(_ centre: NotificationCenter, _ name: Notification.Name, _ paused: Bool) {
            let token = centre.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.setPaused(paused) }
            }
            observers.append((centre, token))
        }
        let screens = DistributedNotificationCenter.default()
        watch(screens, Notification.Name("com.apple.screenIsLocked"), true)
        watch(screens, Notification.Name("com.apple.screenIsUnlocked"), false)
        let workspace = NSWorkspace.shared.notificationCenter
        watch(workspace, NSWorkspace.screensDidSleepNotification, true)
        watch(workspace, NSWorkspace.screensDidWakeNotification, false)
    }

    deinit {
        for observer in observers { observer.center.removeObserver(observer.token) }
    }

    var picture: BackdropPicture? { listener.latest }
    /// Wanted, permission or no.
    var isStarted: Bool { wanted }

    func start() {
        guard !wanted else { return }
        wanted = true
        open()
    }

    func stop() {
        wanted = false
        close()
    }

    /// Starts over, for a window that has moved to another display.
    func restart() {
        close()
        if wanted { open() }
    }

    func setFrameRate(_ framesPerSecond: Int) {
        guard framesPerSecond != self.framesPerSecond else { return }
        self.framesPerSecond = framesPerSecond
        guard let stream, !paused, let area = tracker.area else { return }
        stream.updateConfiguration(configuration(for: area)) { _ in }
    }

    func track(window: NSWindow) {
        if self.window !== window {
            self.window = window
            // Nothing could be captured until the window was known.
            if wanted, stream == nil, !starting { open() }
            return
        }
        guard wanted, !paused, let stream else { return }
        guard let area = tracker.update(window: ScreenGeometry.rect(of: window), display: CGDisplayBounds(displayID)) else { return }
        listener.expect(area, pixels: pixelSize(of: area))
        stream.updateConfiguration(configuration(for: area)) { _ in }
    }

    // MARK: - Stream

    private func setPaused(_ paused: Bool) {
        guard paused != self.paused else { return }
        self.paused = paused
        close()
        if !paused { open() }
    }

    /// Gives up the stream and forgets what it showed.
    private func close() {
        attempt += 1
        starting = false
        retry?.cancel()
        retries = 0
        if let stream {
            self.stream = nil
            stream.stopCapture { _ in }
        }
        tracker = AreaTracker()
        listener.forget()
    }

    private func open() {
        guard wanted, !paused else { return }
        // Without the user's permission nothing is captured; the controller asks for it.
        guard isAllowed(), let window else { return }
        let ticket = attempt
        let petWindow = UInt32(window.windowNumber)
        Task { [weak self] in
            guard let self else { return }
            // The pet's window can only be left out of the pictures if the capture knows of it, and
            // a window only just put on screen is not in its list at once. So ask until it is, a
            // few times over; for if it never is, the pet sees itself in its own glass.
            var content: SCShareableContent?
            for _ in 0..<6 {
                do {
                    let listed = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                    content = listed
                    if listed.windows.contains(where: { $0.windowID == petWindow }) { break }
                } catch {
                    self.stopped(error)
                    return
                }
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
            guard self.wanted, !self.paused, self.attempt == ticket, let content else { return }
            await self.open(content, for: window, ticket: ticket)
        }
    }

    private func open(_ content: SCShareableContent, for window: NSWindow, ticket: Int) async {
        guard wanted, !paused, ticket == attempt else { return }
        let number = ScreenGeometry.displayID(of: window)
        // The display the window is on, or the only one there is if it is not in the list.
        guard let display = content.displays.first(where: { $0.displayID == number }) ?? content.displays.first else { return }
        displayID = display.displayID
        guard let area = tracker.update(window: ScreenGeometry.rect(of: window), display: CGDisplayBounds(displayID)) else { return }
        // Nothing of this app's own is shown, or the pet would see itself.
        let own = content.windows.filter { $0.owningApplication?.processID == ProcessInfo.processInfo.processIdentifier }
        let stream = SCStream(filter: SCContentFilter(display: display, excludingWindows: own),
                              configuration: configuration(for: area), delegate: listener)
        do {
            try stream.addStreamOutput(listener, type: .screen, sampleHandlerQueue: listener.queue)
            listener.expect(area, pixels: pixelSize(of: area))
            starting = true
            try await stream.startCapture()
        } catch {
            stopped(error)
            return
        }
        starting = false
        self.stream = stream
        retries = 0
        backdropLog.info("capture started, area \(NSStringFromRect(area), privacy: .public)")
    }

    /// The stream came to an end. Unless it was meant to, it is started again after a while.
    private func stopped(_ error: Error?) {
        guard wanted, !paused, stream != nil || starting else { return }
        stream = nil
        starting = false
        tracker = AreaTracker()
        listener.forget()
        if let error { backdropLog.info("capture stopped: \(error.localizedDescription, privacy: .public)") }
        retry?.cancel()
        let delay = min(0.5 * pow(2, Double(retries)), 8)
        retries += 1
        let work = DispatchWorkItem { [weak self] in self?.open() }
        retry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func configuration(for area: CGRect) -> SCStreamConfiguration {
        let display = CGDisplayBounds(displayID)
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = CGRect(x: area.minX - display.minX, y: area.minY - display.minY, width: area.width, height: area.height)
        let pixels = pixelSize(of: area)
        configuration.width = pixels.width
        configuration.height = pixels.height
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(framesPerSecond))
        // Few frames in flight: the picture should be as recent as the capture can make it.
        configuration.queueDepth = 3
        configuration.showsCursor = false
        configuration.captureResolution = .best
        configuration.colorSpaceName = CGColorSpace.sRGB
        return configuration
    }

    private func pixelSize(of area: CGRect) -> (width: Int, height: Int) {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        return (Int((area.width * scale).rounded()), Int((area.height * scale).rounded()))
    }
}

/// Turns the capture's frames into textures. It works on the capture's own queue.
private final class StreamListener: NSObject, SCStreamOutput, SCStreamDelegate {
    let queue = DispatchQueue(label: "dev.desktoppet.backdrop", qos: .userInitiated)

    /// Called when the stream ends, on the main actor.
    var onStopped: ((Error?) -> Void)?

    private struct Expected {
        let rect: CGRect
        let width: Int
        let height: Int
        /// Whether frames of it are still being asked for. An area that has just been left is
        /// still accepted until the first frame of the new one has arrived.
        var current: Bool

        func matches(_ rect: CGRect, content: CGRect, scale: Double, width: Int, height: Int) -> Bool {
            CaptureArea.same(rect, self.rect) && abs(content.minX) < 1 && abs(content.minY) < 1
                && abs(content.width - self.rect.width) < 1 && abs(content.height - self.rect.height) < 1
                && abs(scale - 1) < 0.001 && abs(width - self.width) <= 1 && abs(height - self.height) <= 1
        }
    }

    private let device: MTLDevice
    private var cache: CVMetalTextureCache?
    private let lock = NSLock()
    private var stored: BackdropPicture?
    private var expected: [Expected] = []
    /// Whether a picture has arrived since the last one was asked for.
    private var arrived = false

    init(device: MTLDevice) {
        self.device = device
    }

    var latest: BackdropPicture? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    /// Says which area frames should show from now on.
    func expect(_ rect: CGRect, pixels: (width: Int, height: Int)) {
        lock.lock()
        defer { lock.unlock() }
        expected = expected.filter(\.current).suffix(1).map { Expected(rect: $0.rect, width: $0.width, height: $0.height, current: false) }
            + [Expected(rect: rect, width: pixels.width, height: pixels.height, current: true)]
    }

    func forget() {
        lock.lock()
        defer { lock.unlock() }
        stored = nil
        expected = []
        arrived = false
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let info = attachments.first,
              let status = info[.status] as? Int, SCFrameStatus(rawValue: status) == .complete,
              let buffer = CMSampleBufferGetImageBuffer(sampleBuffer),
              let shown = Self.rect(info[.screenRect]), let content = Self.rect(info[.contentRect]) else { return }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        // Only a whole frame of an area that was asked for is shown.
        lock.lock()
        guard let index = expected.firstIndex(where: {
            $0.matches(shown, content: content, scale: info[.contentScale] as? Double ?? 0, width: width, height: height)
        }) else {
            lock.unlock()
            return
        }
        if expected[index].current { expected.removeSubrange(0..<index) }
        lock.unlock()

        if cache == nil {
            var created: CVMetalTextureCache?
            CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &created)
            cache = created
        }
        guard let cache else { return }
        // The texture is the frame's own storage: nothing is copied.
        var image: CVMetalTexture?
        guard CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault, cache, buffer, nil, .bgra8Unorm, width, height, 0, &image) == kCVReturnSuccess,
              let image, let texture = CVMetalTextureGetTexture(image) else { return }
        lock.lock()
        let first = !arrived
        arrived = true
        stored = BackdropPicture(texture: texture, rect: shown, owner: image)
        lock.unlock()
        if first {
            backdropLog.info("first picture arrived, \(width)x\(height) of \(NSStringFromRect(shown), privacy: .public)")
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onStopped?(error)
    }

    private static func rect(_ value: Any?) -> CGRect? {
        switch value {
        case let dictionary as NSDictionary: return CGRect(dictionaryRepresentation: dictionary)
        case let value as NSValue: return value.rectValue
        default: return nil
        }
    }
}
