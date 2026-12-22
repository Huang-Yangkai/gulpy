import Foundation
import IOKit.ps

/// How the Mac is doing, as far as the slimes can feel it.
struct MacReading: Equatable, Sendable {
    /// Share of a full battery, 0…1; `nil` without a battery.
    var battery: Double?
    var isPluggedIn = true
    /// Share of all its processors that is in use, 0…1; `nil` while not known.
    var processor: Double?
    /// In bytes; `nil` while not known.
    var diskFree: Int64?
    var diskSize: Int64?
}

/// What that makes them feel. Every feeling comes later than it might and goes only when things have
/// plainly got better, so that they do not waver on the brink.
struct MacFeelings: Equatable {
    enum Event: Equatable { case low, veryLow, pluggedIn, busy, calm, full, roomAgain }

    private(set) var isLow = false
    private(set) var isBusy = false
    private(set) var isFull = false
    private var isVeryLow = false
    /// Since when it has been working hard, or since when it has not.
    private var turnedAt: Date?

    static let low = 0.2, veryLow = 0.1
    static let hard = 0.9, easy = 0.7
    /// It has to go on for this long to count.
    static let hardFor: TimeInterval = 180, easyFor: TimeInterval = 60
    /// Full is when there is less room than a tenth, or than this on a large disk.
    static let room: Int64 = 25_000_000_000

    mutating func take(_ reading: MacReading, at now: Date) -> [Event] {
        var events: [Event] = []
        if let battery = reading.battery, !reading.isPluggedIn {
            if battery <= Self.low, !isLow { isLow = true; events.append(.low) }
            if battery <= Self.veryLow, !isVeryLow {
                isVeryLow = true
                events.removeAll { $0 == .low }
                events.append(.veryLow)
            }
            if battery > Self.low + 0.05 { isLow = false; isVeryLow = false }
        } else {
            if isLow { events.append(.pluggedIn) }
            isLow = false
            isVeryLow = false
        }

        if let processor = reading.processor {
            if isBusy ? processor < Self.easy : processor >= Self.hard {
                let since = turnedAt ?? now
                turnedAt = since
                if now.timeIntervalSince(since) >= (isBusy ? Self.easyFor : Self.hardFor) {
                    isBusy.toggle()
                    turnedAt = nil
                    events.append(isBusy ? .busy : .calm)
                }
            } else {
                turnedAt = nil
            }
        }

        if let free = reading.diskFree, let size = reading.diskSize, size > 0 {
            let line = Double(min(size / 10, Self.room))
            if !isFull, Double(free) < line { isFull = true; events.append(.full) }
            if isFull, Double(free) > line * 1.2 { isFull = false; events.append(.roomAgain) }
        }
        return events
    }
}

/// Looks how the Mac is doing, now and then. Nothing it asks for takes a permission, and it does not
/// look at what is running, only at how much.
@MainActor
final class MacSense {
    private let onReading: (MacReading) -> Void
    private var timer: Timer?
    private var powerSource: CFRunLoopSource?
    private var lastTicks: (busy: UInt64, all: UInt64)?
    private var reading = MacReading()
    private var diskLookedAt = Date.distantPast
    private let queue = DispatchQueue(label: "desktoppet.mac", qos: .utility)

    static let interval: TimeInterval = 20
    static let diskInterval: TimeInterval = 600

    init(onReading: @escaping (MacReading) -> Void) { self.onReading = onReading }

    func start() {
        guard timer == nil else { return }
        look()
        let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        timer.tolerance = 4
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        // Plugged in, it feels that at once.
        let me = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let sense = Unmanaged<MacSense>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { sense.lookAtPower(); sense.onReading(sense.reading) }
        }, me)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            powerSource = source
        }
    }

    /// Has to be called before it is let go of: the system would go on calling it.
    func stop() {
        timer?.invalidate()
        timer = nil
        if let powerSource { CFRunLoopSourceInvalidate(powerSource) }
        powerSource = nil
    }

    private func look() {
        lookAtPower()
        if let now = Self.ticks() {
            if let last = lastTicks, now.all > last.all, now.busy >= last.busy {
                reading.processor = Double(now.busy - last.busy) / Double(now.all - last.all)
            }
            lastTicks = now
        }
        if Date().timeIntervalSince(diskLookedAt) >= Self.diskInterval {
            diskLookedAt = Date()
            // What it could make room for by itself counts as free, and that takes it a moment to add up.
            queue.async { [weak self] in
                let values = try? FileManager.default.homeDirectoryForCurrentUser
                    .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
                let free = values?.volumeAvailableCapacityForImportantUsage, size = values?.volumeTotalCapacity
                DispatchQueue.main.async {
                    guard let self, self.timer != nil else { return }
                    self.reading.diskFree = free.flatMap { $0 > 0 ? $0 : nil }
                    self.reading.diskSize = size.map(Int64.init)
                    self.onReading(self.reading)
                }
            }
        }
        onReading(reading)
    }

    private func lookAtPower() {
        reading.battery = nil
        reading.isPluggedIn = true
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return }
        for source in sources {
            guard let facts = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  facts[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let now = facts[kIOPSCurrentCapacityKey] as? Int, let full = facts[kIOPSMaxCapacityKey] as? Int, full > 0 else { continue }
            reading.battery = Double(now) / Double(full)
            reading.isPluggedIn = facts[kIOPSPowerSourceStateKey] as? String != kIOPSBatteryPowerValue
        }
    }

    private static let host = mach_host_self()

    private static func ticks() -> (busy: UInt64, all: UInt64)? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return nil }
        // User, system, idle, nice.
        let busy = UInt64(info.cpu_ticks.0) + UInt64(info.cpu_ticks.1) + UInt64(info.cpu_ticks.3)
        return (busy, busy + UInt64(info.cpu_ticks.2))
    }
}
